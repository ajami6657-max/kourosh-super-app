import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image_picker/image_picker.dart';

const apiBaseUrl = String.fromEnvironment('KOUROSH_API_BASE', defaultValue: 'http://10.0.2.2:8000');
const brand = Color(0xFF6A16B8); // Kourosh royal purple
const gold = Color(0xFFFFC83D);

void main() => runApp(const KouroshApp());

class KouroshApp extends StatelessWidget {
  const KouroshApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'کوروش',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: brand).copyWith(
        primary: brand,
        secondary: gold,
        surface: const Color(0xFFFCF9FF),
      ),
      scaffoldBackgroundColor: const Color(0xFFFCF9FF),
      appBarTheme: const AppBarTheme(backgroundColor: Color(0xFFFCF9FF), foregroundColor: Color(0xFF24102F)),
      useMaterial3: true,
    ),
    home: const Directionality(textDirection: TextDirection.rtl, child: AuthGate()),
  );
}

class Api {
  final client = http.Client();
  String baseUrl;
  Api({this.baseUrl = apiBaseUrl});
  Uri url(String path) => Uri.parse('$baseUrl$path');
  Future<Map<String, dynamic>> health() async =>
    decode(await client.get(url('/health')).timeout(const Duration(seconds: 12)));
  Map<String, dynamic> decode(http.Response r) {
    Map<String, dynamic> body = {};
    try { body = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>; } catch (_) {}
    if (r.statusCode < 200 || r.statusCode >= 300) {
      throw Exception(body['detail'] ?? 'خطای ارتباط با سرور');
    }
    return body;
  }
  Future<Map<String, dynamic>> send(String path, Map<String, dynamic> data) async =>
    decode(await client.post(url(path), headers: {'Content-Type':'application/json'}, body: jsonEncode(data)));
  Future<Map<String, dynamic>> me(String token) async =>
    decode(await client.get(url('/auth/me'), headers: {'Authorization':'Bearer $token'}));
  Future<Map<String, dynamic>> patch(String token, Map<String, dynamic> data) async =>
    decode(await client.patch(url('/auth/me'), headers: {'Authorization':'Bearer $token','Content-Type':'application/json'}, body: jsonEncode(data)));

  Map<String, String> authHeaders(String token) => {'Authorization':'Bearer $token'};
  Future<Map<String, dynamic>> conversations(String token) async =>
    decode(await client.get(url('/chat/conversations'), headers: authHeaders(token)));
  Future<Map<String, dynamic>> searchUsers(String token, String query) async =>
    decode(await client.get(url('/chat/users/search').replace(queryParameters: {'q': query, 'limit': '20'}), headers: authHeaders(token)));
  Future<Map<String, dynamic>> createConversation(String token, List<int> participantIds, {String? name}) async =>
    decode(await client.post(url('/chat/conversations'), headers: {'Authorization':'Bearer $token','Content-Type':'application/json'}, body: jsonEncode({'participant_ids':participantIds, if (name != null && name.trim().isNotEmpty) 'name':name.trim()})));
  Future<Map<String, dynamic>> renameConversation(String token, int conversationId, String name) async =>
    decode(await client.patch(url('/chat/conversations/$conversationId'), headers: {'Authorization':'Bearer $token','Content-Type':'application/json'}, body: jsonEncode({'name':name.trim()})));
  Future<Map<String, dynamic>> messages(String token, int conversationId) async =>
    decode(await client.get(url('/chat/conversations/$conversationId/messages'), headers: authHeaders(token)));
  Future<Map<String, dynamic>> uploadImage(String token, int conversationId, String fileName, List<int> bytes) async {
    final request = http.MultipartRequest('POST', url('/chat/conversations/$conversationId/attachments'));
    request.headers.addAll(authHeaders(token));
    request.files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
    final streamed = await request.send();
    return decode(await http.Response.fromStream(streamed));
  }
  Future<Map<String, dynamic>> sendMessage(String token, int conversationId, String body, String clientMessageId, {String? attachmentId}) async =>
    decode(await client.post(url('/chat/conversations/$conversationId/messages'), headers: {'Authorization':'Bearer $token','Content-Type':'application/json'}, body: jsonEncode({'body':body,'client_message_id':clientMessageId, if (attachmentId != null) 'attachment_id':attachmentId})));
}

class AuthGate extends StatefulWidget {
  const AuthGate({super.key});
  @override
  State<AuthGate> createState() => _AuthGateState();
}
class _AuthGateState extends State<AuthGate> {
  final api = Api();
  static const secureStorage = FlutterSecureStorage();
  String? token;
  bool loading = true;
  @override
  void initState() { super.initState(); restore(); }
  Future<void> restore() async {
    final configuredServer = await secureStorage.read(key: 'kourosh_api_base');
    if (configuredServer != null && configuredServer.isNotEmpty) api.baseUrl = configuredServer;
    final saved = await secureStorage.read(key: 'kourosh_token');
    if (saved != null) {
      try { await api.me(saved); token = saved; }
      catch (_) { await secureStorage.delete(key: 'kourosh_token'); }
    }
    if (mounted) setState(() => loading = false);
  }
  Future<void> signedIn(String value) async {
    await secureStorage.write(key: 'kourosh_token', value: value);
    if (mounted) setState(() => token = value);
  }
  Future<void> logout() async {
    await secureStorage.delete(key: 'kourosh_token');
    if (mounted) setState(() => token = null);
  }
  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    return token == null ? LoginPage(api: api, onLogin: signedIn)
      : ProfilePage(api: api, token: token!, onLogout: logout);
  }
}

