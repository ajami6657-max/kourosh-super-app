import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Marketplace entry point embedded in Kourosh.
class BazarinoPage extends StatefulWidget {
  const BazarinoPage({super.key});

  @override
  State<BazarinoPage> createState() => _BazarinoPageState();
}

class _BazarinoPageState extends State<BazarinoPage> {
  static const _storage = FlutterSecureStorage();
  static const _defaultBase = String.fromEnvironment('BAZARINO_API_BASE', defaultValue: '');
  final _search = TextEditingController();
  final _category = TextEditingController();
  String _base = _defaultBase;
  String? _token;
  String? _accountName;
  List<Map<String, dynamic>> _items = [];
  bool _loading = false;
  bool _sellerBusy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  bool _validBase(String value) {
    final uri = Uri.tryParse(value.trim());
    return uri != null && uri.hasAuthority && uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http');
  }

  String _apiRoot() => '${_base.trim().replaceAll(RegExp(r'/+$'), '')}/api/v1';

  Map<String, String> _headers({bool authenticated = false}) => {
    'Content-Type': 'application/json',
    if (authenticated && _token != null) 'Authorization': 'Bearer $_token',
  };

  Future<http.Response> _request(String method, String path, {
    Map<String, dynamic>? body,
    bool authenticated = false,
  }) async {
    final uri = Uri.parse('${_apiRoot()}/$path');
    final headers = _headers(authenticated: authenticated);
    switch (method) {
      case 'GET': return http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
      case 'POST': return http.post(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 20));
      case 'PATCH': return http.patch(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(const Duration(seconds: 20));
      default: throw Exception('روش درخواست پشتیبانی نمی‌شود.');
    }
  }

