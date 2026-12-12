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