class LoginPage extends StatefulWidget {
  const LoginPage({required this.api, required this.onLogin, super.key});
  final Api api;
  final ValueChanged<String> onLogin;
  @override
  State<LoginPage> createState() => _LoginPageState();
}
class _LoginPageState extends State<LoginPage> {
  static const secureStorage = FlutterSecureStorage();
  final form = GlobalKey<FormState>();
  final server = TextEditingController();
  final email = TextEditingController();
  final password = TextEditingController();
  bool register = false, busy = false, obscure = true, checkingServer = false;
  String? error, message;

  @override
  void initState() {
    super.initState();
    server.text = widget.api.baseUrl;
  }

  @override
  void dispose() {
    server.dispose();
    email.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> saveServer() async {
    final value = server.text.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      setState(() {
        error = 'نشانی سرور باید معتبر و با https:// شروع شود.';
        message = null;
      });
      return;
    }
    await secureStorage.write(key: 'kourosh_api_base', value: value);
    widget.api.baseUrl = value;
    if (mounted) {
      setState(() {
        error = null;
        message = 'نشانی سرور ذخیره شد.';
      });
    }
  }

  Future<void> checkServer() async {
    final value = server.text.trim().replaceAll(RegExp(r'/+
    setState(() { busy = true; error = null; message = null; });
    try {
      final address = email.text.trim();
      if (register) await widget.api.send('/auth/register', {'email':address,'password':password.text});
      final result = await widget.api.send('/auth/login', {'email':address,'password':password.text});
      final value = result['access_token'];
      if (value is! String || value.isEmpty) throw Exception('پاسخ ورود معتبر نیست.');
      widget.onLogin(value);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ',''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth:440), child: Form(
        key: form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: 112, height: 112,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF2A064D),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: gold, width: 2),
              boxShadow: const [BoxShadow(color: Color(0x336A16B8), blurRadius: 22, spreadRadius: 2)],
            ),
            child: const Icon(Icons.account_balance_rounded, size: 64, color: gold),
          ),
          const SizedBox(height:12),
          Text('کوروش', textAlign:TextAlign.center, style:Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height:8),
          Text(register ? 'ساخت حساب کاربری' : 'به کوروش خوش آمدید', textAlign:TextAlign.center),
          const SizedBox(height:24),
          TextFormField(
            controller: server,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'نشانی سرور کوروش (HTTPS)',
              prefixIcon: Icon(Icons.dns_outlined),
              hintText: 'https://api.example.com',
            ),
          ),
          Row(children: [
            Expanded(child: TextButton(
              onPressed: busy || checkingServer ? null : saveServer,
              child: const Text('ذخیره نشانی سرور'),
            )),
            Expanded(child: TextButton.icon(
              onPressed: busy || checkingServer ? null : checkServer,
              icon: checkingServer
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.wifi_tethering),
              label: const Text('آزمایش اتصال'),
            )),
          ]),
          if (message != null) Text(message!, style: const TextStyle(color:brand)),
          TextFormField(controller:email, keyboardType:TextInputType.emailAddress,
            decoration:const InputDecoration(labelText:'ایمیل',prefixIcon:Icon(Icons.email_outlined)),
            validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'ایمیل معتبر وارد کنید.'),
          const SizedBox(height:14),
          TextFormField(controller:password, obscureText:obscure,
            decoration:InputDecoration(labelText:'رمز عبور',prefixIcon:const Icon(Icons.lock_outline),
              suffixIcon:IconButton(onPressed:()=>setState(()=>obscure=!obscure),icon:Icon(obscure?Icons.visibility:Icons.visibility_off))),
            validator:(v)=>(v ?? '').length >= 8 ? null : 'رمز عبور باید حداقل ۸ نویسه باشد.'),
          const SizedBox(height:12),
          if (error != null) Text(error!,style:const TextStyle(color:Colors.red)),
          const SizedBox(height:8),
          FilledButton(onPressed:busy?null:submit, child:Padding(padding:const EdgeInsets.all(12),
            child:busy?const SizedBox(height:20,width:20,child:CircularProgressIndicator(strokeWidth:2))
              :Text(register?'ثبت‌نام و ورود':'ورود به حساب'))),
          TextButton(onPressed:busy?null:()=>setState(() { register = !register; error = null; }),
            child:Text(register?'حساب دارید؟ وارد شوید':'حساب ندارید؟ ثبت‌نام کنید')),
          const Text('برای استفاده روی گوشی واقعی، نشانی HTTPS سرور فعال کوروش را وارد و ذخیره کنید.',
            textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:Colors.grey)),
        ]),
      )),
    ))),
  );
}

class ChatHubPage extends StatefulWidget {
  const ChatHubPage({required this.api, required this.token, super.key});
  final Api api;
  final String token;
  @override
  State<ChatHubPage> createState() => _ChatHubPageState();
}

class _ChatHubPageState extends State<ChatHubPage> {
  final search = TextEditingController();
  List<dynamic> conversations = [];
  List<dynamic> users = [];
  final Set<int> selectedUserIds = {};
  bool loading = true, searching = false;
  int? currentUserId;
  String? error;

  @override
  void initState() { super.initState(); loadConversations(); }
  @override
  void dispose() { search.dispose(); super.dispose(); }

