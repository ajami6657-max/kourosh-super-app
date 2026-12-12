import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Embedded Bazarino catalog. The marketplace API remains independently deployable.
class BazarinoPage extends StatefulWidget {
  const BazarinoPage({super.key});
  @override
  State<BazarinoPage> createState() => _BazarinoPageState();
}

class _BazarinoPageState extends State<BazarinoPage> {
  static const _storage = FlutterSecureStorage();
  static const _envBase = String.fromEnvironment('BAZARINO_API_BASE', defaultValue: '');
  final _search = TextEditingController();
  final _category = TextEditingController();
  String _base = _envBase;
  String? _token;
  String? _accountName;
  List<Map<String, dynamic>> _items = [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    final saved = await _storage.read(key: 'bazarino_api_base');
    _token = await _storage.read(key: 'bazarino_access_token');
    _accountName = await _storage.read(key: 'bazarino_account_name');
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty) _base = saved;
    if (_valid(_base)) _load();
    setState(() {});
  }

  bool _valid(String value) {
    final uri = Uri.tryParse(value.trim());
    return uri != null && uri.hasAuthority && uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http');
  }

  Uri _url() {
    final base = _base.trim().replaceAll(RegExp(r'/+$'), '');
    final query = <String, String>{
      if (_search.text.trim().isNotEmpty) 'q': _search.text.trim(),
      if (_category.text.trim().isNotEmpty) 'category': _category.text.trim(),
    };
    return Uri.parse('$base/api/v1/listings').replace(
      queryParameters: query.isEmpty ? null : query,
    );
  }

  Future<void> _configure() async {
    final controller = TextEditingController(text: _base);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('اتصال به بازارینو'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'نشانی API بازارینو',
            hintText: 'https://bazarino-api.example.com',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('ذخیره')),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;
    if (!_valid(value) || (!value.startsWith('https://') &&
        !value.contains('localhost') && !value.contains('10.0.2.2'))) {
      setState(() => _error = 'نشانی معتبر HTTPS سرور بازارینو را وارد کنید.');
      return;
    }
    await _storage.write(key: 'bazarino_api_base', value: value);
    if (!mounted) return;
    setState(() { _base = value; _error = null; });
    await _load();
  }

  Map<String, String> _headers({bool authenticated = false}) => {
    'Content-Type': 'application/json',
    if (authenticated && _token != null) 'Authorization': 'Bearer $_token',
  };

  Future<void> _authenticate({required bool register}) async {
    final identifier = TextEditingController();
    final password = TextEditingController();
    final displayName = TextEditingController();
    String? dialogError;
    bool busy = false;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(register ? 'ساخت حساب بازارینو' : 'ورود به بازارینو'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (register) TextField(controller: displayName, decoration: const InputDecoration(labelText: 'نام نمایشی')),
          TextField(controller: identifier, keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'ایمیل یا شماره تلفن')),
          TextField(controller: password, obscureText: true,
            decoration: const InputDecoration(labelText: 'رمز عبور (حداقل ۸ کاراکتر)')),
          if (dialogError != null) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(dialogError!, style: const TextStyle(color: Colors.red)),
          ),
        ])),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(
            onPressed: busy ? null : () async {
              final id = identifier.text.trim();
              final pass = password.text;
              if (id.length < 3 || pass.length < 8 ||
                  (register && displayName.text.trim().length < 2)) {
                refresh(() => dialogError = 'اطلاعات را کامل و معتبر وارد کنید.');
                return;
              }
              refresh(() { busy = true; dialogError = null; });
              try {
                final payload = <String, dynamic>{'password': pass};
                if (id.contains('@')) {
                  payload['email'] = id;
                  if (!register) payload['identifier'] = id;
                } else {
                  payload['phone'] = id;
                  if (!register) payload['identifier'] = id;
                }
                if (register) payload['displayName'] = displayName.text.trim();
                final endpoint = register ? '/auth/register' : '/auth/login';
                final response = await http.post(
                  Uri.parse('${_base.replaceAll(RegExp(r'/+    if (!_valid(_base)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final response = await http.get(_url()).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('خطای سرور: ' + response.statusCode.toString());
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final raw = data is List ? data :
          data is Map ? (data['items'] ?? data['data'] ?? data['listings'] ?? []) : [];
      final parsed = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _items = parsed);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _category.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('بازارینو'),
      actions: [
        IconButton(onPressed: _configure, tooltip: 'تنظیم سرور', icon: const Icon(Icons.settings_ethernet)),
        IconButton(onPressed: _loading ? null : _load, tooltip: 'به‌روزرسانی', icon: const Icon(Icons.refresh)),
        IconButton(onPressed: () => _authenticate(register: false), tooltip: _token == null ? 'ورود' : 'حساب کاربری', icon: Icon(_token == null ? Icons.login : Icons.account_circle)),
        IconButton(onPressed: _sellerTools, tooltip: 'ثبت آگهی رایگان', icon: const Icon(Icons.add_business)),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF173653),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('بازارینو در کوروش', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text('خرید، فروش و جست‌وجوی کالا در یک تجربه یکپارچه.', style: TextStyle(color: Colors.white70)),
            ]),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              labelText: 'جست‌وجوی کالا و آگهی',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(onPressed: _load, icon: const Icon(Icons.arrow_forward)),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _category,
            onSubmitted: (_) => _load(),
            decoration: const InputDecoration(
              labelText: 'دسته‌بندی (اختیاری)',
              prefixIcon: Icon(Icons.category_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (!_valid(_base))
            Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                const Icon(Icons.storefront_outlined, size: 40),
                const SizedBox(height: 8),
                const Text('برای نمایش کالاها، سرور بازارینو را متصل کنید.', textAlign: TextAlign.center),
                const SizedBox(height: 10),
                FilledButton.icon(onPressed: _configure, icon: const Icon(Icons.link), label: const Text('اتصال به بازارینو')),
              ]),
            )),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(_error!, style: const TextStyle(color: Colors.red)),
          ),
          if (_valid(_base) && !_loading && _items.isEmpty && _error == null)
            const Padding(padding: EdgeInsets.all(24), child: Text('فعلاً کالای فعالی پیدا نشد.', textAlign: TextAlign.center)),
          ..._items.map((item) {
            final title = (item['title'] ?? item['name'] ?? 'کالای بدون عنوان').toString();
            final price = item['price']?.toString() ?? 'قیمت توافقی';
            final currency = (item['currency'] ?? item['currencyCode'] ?? '').toString();
            final details = [
              if (price.isNotEmpty) price,
              if (currency.isNotEmpty) currency,
              if ((item['category'] ?? '').toString().isNotEmpty) item['category'].toString(),
              if ((item['countryCode'] ?? '').toString().isNotEmpty) item['countryCode'].toString(),
            ].join(' • ');
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            );
          }),
          if (_token != null)
            Card(child: ListTile(
              leading: const Icon(Icons.verified_user_outlined),
              title: Text(_accountName ?? 'حساب بازارینو'),
              subtitle: const Text('حساب فروشنده/خریدار متصل است'),
              trailing: TextButton(onPressed: _logout, child: const Text('خروج')),
            )),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'پرداخت و تسویه پس از اتصال درگاه معتبر و فعال‌سازی سمت سرور ارائه می‌شود.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ),
        ],
      ),
    ),
  );
}
), '')}/api/v1$endpoint'),
                  headers: _headers(),
                  body: jsonEncode(register ? payload : {
                    'identifier': id, 'password': pass,
                  }),
                ).timeout(const Duration(seconds: 20));
                final data = jsonDecode(utf8.decode(response.bodyBytes));
                if (response.statusCode < 200 || response.statusCode >= 300 || data is! Map || data['accessToken'] == null) {
                  throw Exception(data is Map ? (data['message'] ?? 'ورود یا ثبت‌نام ناموفق بود.').toString() : 'پاسخ سرور نامعتبر است.');
                }
                _token = data['accessToken'].toString();
                _accountName = (data['user'] is Map ? data['user']['displayName'] : null)?.toString() ?? id;
                await _storage.write(key: 'bazarino_access_token', value: _token);
                await _storage.write(key: 'bazarino_account_name', value: _accountName);
                if (mounted) setState(() {});
                if (ctx.mounted) Navigator.pop(ctx, true);
              } catch (e) {
                refresh(() { busy = false; dialogError = e.toString().replaceFirst('Exception: ', ''); });
              }
            },
            child: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) :
              Text(register ? 'ثبت‌نام' : 'ورود'),
          ),
        ],
      )),
    );
    identifier.dispose();
    password.dispose();
    displayName.dispose();
    if (result == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('ورود به بازارینو موفق بود.')));
    }
  }

  Future<dynamic> _authorizedRequest(String method, String path, {Map<String, dynamic>? body}) async {
    if (_token == null) throw Exception('ابتدا وارد حساب بازارینو شوید.');
    final uri = Uri.parse('${_base.replaceAll(RegExp(r'/+    if (!_valid(_base)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final response = await http.get(_url()).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('خطای سرور: ' + response.statusCode.toString());
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final raw = data is List ? data :
          data is Map ? (data['items'] ?? data['data'] ?? data['listings'] ?? []) : [];
      final parsed = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _items = parsed);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _category.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('بازارینو'),
      actions: [
        IconButton(onPressed: _configure, tooltip: 'تنظیم سرور', icon: const Icon(Icons.settings_ethernet)),
        IconButton(onPressed: _loading ? null : _load, tooltip: 'به‌روزرسانی', icon: const Icon(Icons.refresh)),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF173653),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('بازارینو در کوروش', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text('خرید، فروش و جست‌وجوی کالا در یک تجربه یکپارچه.', style: TextStyle(color: Colors.white70)),
            ]),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              labelText: 'جست‌وجوی کالا و آگهی',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(onPressed: _load, icon: const Icon(Icons.arrow_forward)),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _category,
            onSubmitted: (_) => _load(),
            decoration: const InputDecoration(
              labelText: 'دسته‌بندی (اختیاری)',
              prefixIcon: Icon(Icons.category_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (!_valid(_base))
            Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                const Icon(Icons.storefront_outlined, size: 40),
                const SizedBox(height: 8),
                const Text('برای نمایش کالاها، سرور بازارینو را متصل کنید.', textAlign: TextAlign.center),
                const SizedBox(height: 10),
                FilledButton.icon(onPressed: _configure, icon: const Icon(Icons.link), label: const Text('اتصال به بازارینو')),
              ]),
            )),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(_error!, style: const TextStyle(color: Colors.red)),
          ),
          if (_valid(_base) && !_loading && _items.isEmpty && _error == null)
            const Padding(padding: EdgeInsets.all(24), child: Text('فعلاً کالای فعالی پیدا نشد.', textAlign: TextAlign.center)),
          ..._items.map((item) {
            final title = (item['title'] ?? item['name'] ?? 'کالای بدون عنوان').toString();
            final price = item['price']?.toString() ?? 'قیمت توافقی';
            final currency = (item['currency'] ?? item['currencyCode'] ?? '').toString();
            final details = [
              if (price.isNotEmpty) price,
              if (currency.isNotEmpty) currency,
              if ((item['category'] ?? '').toString().isNotEmpty) item['category'].toString(),
              if ((item['countryCode'] ?? '').toString().isNotEmpty) item['countryCode'].toString(),
            ].join(' • ');
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            );
          }),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'پرداخت و تسویه پس از اتصال درگاه معتبر و فعال‌سازی سمت سرور ارائه می‌شود.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ),
        ],
      ),
    ),
  );
}
), '')}/api/v1$path');
    final headers = _headers(authenticated: true);
    late http.Response response;
    if (method == 'GET') {
      response = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    } else {
      response = await http.post(uri, headers: headers, body: jsonEncode(body ?? {}))
          .timeout(const Duration(seconds: 20));
    }
    final data = response.bodyBytes.isEmpty ? <String, dynamic>{} : jsonDecode(utf8.decode(response.bodyBytes));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = data is Map ? (data['message'] ?? data['error'] ?? 'درخواست ناموفق بود.') : 'درخواست ناموفق بود.';
      throw Exception(message.toString());
    }
    return data;
  }

  Future<void> _sellerTools() async {
    if (_token == null) {
      await _authenticate(register: false);
      if (_token == null) return;
    }
    try {
      await _authorizedRequest('GET', '/stores/me');
      if (!mounted) return;
      await _createListing();
    } catch (e) {
      final message = e.toString();
      if (message.contains('404') || message.toLowerCase().contains('not found')) {
        await _createStore();
      } else {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
      }
    }
  }

  Future<void> _createStore() async {
    final name = TextEditingController(text: _accountName ?? '');
    final description = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ساخت فروشگاه رایگان'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'نام فروشگاه')),
          TextField(controller: description, maxLines: 3, decoration: const InputDecoration(labelText: 'توضیحات (اختیاری)')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ایجاد فروشگاه')),
        ],
      ),
    );
    if (result != true) { name.dispose(); description.dispose(); return; }
    try {
      await _authorizedRequest('POST', '/stores', body: {
        'name': name.text.trim(),
        'description': description.text.trim(),
        'countryCode': 'IR',
        'defaultCurrency': 'IRR',
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('فروشگاه ساخته شد.')));
        await _createListing();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    } finally { name.dispose(); description.dispose(); }
  }

  Future<void> _createListing() async {
    final title = TextEditingController();
    final description = TextEditingController();
    final category = TextEditingController();
    final price = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ثبت کالای جدید'),
        content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: title, decoration: const InputDecoration(labelText: 'عنوان کالا')),
          TextField(controller: category, decoration: const InputDecoration(labelText: 'دسته‌بندی')),
          TextField(controller: description, maxLines: 3, decoration: const InputDecoration(labelText: 'توضیحات')),
          TextField(controller: price, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'قیمت به ریال')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ثبت پیش‌نویس')),
        ],
      ),
    );
    if (result == true) {
      try {
        final amount = double.tryParse(price.text.trim());
        if (title.text.trim().length < 2 || category.text.trim().length < 2 || amount == null || amount <= 0) {
          throw Exception('عنوان، دسته‌بندی و قیمت معتبر الزامی است.');
        }
        await _authorizedRequest('POST', '/listings', body: {
          'title': title.text.trim(),
          'description': description.text.trim(),
          'category': category.text.trim(),
          'price': amount,
          'currency': 'IRR',
          'countryCode': 'IR',
          'locale': 'fa-IR',
        });
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('کالا به‌صورت پیش‌نویس ثبت شد؛ انتشار نیازمند تأیید/فعال‌سازی است.')),
        );
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
      }
    }
    title.dispose(); description.dispose(); category.dispose(); price.dispose();
  }

  Future<void> _logout() async {
    await _storage.delete(key: 'bazarino_access_token');
    await _storage.delete(key: 'bazarino_account_name');
    if (mounted) setState(() { _token = null; _accountName = null; });
  }

  Future<void> _load() async {
    if (!_valid(_base)) return;
    setState(() { _loading = true; _error = null; });
    try {
      final response = await http.get(_url()).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('خطای سرور: ' + response.statusCode.toString());
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      final raw = data is List ? data :
          data is Map ? (data['items'] ?? data['data'] ?? data['listings'] ?? []) : [];
      final parsed = raw is List
          ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _items = parsed);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _category.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('بازارینو'),
      actions: [
        IconButton(onPressed: _configure, tooltip: 'تنظیم سرور', icon: const Icon(Icons.settings_ethernet)),
        IconButton(onPressed: _loading ? null : _load, tooltip: 'به‌روزرسانی', icon: const Icon(Icons.refresh)),
      ],
    ),
    body: RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF173653),
              borderRadius: BorderRadius.circular(18),
            ),
            child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('بازارینو در کوروش', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
              SizedBox(height: 8),
              Text('خرید، فروش و جست‌وجوی کالا در یک تجربه یکپارچه.', style: TextStyle(color: Colors.white70)),
            ]),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _search,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              labelText: 'جست‌وجوی کالا و آگهی',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(onPressed: _load, icon: const Icon(Icons.arrow_forward)),
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _category,
            onSubmitted: (_) => _load(),
            decoration: const InputDecoration(
              labelText: 'دسته‌بندی (اختیاری)',
              prefixIcon: Icon(Icons.category_outlined),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (!_valid(_base))
            Card(child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                const Icon(Icons.storefront_outlined, size: 40),
                const SizedBox(height: 8),
                const Text('برای نمایش کالاها، سرور بازارینو را متصل کنید.', textAlign: TextAlign.center),
                const SizedBox(height: 10),
                FilledButton.icon(onPressed: _configure, icon: const Icon(Icons.link), label: const Text('اتصال به بازارینو')),
              ]),
            )),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(_error!, style: const TextStyle(color: Colors.red)),
          ),
          if (_valid(_base) && !_loading && _items.isEmpty && _error == null)
            const Padding(padding: EdgeInsets.all(24), child: Text('فعلاً کالای فعالی پیدا نشد.', textAlign: TextAlign.center)),
          ..._items.map((item) {
            final title = (item['title'] ?? item['name'] ?? 'کالای بدون عنوان').toString();
            final price = item['price']?.toString() ?? 'قیمت توافقی';
            final currency = (item['currency'] ?? item['currencyCode'] ?? '').toString();
            final details = [
              if (price.isNotEmpty) price,
              if (currency.isNotEmpty) currency,
              if ((item['category'] ?? '').toString().isNotEmpty) item['category'].toString(),
              if ((item['countryCode'] ?? '').toString().isNotEmpty) item['countryCode'].toString(),
            ].join(' • ');
            return Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.inventory_2_outlined)),
                title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(details, maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            );
          }),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'پرداخت و تسویه پس از اتصال درگاه معتبر و فعال‌سازی سمت سرور ارائه می‌شود.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ),
        ],
      ),
    ),
  );
}