  dynamic _decode(http.Response response) {
    final dynamic data = response.bodyBytes.isEmpty ? <String, dynamic>{} : jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = data is Map ? (data['message'] ?? data['error'] ?? 'خطای سرور ${response.statusCode}') : 'خطای سرور ${response.statusCode}';
      throw Exception(message is List ? message.join('، ') : message.toString());
    }
    return data;
  }

  Future<void> _restore() async {
    final savedBase = await _storage.read(key: 'bazarino_api_base');
    final savedToken = await _storage.read(key: 'bazarino_access_token');
    final savedName = await _storage.read(key: 'bazarino_account_name');
    if (!mounted) return;
    setState(() {
      if (savedBase != null && savedBase.isNotEmpty) _base = savedBase;
      _token = savedToken;
      _accountName = savedName;
    });
    if (_validBase(_base)) await _load();
  }

  Future<void> _configure() async {
    final controller = TextEditingController(text: _base);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اتصال به بازارینو'),
        content: TextField(controller: controller, keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'نشانی HTTPS سرور بازارینو')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('ذخیره')),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    if (!_validBase(value) || !value.startsWith('https://')) {
      setState(() => _error = 'نشانی معتبر HTTPS سرور را وارد کنید.');
      return;
    }
    await _storage.write(key: 'bazarino_api_base', value: value);
    setState(() { _base = value; _error = null; });
    await _load();
  }

  Future<void> _load() async {
    if (!_validBase(_base)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final query = <String, String>{
        if (_search.text.trim().isNotEmpty) 'q': _search.text.trim(),
        if (_category.text.trim().isNotEmpty) 'category': _category.text.trim(),
      };
      final uri = Uri.parse('${_apiRoot()}/listings').replace(queryParameters: query.isEmpty ? null : query);
      final response = await http.get(uri).timeout(const Duration(seconds: 20));
      final decoded = _decode(response);
      final raw = decoded is List ? decoded : decoded is Map ? (decoded['items'] ?? decoded['data'] ?? decoded['listings'] ?? []) : [];
      final rows = raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : <Map<String, dynamic>>[];
      if (mounted) setState(() => _items = rows);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _authenticate({required bool register}) async {
    final identifier = TextEditingController();
    final password = TextEditingController();
    final displayName = TextEditingController();
    String? dialogError;
    bool busy = false;
    final succeeded = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(register ? 'ثبت‌نام بازارینو' : 'ورود به بازارینو'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (register) TextField(controller: displayName, decoration: const InputDecoration(labelText: 'نام نمایشی')),
          TextField(controller: identifier, decoration: const InputDecoration(labelText: 'ایمیل یا شماره تلفن')),
          TextField(controller: password, obscureText: true, decoration: const InputDecoration(labelText: 'رمز عبور')),
          if (dialogError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(dialogError!, style: const TextStyle(color: Colors.red))),
        ])),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(onPressed: busy ? null : () async {
            final id = identifier.text.trim();
            if (id.length < 3 || password.text.length < 8 || (register && displayName.text.trim().length < 2)) {
              refresh(() => dialogError = 'اطلاعات واردشده کامل یا معتبر نیست.'); return;
            }
            refresh(() { busy = true; dialogError = null; });
            try {
              final payload = <String, dynamic>{'password': password.text};
              if (register) {
                if (id.contains('@')) { payload['email'] = id; } else { payload['phone'] = id; }
                payload['displayName'] = displayName.text.trim();
              } else { payload['identifier'] = id; }
              final response = await _request('POST', 'auth/${register ? 'register' : 'login'}', body: payload);
              final data = _decode(response);
              if (data is! Map || data['accessToken'] == null) throw Exception('پاسخ ورود سرور معتبر نیست.');
              final token = data['accessToken'].toString();
              final user = data['user'];
              final name = user is Map ? (user['displayName'] ?? id).toString() : id;
              await _storage.write(key: 'bazarino_access_token', value: token);
              await _storage.write(key: 'bazarino_account_name', value: name);
              if (!mounted) return;
              setState(() { _token = token; _accountName = name; });
              if (ctx.mounted) Navigator.pop(ctx, true);
            } catch (e) {
              refresh(() { busy = false; dialogError = e.toString().replaceFirst('Exception: ', ''); });
            }
          }, child: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(register ? 'ثبت‌نام' : 'ورود')),
        ],
      )),
    );
    identifier.dispose(); password.dispose(); displayName.dispose();
    if (succeeded == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ورود به بازارینو موفق بود.')));
    }
  }

  Future<Map<String, dynamic>?> _textForm({
    required String title,
    required List<({String key, String label, TextInputType type, bool required})> fields,
  }) async {
    final controllers = {for (final f in fields) f.key: TextEditingController()};
    String? error;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final f in fields) Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: TextField(controller: controllers[f.key], keyboardType: f.type,
              maxLines: f.key == 'description' ? 3 : 1,
              decoration: InputDecoration(labelText: f.label, border: const OutlineInputBorder())),
          ),
          if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () {
            for (final f in fields) {
              if (f.required && controllers[f.key]!.text.trim().isEmpty) {
                refresh(() => error = 'لطفاً فیلدهای ضروری را کامل کنید.'); return;
              }
            }
            Navigator.pop(ctx, {for (final f in fields) f.key: controllers[f.key]!.text.trim()});
          }, child: const Text('ادامه')),
        ],
      )),
    );
    for (final c in controllers.values) { c.dispose(); }
    return result;
  }

  Future<void> _sellerActions() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(leading: const Icon(Icons.add_box_outlined), title: const Text('ثبت کالای جدید'),
          onTap: () => Navigator.pop(ctx, 'create')),
        ListTile(leading: const Icon(Icons.inventory_2_outlined), title: const Text('مدیریت کالاهای من'),
          onTap: () => Navigator.pop(ctx, 'manage')),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'create') {
      await _createListing();
    } else {
      await _manageListings();
    }
  }

  Future<void> _manageListings() async {
    try {
      final decoded = _decode(await _request('GET', 'listings/mine', authenticated: true));
      final raw = decoded is List ? decoded : decoded is Map ? (decoded['items'] ?? decoded['data'] ?? []) : [];
      final rows = raw is List ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : <Map<String, dynamic>>[];
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('کالاهای من'),
          content: SizedBox(width: double.maxFinite, child: rows.isEmpty
            ? const Text('هنوز کالایی ثبت نکرده‌اید.')
            : ListView.separated(shrinkWrap: true, itemCount: rows.length,
                separatorBuilder: (_, __) => const Divider(),
                itemBuilder: (context, index) {
                  final item = rows[index];
                  final id = item['id']?.toString() ?? '';
                  final title = (item['title'] ?? 'کالای بدون عنوان').toString();
                  final status = (item['status'] ?? '').toString();
                  final price = (item['price'] ?? '').toString();
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(title),
                    subtitle: Text([price, status].where((v) => v.isNotEmpty).join(' • ')),
                    trailing: status == 'ARCHIVED' || id.isEmpty ? null : IconButton(
                      tooltip: 'بایگانی کالا',
                      icon: const Icon(Icons.archive_outlined),
                      onPressed: () async {
                        try {
                          _decode(await _request('PATCH', 'listings/$id/archive', authenticated: true));
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('کالا بایگانی شد.')));
                            await _manageListings();
                          }
                        } catch (e) {
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('بایگانی ناموفق: $e')));
                        }
                      },
                    ),
                  );
                })),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('بستن'))],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('دریافت کالاهای شما ناموفق بود: $e')));
    }
  }

  Future<void> _sellerPanel() async {
    if (_token == null) { await _authenticate(register: false); if (_token == null) return; }
    if (!mounted || _sellerBusy) return;
    setState(() => _sellerBusy = true);
    try {
      dynamic store;
      final response = await _request('GET', 'stores/me', authenticated: true);
      store = _decode(response);
      if (store is! Map || store.isEmpty) throw Exception('فروشگاه در پاسخ سرور یافت نشد.');
      if (mounted) await _sellerActions();
    } catch (e) {
      final message = e.toString();
      if (message.contains('404') || message.toLowerCase().contains('not found') || message.contains('یافت نشد')) {
        final data = await _textForm(title: 'ساخت فروشگاه رایگان', fields: [
          (key: 'name', label: 'نام فروشگاه', type: TextInputType.text, required: true),
          (key: 'description', label: 'توضیحات فروشگاه', type: TextInputType.text, required: false),
        ]);
        if (data != null && mounted) {
          try {
            _decode(await _request('POST', 'stores', authenticated: true, body: {
              'name': data['name'], 'description': data['description'],
              'countryCode': 'IR', 'defaultCurrency': 'IRR',
            }));
            if (mounted) await _sellerActions();
          } catch (err) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ساخت فروشگاه ناموفق: $err')));
          }
        }
      } else if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('دریافت فروشگاه ناموفق: $message')));
      }
    } finally {
      if (mounted) setState(() => _sellerBusy = false);
    }
  }

  Future<void> _createListing() async {
    final data = await _textForm(title: 'ثبت کالای جدید', fields: [
      (key: 'title', label: 'عنوان کالا', type: TextInputType.text, required: true),
      (key: 'description', label: 'توضیحات کالا', type: TextInputType.multiline, required: true),
      (key: 'price', label: 'قیمت به تومان', type: const TextInputType.numberWithOptions(decimal: true), required: true),
      (key: 'category', label: 'دسته‌بندی', type: TextInputType.text, required: true),
    ]);
    if (data == null || !mounted) return;
    final price = double.tryParse((data['price'] as String).replaceAll(',', ''));
    if (price == null || price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('قیمت باید عددی بزرگ‌تر از صفر باشد.')));
      return;
    }
    try {
      final created = _decode(await _request('POST', 'listings', authenticated: true, body: {
        'title': data['title'], 'description': data['description'], 'price': price,
        'currency': 'IRR', 'countryCode': 'IR', 'locale': 'fa-IR', 'category': data['category'],
      }));
      final listing = created is Map && created['data'] is Map ? created['data'] : created;
      final id = listing is Map ? listing['id']?.toString() : null;
      if (id == null || id.isEmpty) throw Exception('کالا ثبت شد اما شناسه برای انتشار دریافت نشد.');
      _decode(await _request('PATCH', 'listings/$id/publish', authenticated: true));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('کالا ثبت و منتشر شد.')));
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ثبت کالا ناموفق: $e')));
    }
  }

  Future<void> _logout() async {
    await _storage.delete(key: 'bazarino_access_token');
    await _storage.delete(key: 'bazarino_account_name');
    if (!mounted) return;
    setState(() { _token = null; _accountName = null; });
  }

  @override
  void dispose() { _search.dispose(); _category.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('بازارینو'), actions: [
      IconButton(onPressed: _configure, tooltip: 'تنظیم سرور', icon: const Icon(Icons.settings_ethernet)),
      IconButton(onPressed: _loading ? null : _load, tooltip: 'به‌روزرسانی', icon: const Icon(Icons.refresh)),
      IconButton(onPressed: () => _authenticate(register: false), tooltip: 'ورود', icon: Icon(_token == null ? Icons.login : Icons.account_circle)),
    ]),
    floatingActionButton: _validBase(_base) ? FloatingActionButton.extended(
      onPressed: _sellerBusy ? null : _sellerPanel,
      icon: _sellerBusy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add_business),
      label: const Text('پنل فروشنده'),
    ) : null,
    body: RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(16), children: [
      Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: const Color(0xFF173653), borderRadius: BorderRadius.circular(18)),
        child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('بازارینو در کوروش', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
          SizedBox(height: 8), Text('خرید، فروش و جست‌وجوی کالا در یک تجربه یکپارچه.', style: TextStyle(color: Colors.white70)),
        ])),
      const SizedBox(height: 16),
      TextField(controller: _search, textInputAction: TextInputAction.search, onSubmitted: (_) => _load(),
        decoration: InputDecoration(labelText: 'جست‌وجوی کالا و آگهی', prefixIcon: const Icon(Icons.search),
          suffixIcon: IconButton(onPressed: _load, icon: const Icon(Icons.arrow_forward)), border: const OutlineInputBorder())),
      const SizedBox(height: 10),
      TextField(controller: _category, onSubmitted: (_) => _load(), decoration: const InputDecoration(
        labelText: 'دسته‌بندی (اختیاری)', prefixIcon: Icon(Icons.category_outlined), border: OutlineInputBorder())),
      const SizedBox(height: 12),
      if (!_validBase(_base)) Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [
        const Icon(Icons.storefront_outlined, size: 40), const SizedBox(height: 8),
        const Text('برای نمایش کالاها، سرور بازارینو را متصل کنید.', textAlign: TextAlign.center),
        const SizedBox(height: 10), FilledButton.icon(onPressed: _configure, icon: const Icon(Icons.link), label: const Text('اتصال به بازارینو')),
      ]))),
      if (_loading) const LinearProgressIndicator(),
      if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_error!, style: const TextStyle(color: Colors.red))),
      if (_validBase(_base) && !_loading && _items.isEmpty && _error == null)
        const Padding(padding: EdgeInsets.all(24), child: Text('فعلاً کالای فعالی پیدا نشد.', textAlign: TextAlign.center)),
      ..._items.map((item) {
        final title = (item['title'] ?? item['name'] ?? 'کالای بدون عنوان').toString();
        final price = item['price']?.toString() ?? 'قیمت توافقی';
        final currency = (item['currency'] ?? item['currencyCode'] ?? '').toString();
        final category = (item['category'] ?? '').toString();
        final details = [price, currency, category].where((v) => v.isNotEmpty).join(' • ');
        return Card(margin: const EdgeInsets.only(bottom: 10), child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis)));
      }),
      if (_token != null) Card(child: ListTile(
        leading: const Icon(Icons.verified_user_outlined), title: Text(_accountName ?? 'حساب بازارینو'),
        subtitle: const Text('حساب کاربری متصل است'), trailing: TextButton(onPressed: _logout, child: const Text('خروج')))),
      if (_token == null && _validBase(_base)) OutlinedButton.icon(
        onPressed: () => _authenticate(register: true), icon: const Icon(Icons.person_add_alt_1), label: const Text('ساخت حساب بازارینو')),
      const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Text(
        'امکانات پایه رایگان است. پرداخت و تسویه پس از اتصال درگاه معتبر و فعال‌سازی سمت سرور ارائه می‌شود.',
        textAlign: TextAlign.center, style: TextStyle(color: Colors.grey, fontSize: 12))),
    ])),
  );
}