  Future<void> loadConversations() async {
    setState(() { loading = true; error = null; });
    try {
      final results = await Future.wait([
        widget.api.conversations(widget.token),
        widget.api.me(widget.token),
      ]);
      final result = results[0];
      final profile = results[1];
      if (mounted) setState(() {
        conversations = (result['items'] as List?) ?? [];
        currentUserId = profile['id'] as int?;
        loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> findUsers() async {
    final query = search.text.trim();
    if (query.length < 2) {
      setState(() { users = []; error = 'برای جست‌وجو حداقل دو نویسه وارد کنید.'; });
      return;
    }
    setState(() { searching = true; error = null; });
    try {
      final result = await widget.api.searchUsers(widget.token, query);
      if (mounted) setState(() { users = (result['items'] as List?) ?? []; selectedUserIds.clear(); searching = false; });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); searching = false; });
    }
  }

  Future<void> openUser(Map<String, dynamic> user) async {
    try {
      final created = await widget.api.createConversation(widget.token, [user['id'] as int]);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatThreadPage(
        api: widget.api, token: widget.token,
        conversationId: created['id'] as int,
        currentUserId: currentUserId ?? 0,
        title: (user['display_name'] ?? 'گفتگوی جدید').toString(),
      )));
      loadConversations();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> createGroup() async {
    if (selectedUserIds.length < 2) return;
    try {
      final ids = selectedUserIds.toList();
      final nameController = TextEditingController();
      final groupName = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('نام گروه کوروش'),
          content: TextField(controller: nameController, autofocus: true, maxLength: 80,
            decoration: const InputDecoration(hintText: 'مثلاً دوستان یا خانواده')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, nameController.text.trim()), child: const Text('ساخت گروه')),
          ],
        ),
      );
      nameController.dispose();
      if (groupName == null || groupName.trim().isEmpty) return;
      final created = await widget.api.createConversation(widget.token, ids, name: groupName);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatThreadPage(
        api: widget.api, token: widget.token,
        conversationId: created['id'] as int,
        currentUserId: currentUserId ?? 0,
        title: (created['name'] ?? groupName).toString(),
        isGroup: true,
      )));
      if (mounted) setState(() => selectedUserIds.clear());
      loadConversations();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> openConversation(Map<String, dynamic> item) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatThreadPage(
      api: widget.api, token: widget.token,
      conversationId: item['id'] as int,
      currentUserId: currentUserId ?? 0,
      title: (item['name'] ?? item['member_names'] ?? 'گفتگو #${item['id']}').toString(),
      isGroup: (item['member_count'] as int? ?? 2) >= 3,
    )));
    loadConversations();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('پیام‌رسان کوروش'), actions: [
      IconButton(onPressed: loadConversations, icon: const Icon(Icons.refresh))
    ]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      TextField(
        controller: search,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => findUsers(),
        decoration: InputDecoration(
          labelText: 'جست‌وجوی افراد با نام نمایشی',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: IconButton(onPressed: searching ? null : findUsers, icon: const Icon(Icons.person_search)),
          border: const OutlineInputBorder(),
        ),
      ),
      if (searching) const LinearProgressIndicator(),
      if (users.isNotEmpty) ...[
        const Padding(padding: EdgeInsets.only(top: 18, bottom: 8), child: Text('افراد پیدا شده', style: TextStyle(fontWeight: FontWeight.bold))),
        ...users.map((raw) {
          final user = Map<String, dynamic>.from(raw as Map);
          final userId = user['id'] as int;
          return ListTile(
            leading: Checkbox(
              value: selectedUserIds.contains(userId),
              onChanged: (checked) => setState(() {
                if (checked == true && selectedUserIds.length < 99) {
                  selectedUserIds.add(userId);
                } else {
                  selectedUserIds.remove(userId);
                }
              }),
            ),
            title: Text((user['display_name'] ?? 'کاربر کوروش').toString()),
            subtitle: const Text('انتخاب برای گروه یا گفت‌وگوی خصوصی'),
            trailing: IconButton(icon: const Icon(Icons.chat_bubble_outline), onPressed: () => openUser(user)),
            onTap: () => setState(() {
              if (selectedUserIds.contains(userId)) {
                selectedUserIds.remove(userId);
              } else if (selectedUserIds.length < 99) {
                selectedUserIds.add(userId);
              }
            }),
          );
        }),
        if (selectedUserIds.length >= 2)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton.icon(
              onPressed: createGroup,
              icon: const Icon(Icons.group_add_outlined),
              label: Text('ساخت گروه با ${selectedUserIds.length} عضو'),
            ),
          ),
      ],
      if (error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(error!, style: const TextStyle(color: Colors.red))),
      const Divider(height: 28),
      Row(children: [
        const Expanded(child: Text('گفت‌وگوهای من', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17))),
        TextButton(onPressed: loadConversations, child: const Text('به‌روزرسانی')),
      ]),
      if (loading) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
      if (!loading && conversations.isEmpty) const Padding(
        padding: EdgeInsets.all(24),
        child: Text('هنوز گفت‌وگویی ندارید. نام یک کاربر را جست‌وجو کنید و پیام بدهید.', textAlign: TextAlign.center),
      ),
      ...conversations.map((raw) {
        final item = Map<String, dynamic>.from(raw as Map);
        return Card(
          child: ListTile(
            leading: const CircleAvatar(backgroundColor: Color(0xFFEDE0FA), child: Icon(Icons.chat_bubble_outline, color: brand)),
            title: Text((item['name'] ?? item['member_names'] ?? 'گفتگو #${item['id']}').toString()),
            subtitle: Text((item['last_message'] ?? 'هنوز پیامی ارسال نشده است').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => openConversation(item),
          ),
        );
      }),
    ]),
  );
}

