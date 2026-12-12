import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app_state.dart';
import 'core/background.dart';
import 'core/notifier.dart';
import 'core/updater.dart';
import 'core/volume_keys.dart';
import 'screens/admin_screens.dart';
import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';
import 'ui/common.dart';
import 'ui/glass.dart';

/// Ilova bo'ylab navigatsiya (bildirishnoma bosilganda ekran ochish uchun)
final rootNavigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final state = AppState()..init();
  VolumeKeys.init(onUp: () => globalMuted.value = false);
  runApp(AppScope(state: state, child: const MrgramApp()));
  // og'ir bo'lmagan xizmatlar birinchi kadrdan keyin ishga tushadi — ilova tez ochiladi
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    await Notifier.instance.init();
    Updater.instance.start();
    Background.register();
  });
}

class MrgramApp extends StatefulWidget {
  const MrgramApp({super.key});
  @override
  State<MrgramApp> createState() => _MrgramAppState();
}

class _MrgramAppState extends State<MrgramApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final s = AppScope.read(context);
    s.foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      // qaytganda: soatdan ko'p o'tgan bo'lsa yangilanishni tekshirish, hisoblagichlarni yangilash
      final last = Updater.instance.lastCheck;
      if (last == null || DateTime.now().difference(last).inMinutes >= 60) Updater.instance.check();
      if (s.me != null) s.refreshCounters();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: 'mrgram',
      debugShowCheckedModeBanner: false,
      themeMode: s.themeMode,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      builder: (context, child) {
        final dark = context.isDark;
        SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
          systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        ));
        // Tizimdagi juda katta shrift sozlamasi tugma va ro'yxatlarni sig'dirmay qo'ymasligi uchun cheklanadi
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.05)),
          child: BackdropGroup(child: GlassBackground(child: child!)),
        );
      },
      home: !s.ready
          ? const _Splash()
          : s.isAdmin
              ? const AdminShell()
              : s.me == null
              ? const AuthScreen()
              : HomeShell(key: ValueKey(s.me!.id)),
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            MrgramMark(size: 88),
            SizedBox(height: 16),
            MrgramLogo(size: 34),
          ]),
        ),
      );
}
