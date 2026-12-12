import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app_state.dart';
import 'screens/admin_screens.dart';
import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';
import 'ui/glass.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  final state = AppState()..init();
  runApp(AppScope(state: state, child: const MrgramApp()));
}

class MrgramApp extends StatelessWidget {
  const MrgramApp({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return MaterialApp(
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
        return GlassBackground(child: child!);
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