class ChatThreadPage extends StatefulWidget {
  const ChatThreadPage({required this.api, required this.token, required this.conversationId, required this.currentUserId, required this.title, this.isGroup = false, super.key});
  final Api api;
  final String token;
  final int conversationId;
  final int currentUserId;
  final String title;
  final bool isGroup;
  @override
  State<ChatThreadPage> createState() => _ChatThreadPageState();
}

class _ChatThreadPageState extends State<ChatThreadPage> {
  final composer = TextEditingController();
  final scroll = ScrollController();
  List<dynamic> messages = [];
  bool loading = true, sending = false, uploadingImage = false;
  String? error;
  late String title;

  @override
  void initState() { super.initState(); title = widget.title; loadMessages(); }
  @override
  void dispose() { composer.dispose(); scroll.dispose(); super.dispose(); }

  Future<void> loadMessages() async {
    try {
      final result = await widget.api.messages(widget.token, widget.conversationId);
      if (mounted) setState(() { messages = (result['items'] as List?) ?? []; loading = false; error = null; });
    } catch (e) {
      if (mounted) setState(() { loading = false; error = e.toString(); });
    }
  }

  Future<void> renameGroup() async {
    final controller = TextEditingController(text: title);
    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تغییر نام گروه'),
        content: TextField(controller: controller, autofocus: true, maxLength: 80,
          decoration: const InputDecoration(labelText: 'نام جدید گروه')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('ذخیره')),
        ],
      ),
    );
    controller.dispose();
    if (newName == null || newName.trim().isEmpty || newName.trim() == title) return;
    try {
      final result = await widget.api.renameConversation(widget.token, widget.conversationId, newName);
      if (mounted) setState(() { title = (result['name'] ?? newName).toString(); error = null; });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> pickAndSendImage() async {
    if (uploadingImage || sending) return;
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1920);
      if (picked == null) return;
      setState(() { uploadingImage = true; error = null; });
      final uploaded = await widget.api.uploadImage(widget.token, widget.conversationId, picked.name, await picked.readAsBytes());
      await widget.api.sendMessage(widget.token, widget.conversationId, 'تصویر', '${DateTime.now().microsecondsSinceEpoch}', attachmentId: uploaded['id'] as String);
      await loadMessages();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => uploadingImage = false);
    }
  }

  Future<void> send() async {
    final body = composer.text.trim();
    if (body.isEmpty || sending) return;
    setState(() { sending = true; error = null; });
    try {
      final id = '${DateTime.now().microsecondsSinceEpoch}';
      await widget.api.sendMessage(widget.token, widget.conversationId, body, id);
      composer.clear();
      await loadMessages();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: [
      if (widget.isGroup) IconButton(onPressed: renameGroup, icon: const Icon(Icons.edit_outlined), tooltip: 'تغییر نام گروه'),
      IconButton(onPressed: loadMessages, icon: const Icon(Icons.refresh), tooltip: 'دریافت پیام‌های جدید')
    ]),
    body: Column(children: [
      Expanded(child: loading
        ? const Center(child: CircularProgressIndicator())
        : messages.isEmpty
          ? const Center(child: Text('اولین پیام این گفت‌وگو را بفرستید.'))
          : ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.all(12),
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final item = Map<String, dynamic>.from(messages[index] as Map);
                final mine = item['sender_id'] == widget.currentUserId;
                return Align(
                  alignment: mine ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: mine ? const Color(0xFFDCC5F3) : const Color(0xFFEDE0FA),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item['attachment_id'] is String) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              widget.api.url('/chat/attachments/${item['attachment_id']}').toString(),
                              headers: widget.api.authHeaders(widget.token),
                              width: 220, height: 180, fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox(width: 220, height: 100, child: Center(child: Text('نمایش تصویر ممکن نیست'))),
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        if ((item['body'] ?? '').toString() != 'تصویر') Text((item['body'] ?? '').toString()),
                        const SizedBox(height: 3),
                        Text(mine ? 'شما' : 'مخاطب', style: const TextStyle(fontSize: 10, color: Colors.black54)),
                      ],
                    ),
                  ),
                );
              },
            )),
      if (error != null) Padding(padding: const EdgeInsets.all(6), child: Text(error!, style: const TextStyle(color: Colors.red))),
      SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Row(children: [
          IconButton(
            onPressed: uploadingImage || sending ? null : pickAndSendImage,
            tooltip: 'ارسال تصویر',
            icon: uploadingImage ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.image_outlined),
          ),
          Expanded(child: TextField(
            controller: composer,
            minLines: 1,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => send(),
            decoration: const InputDecoration(hintText: 'پیام خود را بنویسید...', border: OutlineInputBorder()),
          )),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: sending ? null : send, icon: sending
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.send_rounded)),
        ]),
      )),
    ]),
  );
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({required this.api,required this.token,required this.onLogout,super.key});
  final Api api; final String token; final VoidCallback onLogout;
  @override
  State<ProfilePage> createState()=>_ProfilePageState();
}
class _ProfilePageState extends State<ProfilePage> {
  final name=TextEditingController(), avatar=TextEditingController();
  bool loading=true,saving=false;
  String? email,error,message;
  @override
  void initState(){super.initState();load();}
  @override
  void dispose(){name.dispose();avatar.dispose();super.dispose();}
  Future<void> load() async {
    try {
      final data=await widget.api.me(widget.token);
      if(!mounted)return;
      setState(() {email=data['email']?.toString();name.text=(data['display_name']??'').toString();avatar.text=(data['avatar_url']??'').toString();loading=false;});
    } catch(e) {if(mounted)setState(() { error = e.toString(); loading = false; });}
  }
  Future<void> save() async {
    setState(() { saving = true; error = null; message = null; });
    try {
      await widget.api.patch(widget.token, {'display_name':name.text.trim().isEmpty?null:name.text.trim(),'avatar_url':avatar.text.trim().isEmpty?null:avatar.text.trim()});
      if(mounted)setState(() { message = 'پروفایل ذخیره شد.'; });
    } catch(e) {if(mounted)setState(() { error = e.toString(); });}
    finally {if(mounted)setState(() { saving = false; });}
  }
  @override
  Widget build(BuildContext context) {
    if(loading)return const Scaffold(body:Center(child:CircularProgressIndicator()));
    return Scaffold(appBar:AppBar(title:const Text('حساب کاربری'),actions:[IconButton(onPressed:widget.onLogout,icon:const Icon(Icons.logout))]),
      body:ListView(padding:const EdgeInsets.all(24),children:[
        const CircleAvatar(radius:40,child:Icon(Icons.person_outline,size:44)),
        const SizedBox(height:12),
        Text(email??'',textAlign:TextAlign.center),
        const SizedBox(height:24),
        TextField(controller:name,maxLength:50,decoration:const InputDecoration(labelText:'نام نمایشی',prefixIcon:Icon(Icons.badge_outlined))),
        const SizedBox(height:12),
        TextField(controller:avatar,keyboardType:TextInputType.url,decoration:const InputDecoration(labelText:'نشانی تصویر پروفایل (اختیاری)',prefixIcon:Icon(Icons.image_outlined))),
        if(error!=null)Text(error!,style:const TextStyle(color:Colors.red)),
        if(message!=null)Text(message!,style:const TextStyle(color:brand)),
        const SizedBox(height:12),
        FilledButton(onPressed:saving?null:save,child:saving?const CircularProgressIndicator():const Text('ذخیره پروفایل')),
        const SizedBox(height:24),
        ListTile(
          leading: const Icon(Icons.chat_outlined),
          title: const Text('پیام‌رسان کوروش'),
          subtitle: const Text('جست‌وجوی افراد و گفت‌وگوی متنی'),
          trailing: const Icon(Icons.chevron_left),
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => ChatHubPage(api: widget.api, token: widget.token),
          )),
        ),
        const ListTile(leading:Icon(Icons.people_outline),title:Text('شبکه اجتماعی'),subtitle:Text('در مرحله توسعه')),
        const ListTile(leading:Icon(Icons.smart_toy_outlined),title:Text('دستیار هوشمند'),subtitle:Text('در مرحله توسعه')),
      ]));
  }
}
), '');
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      setState(() { error = 'ابتدا نشانی معتبر HTTPS سرور را وارد کنید.'; message = null; });
      return;
    }
    setState(() { checkingServer = true; error = null; message = null; });
    try {
      widget.api.baseUrl = value;
      final result = await widget.api.health();
      if (result['status'] != 'ok') throw Exception('پاسخ سلامت سرور معتبر نیست.');
      await secureStorage.write(key: 'kourosh_api_base', value: value);
      if (mounted) setState(() { message = 'اتصال به سرور کوروش برقرار است.'; error = null; });
    } catch (e) {
      if (mounted) setState(() {
        error = 'اتصال برقرار نشد؛ نشانی سرور یا وضعیت سرویس را بررسی کنید. (' + e.toString().replaceFirst('Exception: ', '') + ')';
      });
    } finally {
      if (mounted) setState(() => checkingServer = false);
    }
  }

  Future<void> submit() async {
    if (!form.currentState!.validate()) return;
    setState(() { busy = true; error = null; message = null; });
    try {
      final address = email.text.trim();
      if (register) await widget.api.send('/auth/register', {'email':address,'password':password.text});
      final result = await widget.api.send('/auth/login', {'email':address,'password':password.text});
      final value = result['access_token'];
      if (value is! String || value.isEmpty) throw Exception('پاسخ ورود معتبر نیست.');
      widget.onLogin(value);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ',''));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth:440), child: Form(
        key: form,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: 112, height: 112,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF2A064D),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: gold, width: 2),
              boxShadow: const [BoxShadow(color: Color(0x336A16B8), blurRadius: 22, spreadRadius: 2)],
            ),
            child: const Icon(Icons.account_balance_rounded, size: 64, color: gold),
          ),
          const SizedBox(height:12),
          Text('کوروش', textAlign:TextAlign.center, style:Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height:8),
          Text(register ? 'ساخت حساب کاربری' : 'به کوروش خوش آمدید', textAlign:TextAlign.center),
          const SizedBox(height:24),
          TextFormField(
            controller: server,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'نشانی سرور کوروش (HTTPS)',
              prefixIcon: Icon(Icons.dns_outlined),
              hintText: 'https://api.example.com',
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(onPressed: saveServer, child: const Text('ذخیره نشانی سرور')),
          ),
          if (message != null) Text(message!, style: const TextStyle(color:brand)),
          TextFormField(controller:email, keyboardType:TextInputType.emailAddress,
            decoration:const InputDecoration(labelText:'ایمیل',prefixIcon:Icon(Icons.email_outlined)),
            validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'ایمیل معتبر وارد کنید.'),
          const SizedBox(height:14),
          TextFormField(controller:password, obscureText:obscure,
            decoration:InputDecoration(labelText:'رمز عبور',prefixIcon:const Icon(Icons.lock_outline),
              suffixIcon:IconButton(onPressed:()=>setState(()=>obscure=!obscure),icon:Icon(obscure?Icons.visibility:Icons.visibility_off))),
            validator:(v)=>(v ?? '').length >= 8 ? null : 'رمز عبور باید حداقل ۸ نویسه باشد.'),
          const SizedBox(height:12),
          if (error != null) Text(error!,style:const TextStyle(color:Colors.red)),
          const SizedBox(height:8),
          FilledButton(onPressed:busy?null:submit, child:Padding(padding:const EdgeInsets.all(12),
            child:busy?const SizedBox(height:20,width:20,child:CircularProgressIndicator(strokeWidth:2))
              :Text(register?'ثبت‌نام و ورود':'ورود به حساب'))),
          TextButton(onPressed:busy?null:()=>setState(() { register = !register; error = null; }),
            child:Text(register?'حساب دارید؟ وارد شوید':'حساب ندارید؟ ثبت‌نام کنید')),
          const Text('برای استفاده روی گوشی واقعی، نشانی HTTPS سرور فعال کوروش را وارد و ذخیره کنید.',
            textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:Colors.grey)),
        ]),
      )),
    ))),
  );
}

