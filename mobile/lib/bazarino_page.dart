import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// Marketplace entry point embedded in Kourosh.
/// Public catalog access works independently from optional account features.
class BazarinoPage extends StatefulWidget {
  const BazarinoPage({super.key});

  @override
  State<BazarinoPage> createState() => _BazarinoPageState();
}

class _BazarinoPageState extends State<BazarinoPage> {
  static const _storage = FlutterSecureStorage();
  static const _defaultBase = String.fromEnvironment(
    'BAZARINO_API_BASE',
    defaultValue: '',
  );

  final _search = TextEditingController();
  final _category = TextEditingController();
  String _base = _defaultBase;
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

  bool _validBase(String value) {
    final uri = Uri.tryParse(value.trim());
    return uri != null &&
        uri.hasAuthority &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'https' || uri.scheme == 'http');
  }

  String _apiRoot() => '${_base.trim().replaceAll(RegExp(r'/+$'), '')}/api/v1';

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
      builder: (dialogContext) => AlertDialog(
        title: const Text('اتصال به بازارینو'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: 'نشانی سرور بازارینو',
            hintText: 'https://example.com',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('انصراف'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('ذخیره'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    if (!_validBase(value) || value.startsWith('http://')) {
      setState(() => _error = 'نشانی معتبر HTTPS سرور را وارد کنید.');
      return;
    }
    await _storage.write(key: 'bazarino_api_base', value: value);
    if (!mounted) return;
    setState(() {
      _base = value;
      _error = null;
    });
    await _load();
  }

  Future<void> _load() async {
    if (!_validBase(_base)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final query = <String, String>{
        if (_search.text.trim().isNotEmpty) 'q': _search.text.trim(),
        if (_category.text.trim().isNotEmpty) 'category': _category.text.trim(),
      };
      final uri = Uri.parse('${_apiRoot()}/listings').replace(
        queryParameters: query.isEmpty ? null : query,
      );
      final response = await http.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('خطای سرور: ${response.statusCode}');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final raw = decoded is List
          ? decoded
          : decoded is Map
              ? (decoded['items'] ?? decoded['data'] ?? decoded['listings'] ?? [])
              : [];
      final rows = raw is List
          ? raw.whereType<Map>().map((row) => Map<String, dynamic>.from(row)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() => _items = rows);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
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
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: Text(register ? 'ثبت‌نام بازارینو' : 'ورود به بازارینو'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (register)
                  TextField(
                    controller: displayName,
                    decoration: const InputDecoration(labelText: 'نام نمایشی'),
                  ),
                TextField(
                  controller: identifier,
                  decoration: const InputDecoration(labelText: 'ایمیل یا شماره تلفن'),
                ),
                TextField(
                  controller: password,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'رمز عبور'),
                ),
                if (dialogError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(dialogError!, style: const TextStyle(color: Colors.red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.pop(dialogContext, false),
              child: const Text('انصراف'),
            ),
            FilledButton(
              onPressed: busy
                  ? null
                  : () async {
                      final id = identifier.text.trim();
                      final pass = password.text;
                      if (id.length < 3 ||
                          pass.length < 8 ||
                          (register && displayName.text.trim().length < 2)) {
                        refresh(() => dialogError = 'اطلاعات واردشده کامل یا معتبر نیست.');
                        return;
                      }
                      refresh(() {
                        busy = true;
                        dialogError = null;
                      });
                      try {
                        // Bazarino's NestJS DTOs are strict: registration accepts
                        // email/phone + displayName, while login accepts identifier only.
                        // Sending email/phone during login is rejected by forbidNonWhitelisted.
                        final payload = <String, dynamic>{'password': pass};
                        if (register) {
                          if (id.contains('@')) {
                            payload['email'] = id;
                          } else {
                            payload['phone'] = id;
                          }
                          payload['displayName'] = displayName.text.trim();
                        } else {
                          payload['identifier'] = id;
                        }
                        final endpoint = register ? 'register' : 'login';
                        final response = await http
                            .post(
                              Uri.parse('${_apiRoot()}/auth/$endpoint'),
                              headers: {'Content-Type': 'application/json'},
                              body: jsonEncode(payload),
                            )
                            .timeout(const Duration(seconds: 20));
                        final data = jsonDecode(utf8.decode(response.bodyBytes));
                        if (response.statusCode < 200 ||
                            response.statusCode >= 300 ||
                            data is! Map ||
                            data['accessToken'] == null) {
                          final message = data is Map
                              ? (data['message'] ?? 'ورود یا ثبت‌نام ناموفق بود.')
                              : 'پاسخ سرور نامعتبر است.';
                          throw Exception(message.toString());
                        }
                        final token = data['accessToken'].toString();
                        final user = data['user'];
                        final name = user is Map
                            ? (user['displayName'] ?? id).toString()
                            : id;
                        await _storage.write(key: 'bazarino_access_token', value: token);
                        await _storage.write(key: 'bazarino_account_name', value: name);
                        if (!mounted) return;
                        setState(() {
                          _token = token;
                          _accountName = name;
                        });
                        if (dialogContext.mounted) Navigator.pop(dialogContext, true);
                      } catch (error) {
                        refresh(() {
                          busy = false;
                          dialogError = error.toString().replaceFirst('Exception: ', '');
                        });
                      }
                    },
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(register ? 'ثبت‌نام' : 'ورود'),
            ),
          ],
        ),
      ),
    );

    identifier.dispose();
    password.dispose();
    displayName.dispose();
    if (succeeded == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ورود به بازارینو موفق بود.')),
      );
    }
  }

  Future<void> _logout() async {
    await _storage.delete(key: 'bazarino_access_token');
    await _storage.delete(key: 'bazarino_account_name');
    if (!mounted) return;
    setState(() {
      _token = null;
      _accountName = null;
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _category.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('بازارینو'),
        actions: [
          IconButton(
            onPressed: _configure,
            tooltip: 'تنظیم سرور',
            icon: const Icon(Icons.settings_ethernet),
          ),
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: 'به‌روزرسانی',
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            onPressed: () => _authenticate(register: false),
            tooltip: _token == null ? 'ورود' : 'حساب کاربری',
            icon: Icon(_token == null ? Icons.login : Icons.account_circle),
          ),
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
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'بازارینو در کوروش',
                    style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 8),
                  Text(
                    'خرید، فروش و جست‌وجوی کالا در یک تجربه یکپارچه.',
                    style: TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                labelText: 'جست‌وجوی کالا و آگهی',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  onPressed: _load,
                  icon: const Icon(Icons.arrow_forward),
                ),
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
            if (!_validBase(_base))
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      const Icon(Icons.storefront_outlined, size: 40),
                      const SizedBox(height: 8),
                      const Text(
                        'برای نمایش کالاها، سرور بازارینو را متصل کنید.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 10),
                      FilledButton.icon(
                        onPressed: _configure,
                        icon: const Icon(Icons.link),
                        label: const Text('اتصال به بازارینو'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(_error!, style: const TextStyle(color: Colors.red)),
              ),
            if (_validBase(_base) && !_loading && _items.isEmpty && _error == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text('فعلاً کالای فعالی پیدا نشد.', textAlign: TextAlign.center),
              ),
            ..._items.map((item) {
              final title = (item['title'] ?? item['name'] ?? 'کالای بدون عنوان').toString();
              final price = item['price']?.toString() ?? 'قیمت توافقی';
              final currency = (item['currency'] ?? item['currencyCode'] ?? '').toString();
              final category = (item['category'] ?? '').toString();
              final details = [price, currency, category]
                  .where((part) => part.isNotEmpty)
                  .join(' • ');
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
              Card(
                child: ListTile(
                  leading: const Icon(Icons.verified_user_outlined),
                  title: Text(_accountName ?? 'حساب بازارینو'),
                  subtitle: const Text('حساب کاربری متصل است'),
                  trailing: TextButton(
                    onPressed: _logout,
                    child: const Text('خروج'),
                  ),
                ),
              ),
            if (_token == null && _validBase(_base))
              OutlinedButton.icon(
                onPressed: () => _authenticate(register: true),
                icon: const Icon(Icons.person_add_alt_1),
                label: const Text('ساخت حساب بازارینو'),
              ),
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
}
