import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
  Uri url(String path) => Uri.parse('$apiBaseUrl$path');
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
  Future<Map<String, dynamic>> createConversation(String token, int userId) async =>
    decode(await client.post(url('/chat/conversations'), headers: {'Authorization':'Bearer $token','Content-Type':'application/json'}, body: jsonEncode({'participant_ids':[userId]})));
  Future<Map<String, dynamic>> messages(String token, int conversationId) async =>
    decode(await client.get(url('/chat/conversations/$conversationId/messages'), headers: authHeaders(token)));
  Future<Map<String, dynamic>> sendMessage(String token, int conversationId, String body, String clientMessageId) async =>
    decode(await client.post(url('/chat/conversations/$conversationId/messages'), headers: {'Authorization':'Bearer $token','Content-Type':'application/json'}, body: jsonEncode({'body':body,'client_message_id':clientMessageId})));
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
  final form = GlobalKey<FormState>();
  final email = TextEditingController();
  final password = TextEditingController();
  bool register = false, busy = false, obscure = true;
  String? error;
  @override
  void dispose() { email.dispose(); password.dispose(); super.dispose(); }
  Future<void> submit() async {
    if (!form.currentState!.validate()) return;
    setState(() { busy = true; error = null; });
    try {
      final address = email.text.trim();
      if (register) await widget.api.send('/auth/register', {'email':address,'password':password.text});
      final result = await widget.api.send('/auth/login', {'email':address,'password':password.text});
      final value = result['access_token'];
      if (value is! String || value.isEmpty) throw Exception('پاسخ ورود معتبر نیست.');
      widget.onLogin(value);
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ',''));
    } finally { if (mounted) setState(() => busy = false); }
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
          const SizedBox(height:28),
          TextFormField(controller:email, keyboardType:TextInputType.emailAddress,
            decoration:const InputDecoration(labelText:'ایمیل',prefixIcon:Icon(Icons.email_outlined)),
            validator:(v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim()) ? null : 'ایمیل معتبر وارد کنید.'),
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
          const Text('نشانی سرور هنگام ساخت برنامه با KOUROSH_API_BASE تنظیم می‌شود.',
            textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:Colors.grey)),
        ]),
      )),
    ))),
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
        const ListTile(leading:Icon(Icons.chat_outlined),title:Text('پیام‌رسانی'),subtitle:Text('در مرحله توسعه')),
        const ListTile(leading:Icon(Icons.people_outline),title:Text('شبکه اجتماعی'),subtitle:Text('در مرحله توسعه')),
        const ListTile(leading:Icon(Icons.smart_toy_outlined),title:Text('دستیار هوشمند'),subtitle:Text('در مرحله توسعه')),
      ]));
  }
}