class ChatHubPage extends StatefulWidget {
  const ChatHubPage({required this.api, required this.token, super.key});
  final Api api;
  final String token;
  @override
  State<ChatHubPage> createState() => _ChatHubPageState();
}

class _ChatHubPageState extends State<ChatHubPage> {
  final search = TextEditingController();
  List<dynamic> conversations = [];
  List<dynamic> users = [];
  final Set<int> selectedUserIds = {};
  bool loading = true, searching = false;
  int? currentUserId;
  String? error;

  @override
  void initState() { super.initState(); loadConversations(); }
  @override
  void dispose() { search.dispose(); super.dispose(); }

  Future<void> loadConversations() async {
    setState(() { loading = true; error = null; });
    try {
      final results = await Future.wait([
        widget.api.conversations(widget.token),
        widget.api.me(widget.token),
      ]);
      final result = results[0];
      final profile = results[1];
      if (mounted) setState(() {
        conversations = (result['items'] as List?) ?? [];
        currentUserId = profile['id'] as int?;
        loading = false;
      });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); loading = false; });
    }
  }

  Future<void> findUsers() async {
    final query = search.text.trim();
    if (query.length < 2) {
      setState(() { users = []; error = 'برای جست‌وجو حداقل دو نویسه وارد کنید.'; });
      return;
    }
    setState(() { searching = true; error = null; });
    try {
      final result = await widget.api.searchUsers(widget.token, query);
      if (mounted) setState(() { users = (result['items'] as List?) ?? []; selectedUserIds.clear(); searching = false; });
    } catch (e) {
      if (mounted) setState(() { error = e.toString(); searching = false; });
    }
  }

  Future<void> openUser(Map<String, dynamic> user) async {
    try {
      final created = await widget.api.createConversation(widget.token, [user['id'] as int]);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatThreadPage(
        api: widget.api, token: widget.token,
        conversationId: created['id'] as int,
        currentUserId: currentUserId ?? 0,
        title: (user['display_name'] ?? 'گفتگوی جدید').toString(),
      )));
      loadConversations();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> createGroup() async {
    if (selectedUserIds.length < 2) return;
    try {
      final ids = selectedUserIds.toList();
      final nameController = TextEditingController();
      final groupName = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('نام گروه کوروش'),
          content: TextField(controller: nameController, autofocus: true, maxLength: 80,
            decoration: const InputDecoration(hintText: 'مثلاً دوستان یا خانواده')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
            FilledButton(onPressed: () => Navigator.pop(dialogContext, nameController.text.trim()), child: const Text('ساخت گروه')),
          ],
        ),
      );
      nameController.dispose();
      if (groupName == null || groupName.trim().isEmpty) return;
      final created = await widget.api.createConversation(widget.token, ids, name: groupName);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatThreadPage(
        api: widget.api, token: widget.token,
        conversationId: created['id'] as int,
        currentUserId: currentUserId ?? 0,
        title: (created['name'] ?? groupName).toString(),
        isGroup: true,
      )));
      if (mounted) setState(() => selectedUserIds.clear());
      loadConversations();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> openConversation(Map<String, dynamic> item) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatThreadPage(
      api: widget.api, token: widget.token,
      conversationId: item['id'] as int,
      currentUserId: currentUserId ?? 0,
      title: (item['name'] ?? item['member_names'] ?? 'گفتگو #${item['id']}').toString(),
      isGroup: (item['member_count'] as int? ?? 2) >= 3,
    )));
    loadConversations();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('پیام‌رسان کوروش'), actions: [
      IconButton(onPressed: loadConversations, icon: const Icon(Icons.refresh))
    ]),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      TextField(
        controller: search,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => findUsers(),
        decoration: InputDecoration(
          labelText: 'جست‌وجوی افراد با نام نمایشی',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: IconButton(onPressed: searching ? null : findUsers, icon: const Icon(Icons.person_search)),
          border: const OutlineInputBorder(),
        ),
      ),
      if (searching) const LinearProgressIndicator(),
      if (users.isNotEmpty) ...[
        const Padding(padding: EdgeInsets.only(top: 18, bottom: 8), child: Text('افراد پیدا شده', style: TextStyle(fontWeight: FontWeight.bold))),
        ...users.map((raw) {
          final user = Map<String, dynamic>.from(raw as Map);
          final userId = user['id'] as int;
          return ListTile(
            leading: Checkbox(
              value: selectedUserIds.contains(userId),
              onChanged: (checked) => setState(() {
                if (checked == true && selectedUserIds.length < 99) {
                  selectedUserIds.add(userId);
                } else {
                  selectedUserIds.remove(userId);
                }
              }),
            ),
            title: Text((user['display_name'] ?? 'کاربر کوروش').toString()),
            subtitle: const Text('انتخاب برای گروه یا گفت‌وگوی خصوصی'),
            trailing: IconButton(icon: const Icon(Icons.chat_bubble_outline), onPressed: () => openUser(user)),
            onTap: () => setState(() {
              if (selectedUserIds.contains(userId)) {
                selectedUserIds.remove(userId);
              } else if (selectedUserIds.length < 99) {
                selectedUserIds.add(userId);
              }
            }),
          );
        }),
        if (selectedUserIds.length >= 2)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton.icon(
              onPressed: createGroup,
              icon: const Icon(Icons.group_add_outlined),
              label: Text('ساخت گروه با ${selectedUserIds.length} عضو'),
            ),
          ),
      ],
      if (error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(error!, style: const TextStyle(color: Colors.red))),
      const Divider(height: 28),
      Row(children: [
        const Expanded(child: Text('گفت‌وگوهای من', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17))),
        TextButton(onPressed: loadConversations, child: const Text('به‌روزرسانی')),
      ]),
      if (loading) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
      if (!loading && conversations.isEmpty) const Padding(
        padding: EdgeInsets.all(24),
        child: Text('هنوز گفت‌وگویی ندارید. نام یک کاربر را جست‌وجو کنید و پیام بدهید.', textAlign: TextAlign.center),
      ),
      ...conversations.map((raw) {
        final item = Map<String, dynamic>.from(raw as Map);
        return Card(
          child: ListTile(
            leading: const CircleAvatar(backgroundColor: Color(0xFFEDE0FA), child: Icon(Icons.chat_bubble_outline, color: brand)),
            title: Text((item['name'] ?? item['member_names'] ?? 'گفتگو #${item['id']}').toString()),
            subtitle: Text((item['last_message'] ?? 'هنوز پیامی ارسال نشده است').toString(), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: const Icon(Icons.chevron_left),
            onTap: () => openConversation(item),
          ),
        );
      }),
    ]),
  );
}

