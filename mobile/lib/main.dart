import 'package:flutter/material.dart';

void main() {
  runApp(const KouroshApp());
}

class KouroshApp extends StatelessWidget {
  const KouroshApp({super.key});

  @override
  Widget build(BuildContext context) {
    const brand = Color(0xFF176B5B);
    return MaterialApp(
      title: 'کوروش',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: brand),
        useMaterial3: true,
        fontFamily: 'Vazirmatn',
      ),
      home: const Directionality(
        textDirection: TextDirection.rtl,
        child: KouroshHomePage(),
      ),
    );
  }
}

class KouroshHomePage extends StatelessWidget {
  const KouroshHomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('کوروش'),
        centerTitle: true,
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.hub_rounded, size: 72, color: Color(0xFF176B5B)),
              const SizedBox(height: 20),
              Text(
                'ارتباطی فراتر از تصور',
                style: Theme.of(context).textTheme.headlineSmall,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              const Text(
                'به کوروش خوش آمدید. زیرساخت اولیه برنامه در حال آماده‌سازی است.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              const _StatusTile(
                icon: Icons.chat_bubble_outline,
                title: 'پیام‌رسانی',
                subtitle: 'در نقشه راه توسعه',
              ),
              const _StatusTile(
                icon: Icons.people_outline,
                title: 'شبکه اجتماعی',
                subtitle: 'در نقشه راه توسعه',
              ),
              const _StatusTile(
                icon: Icons.smart_toy_outlined,
                title: 'دستیار هوشمند',
                subtitle: 'در نقشه راه توسعه',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusTile extends StatelessWidget {
  const _StatusTile({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.lock_clock_outlined),
      ),
    );
  }
}
