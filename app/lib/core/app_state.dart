import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'realtime.dart';

/// Ilovaning umumiy holati: kirgan foydalanuvchi, til, mavzu, o'qilmaganlar soni
class AppState extends ChangeNotifier {
  User? me;

  /// Admin rejimi (login/parol serverdagi env'dan tekshiriladi)
  bool isAdmin = false;
  String lang = 'uz';
  ThemeMode themeMode = ThemeMode.system;
  int unreadNotifications = 0;
  int unreadChats = 0;
  bool ready = false;
  StreamSubscription<RtEvent>? _sub;

  /// Lenta, profil va boshqalar yangilanishi kerak bo'lganda oshiriladi
  int feedVersion = 0;

  Future<void> init() async {
    await Api.instance.load();
    final p = await SharedPreferences.getInstance();
    lang = p.getString('lang') ?? _systemLang();
    themeMode = ThemeMode.values[p.getInt('theme') ?? ThemeMode.system.index];
    Api.instance.onUnauthorized = logout;
    isAdmin = p.getBool('is_admin') ?? false;
    if (isAdmin && Api.instance.token != null) {
      try {
        await Api.instance.get('/admin/me');
      } on ApiException catch (e) {
        if (e.status == 401) {
          isAdmin = false;
          await p.remove('is_admin');
          await Api.instance.setToken(null);
        }
      }
    } else if (Api.instance.token != null) {
      try {
        final r = await Api.instance.get('/auth/me');
        me = User.fromJson(r['user'] as Json);
        _afterLogin();
      } on ApiException catch (e) {
        if (e.status == 401) await Api.instance.setToken(null);
        // tarmoq yo'q bo'lsa — token saqlanadi, keyinroq qayta urinib ko'riladi
        if (e.status == 0) me = null;
      }
    }
    ready = true;
    notifyListeners();
  }

  String _systemLang() {
    final l = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
    return ['uz', 'ru', 'en'].contains(l) ? l : 'uz';
  }

  Future<void> setLang(String l) async {
    lang = l;
    final p = await SharedPreferences.getInstance();
    await p.setString('lang', l);
    if (me != null) Api.instance.patch('/auth/me', {'lang': l}).ignore();
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode = m;
    final p = await SharedPreferences.getInstance();
    await p.setInt('theme', m.index);
    notifyListeners();
  }

  Future<void> loggedIn(String token, User user) async {
    await Api.instance.setToken(token);
    me = user;
    _afterLogin();
    notifyListeners();
  }

  Future<void> adminLoggedIn(String token) async {
    await Api.instance.setToken(token);
    isAdmin = true;
    final p = await SharedPreferences.getInstance();
    await p.setBool('is_admin', true);
    notifyListeners();
  }

  void _afterLogin() {
    Realtime.instance.connect();
    _sub?.cancel();
    _sub = Realtime.instance.stream.listen((e) {
      if (e.event == 'logout') {
        logout();
      } else if (e.event == 'notification') {
        unreadNotifications++;
        notifyListeners();
      } else if (e.event == 'message' || e.event == 'read') {
        refreshCounters();
      }
    });
    refreshCounters();
  }

  Future<void> refreshCounters() async {
    try {
      final n = await Api.instance.get('/notifications/unread');
      final d = await Api.instance.get('/dm');
      unreadNotifications = (n['count'] as num?)?.toInt() ?? 0;
      unreadChats = (d['unreadTotal'] as num?)?.toInt() ?? 0;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> reloadMe() async {
    try {
      final r = await Api.instance.get('/auth/me');
      me = User.fromJson(r['user'] as Json);
      notifyListeners();
    } catch (_) {}
  }

  void setMe(User u) {
    me = u;
    notifyListeners();
  }

  void bumpFeed() {
    feedVersion++;
    notifyListeners();
  }

  Future<void> logout() async {
    try {
      if (Api.instance.token != null) await Api.instance.post(isAdmin ? '/admin/logout' : '/auth/logout');
    } catch (_) {}
    if (isAdmin) {
      isAdmin = false;
      final p = await SharedPreferences.getInstance();
      await p.remove('is_admin');
    }
    Realtime.instance.disconnect();
    _sub?.cancel();
    await Api.instance.setToken(null);
    me = null;
    unreadChats = 0;
    unreadNotifications = 0;
    notifyListeners();
  }
}

/// Holatni widget daraxti bo'ylab tarqatish
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