class ChatThreadPage extends StatefulWidget {
  const ChatThreadPage({required this.api, required this.token, required this.conversationId, required this.currentUserId, required this.title, this.isGroup = false, super.key});
  final Api api;
  final String token;
  final int conversationId;
  final int currentUserId;
  final String title;
  final bool isGroup;
  @override
  State<ChatThreadPage> createState() => _ChatThreadPageState();
}

class _ChatThreadPageState extends State<ChatThreadPage> {
  final composer = TextEditingController();
  final scroll = ScrollController();
  List<dynamic> messages = [];
  bool loading = true, sending = false, uploadingImage = false;
  String? error;
  late String title;

  @override
  void initState() { super.initState(); title = widget.title; loadMessages(); }
  @override
  void dispose() { composer.dispose(); scroll.dispose(); super.dispose(); }

  Future<void> loadMessages() async {
    try {
      final result = await widget.api.messages(widget.token, widget.conversationId);
      if (mounted) setState(() { messages = (result['items'] as List?) ?? []; loading = false; error = null; });
    } catch (e) {
      if (mounted) setState(() { loading = false; error = e.toString(); });
    }
  }

  Future<void> renameGroup() async {
    final controller = TextEditingController(text: title);
    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('تغییر نام گروه'),
        content: TextField(controller: controller, autofocus: true, maxLength: 80,
          decoration: const InputDecoration(labelText: 'نام جدید گروه')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('انصراف')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: const Text('ذخیره')),
        ],
      ),
    );
    controller.dispose();
    if (newName == null || newName.trim().isEmpty || newName.trim() == title) return;
    try {
      final result = await widget.api.renameConversation(widget.token, widget.conversationId, newName);
      if (mounted) setState(() { title = (result['name'] ?? newName).toString(); error = null; });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  Future<void> pickAndSendImage() async {
    if (uploadingImage || sending) return;
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1920);
      if (picked == null) return;
      setState(() { uploadingImage = true; error = null; });
      final uploaded = await widget.api.uploadImage(widget.token, widget.conversationId, picked.name, await picked.readAsBytes());
      await widget.api.sendMessage(widget.token, widget.conversationId, 'تصویر', '${DateTime.now().microsecondsSinceEpoch}', attachmentId: uploaded['id'] as String);
      await loadMessages();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => uploadingImage = false);
    }
  }

  Future<void> send() async {
    final body = composer.text.trim();
    if (body.isEmpty || sending) return;
    setState(() { sending = true; error = null; });
    try {
      final id = '${DateTime.now().microsecondsSinceEpoch}';
      await widget.api.sendMessage(widget.token, widget.conversationId, body, id);
      composer.clear();
      await loadMessages();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: [
      if (widget.isGroup) IconButton(onPressed: renameGroup, icon: const Icon(Icons.edit_outlined), tooltip: 'تغییر نام گروه'),
      IconButton(onPressed: loadMessages, icon: const Icon(Icons.refresh), tooltip: 'دریافت پیام‌های جدید')
    ]),
    body: Column(children: [
      Expanded(child: loading
        ? const Center(child: CircularProgressIndicator())
        : messages.isEmpty
          ? const Center(child: Text('اولین پیام این گفت‌وگو را بفرستید.'))
          : ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.all(12),
              itemCount: messages.length,
              itemBuilder: (context, index) {
                final item = Map<String, dynamic>.from(messages[index] as Map);
                final mine = item['sender_id'] == widget.currentUserId;
                return Align(
                  alignment: mine ? Alignment.centerLeft : Alignment.centerRight,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: mine ? const Color(0xFFDCC5F3) : const Color(0xFFEDE0FA),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (item['attachment_id'] is String) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              widget.api.url('/chat/attachments/${item['attachment_id']}').toString(),
                              headers: widget.api.authHeaders(widget.token),
                              width: 220, height: 180, fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => const SizedBox(width: 220, height: 100, child: Center(child: Text('نمایش تصویر ممکن نیست'))),
                            ),
                          ),
                          const SizedBox(height: 6),
                        ],
                        if ((item['body'] ?? '').toString() != 'تصویر') Text((item['body'] ?? '').toString()),
                        const SizedBox(height: 3),
                        Text(mine ? 'شما' : 'مخاطب', style: const TextStyle(fontSize: 10, color: Colors.black54)),
                      ],
                    ),
                  ),
                );
              },
            )),
      if (error != null) Padding(padding: const EdgeInsets.all(6), child: Text(error!, style: const TextStyle(color: Colors.red))),
      SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Row(children: [
          IconButton(
            onPressed: uploadingImage || sending ? null : pickAndSendImage,
            tooltip: 'ارسال تصویر',
            icon: uploadingImage ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.image_outlined),
          ),
          Expanded(child: TextField(
            controller: composer,
            minLines: 1,
            maxLines: 4,
            textInputAction: TextInputAction.send,
            onSubmitted: (_) => send(),
            decoration: const InputDecoration(hintText: 'پیام خود را بنویسید...', border: OutlineInputBorder()),
          )),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: sending ? null : send, icon: sending
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.send_rounded)),
        ]),
      )),
    ]),
  );
}

class ProfilePage extends StatefulWidget {
  const ProfilePage({required this.api,required this.token,required this.onLogout,super.key});
  final Api api; final String token; final VoidCallback onLogout;
  @override
  State<ProfilePage> createState()=>_ProfilePageState();
}
class _ProfilePageState extends State<ProfilePage> {
  final name=TextEditingController(), avatar=TextEditingController();
  bool loading=true,saving=false;
  String? email,error,message;
  @override
  void initState(){super.initState();load();}
  @override
  void dispose(){name.dispose();avatar.dispose();super.dispose();}
  Future<void> load() async {
    try {
      final data=await widget.api.me(widget.token);
      if(!mounted)return;
      setState(() {email=data['email']?.toString();name.text=(data['display_name']??'').toString();avatar.text=(data['avatar_url']??'').toString();loading=false;});
    } catch(e) {if(mounted)setState(() { error = e.toString(); loading = false; });}
  }
  Future<void> save() async {
    setState(() { saving = true; error = null; message = null; });
    try {
      await widget.api.patch(widget.token, {'display_name':name.text.trim().isEmpty?null:name.text.trim(),'avatar_url':avatar.text.trim().isEmpty?null:avatar.text.trim()});
      if(mounted)setState(() { message = 'پروفایل ذخیره شد.'; });
    } catch(e) {if(mounted)setState(() { error = e.toString(); });}
    finally {if(mounted)setState(() { saving = false; });}
  }
  @override
  Widget build(BuildContext context) {
    if(loading)return const Scaffold(body:Center(child:CircularProgressIndicator()));
    return Scaffold(appBar:AppBar(title:const Text('حساب کاربری'),actions:[IconButton(onPressed:widget.onLogout,icon:const Icon(Icons.logout))]),
      body:ListView(padding:const EdgeInsets.all(24),children:[
        const CircleAvatar(radius:40,child:Icon(Icons.person_outline,size:44)),
        const SizedBox(height:12),
        Text(email??'',textAlign:TextAlign.center),
        const SizedBox(height:24),
        TextField(controller:name,maxLength:50,decoration:const InputDecoration(labelText:'نام نمایشی',prefixIcon:Icon(Icons.badge_outlined))),
        const SizedBox(height:12),
        TextField(controller:avatar,keyboardType:TextInputType.url,decoration:const InputDecoration(labelText:'نشانی تصویر پروفایل (اختیاری)',prefixIcon:Icon(Icons.image_outlined))),
        if(error!=null)Text(error!,style:const TextStyle(color:Colors.red)),
        if(message!=null)Text(message!,style:const TextStyle(color:brand)),
        const SizedBox(height:12),
        FilledButton(onPressed:saving?null:save,child:saving?const CircularProgressIndicator():const Text('ذخیره پروفایل')),
        const SizedBox(height:24),
        ListTile(
          leading: const Icon(Icons.chat_outlined),
          title: const Text('پیام‌رسان کوروش'),
          subtitle: const Text('جست‌وجوی افراد و گفت‌وگوی متنی'),
          trailing: const Icon(Icons.chevron_left),
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => ChatHubPage(api: widget.api, token: widget.token),
          )),
        ),
        const ListTile(leading:Icon(Icons.people_outline),title:Text('شبکه اجتماعی'),subtitle:Text('در مرحله توسعه')),
        const ListTile(leading:Icon(Icons.smart_toy_outlined),title:Text('دستیار هوشمند'),subtitle:Text('در مرحله توسعه')),
      ]));
  }
}
