import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/liquid_glass.dart';
import 'api.dart';
import 'models.dart';
import 'story_seen.dart';
import 'notifier.dart';
import 'push.dart';
import 'realtime.dart';
import 'tezlik.dart';
import 'updater.dart';

/// Qurilmada saqlangan akkaunt (bir nechta akkaunt orasida almashish uchun)
class SavedAccount {
  SavedAccount({required this.id, required this.username, required this.avatar, required this.token});
  final int id;
  String username;
  String avatar;
  String token;

  User get user => User(id: id, username: username, avatar: avatar);
  Json toJson() => {'id': id, 'username': username, 'avatar': avatar, 'token': token};
  static SavedAccount fromJson(Json j) =>
      SavedAccount(id: (j['id'] as num).toInt(), username: '${j['username'] ?? ''}', avatar: '${j['avatar'] ?? ''}', token: '${j['token'] ?? ''}');
}

/// Ilovaning umumiy holati: kirgan foydalanuvchi, til, mavzu, o'qilmaganlar soni
class AppState extends ChangeNotifier {
  User? me;

  /// Qurilmadagi barcha akkauntlar (joriy akkaunt ham shu ro'yxatda)
  List<SavedAccount> accounts = [];

  /// Admin rejimi (login/parol serverdagi env'dan tekshiriladi)
  bool isAdmin = false;
  String lang = 'uz';
  ThemeMode themeMode = ThemeMode.system;
  int unreadNotifications = 0;
  int unreadChats = 0;
  bool ready = false;
  StreamSubscription<RtEvent>? _sub;
  bool _switching = false;

  /// Lenta, profil va boshqalar yangilanishi kerak bo'lganda oshiriladi
  int feedVersion = 0;

  /// Yangi APK versiyasi bor (menyuda qizil nuqta)
  bool get updateAvailable => Updater.instance.available.value != null;

  /// Ilova oldingi planda turibdimi (aks holda real vaqt hodisalari tizim bildirishnomasi bo'lib chiqadi)
  bool foreground = true;

  /// Hozir ochiq turgan chat (uning xabarlari uchun bildirishnoma chiqmaydi, borlari olib tashlanadi)
  static int? get openChatId => Push.openChat;
  static set openChatId(int? id) => Push.setOpenChat(id);

  Future<void> init() async {
    Updater.instance.available.addListener(notifyListeners);
    await Api.instance.load();
    final p = await SharedPreferences.getInstance();
    int? themeIdx;
    try {
      lang = p.getString('lang') ?? _systemLang();
      themeIdx = p.getInt('theme');
      liquidGlassOn.value = p.getBool('liquid_glass') ?? true;
      Tezlik.start(p);
    } catch (_) {
      lang = _systemLang();
    }
    themeMode = ThemeMode.values[(themeIdx ?? ThemeMode.system.index).clamp(0, ThemeMode.values.length - 1)];
    Api.instance.onUnauthorized = () {
      if (!_switching) logout();
    };
    isAdmin = p.getBool('is_admin') ?? false;
    try {
      accounts = ((jsonDecode(p.getString('accounts') ?? '[]') as List).cast<Json>()).map(SavedAccount.fromJson).toList();
    } catch (_) {
      accounts = [];
    }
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
        _rememberAccount(Api.instance.token!, me!);
        _afterLogin();
      } on ApiException catch (e) {
        if (e.status == 401) await Api.instance.setToken(null);
        // tarmoq yo'q bo'lsa — token saqlanadi, keyinroq qayta urinib ko'riladi
        if (e.status == 0) me = null;
      } catch (e) {
        me = null;
        Api.instance.lastNetError = '$e';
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
    if (me != null) {
      Api.instance.patch('/auth/me', {'lang': l}).ignore();
      Push.register(l, others: _otherTokens).ignore(); // push matnlari ham yangi tilda
    }
    notifyListeners();
  }

  /// Haqiqiy suyuq shisha effekti — sukut bo'yicha yoqiq
  bool get liquidGlass => liquidGlassOn.value;
  Future<void> setLiquidGlass(bool v) async {
    liquidGlassOn.value = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool('liquid_glass', v);
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode = m;
    final p = await SharedPreferences.getInstance();
    await p.setInt('theme', m.index);
    notifyListeners();
  }

  /// Token saqlangan, lekin server hali javob bermadi (internet yo'q yoki server uyg'onmoqda).
  /// Bu holatda kirish ekrani emas, "ulanmoqda" oynasi ko'rsatiladi — akkaunt saqlanib qoladi.
  bool get connecting => !isAdmin && me == null && Api.instance.token != null;

  /// Saqlangan token bilan qayta ulanish. true — kirildi.
  Future<bool> reconnect() async {
    final t = Api.instance.token;
    if (t == null || me != null) return me != null;
    try {
      final r = await Api.instance.get('/auth/me');
      if (Api.instance.token != t) return false;
      me = User.fromJson(r['user'] as Json);
      _rememberAccount(t, me!);
      _afterLogin();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      if (e.status == 401 && Api.instance.token == t) {
        await Api.instance.setToken(null);
        notifyListeners();
      }
      return false;
    } catch (e) {
      // kutilmagan javob — token saqlanadi, keyingi urinishda yana tekshiriladi
      Api.instance.lastNetError = '$e';
      return false;
    }
  }

  Future<void> loggedIn(String token, User user) async {
    Realtime.instance.disconnect();
    await Api.instance.setToken(token);
    me = user;
    _rememberAccount(token, user);
    unreadChats = 0;
    unreadNotifications = 0;
    _afterLogin();
    notifyListeners();
  }

  void _rememberAccount(String token, User u) {
    accounts.removeWhere((a) => a.id == u.id);
    accounts.insert(0, SavedAccount(id: u.id, username: u.username, avatar: u.avatar, token: token));
    _saveAccounts();
  }

  Future<void> _saveAccounts() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('accounts', jsonEncode([for (final a in accounts) a.toJson()]));
    // telefon bildirishnomalari ham bilsin: qaysi akkauntga kelgani, javob kimning nomidan
    Push.syncAccounts([for (final a in accounts) a.toJson()], me?.id).ignore();
  }

  /// Telefondagi boshqa akkauntlar — hozir ochiq bo'lmasa ham ularga push keladi
  List<String> get _otherTokens => [
    for (final a in accounts)
      if (a.id != me?.id && a.token.isNotEmpty) a.token,
  ];

  /// Boshqa saqlangan akkauntga o'tish. Sessiya eskirgan bo'lsa false qaytadi (akkaunt ro'yxatdan olinadi).
  Future<bool> switchAccount(SavedAccount a) async {
    if (a.id == me?.id) return true;
    final prevToken = Api.instance.token;
    Realtime.instance.disconnect();
    _sub?.cancel();
    await Api.instance.setToken(a.token);
    _switching = true;
    try {
      final r = await Api.instance.get('/auth/me');
      _switching = false;
      await loggedIn(a.token, User.fromJson(r['user'] as Json));
      bumpFeed();
      return true;
    } catch (e) {
      _switching = false;
      if (e is ApiException && e.status == 401) {
        accounts.removeWhere((x) => x.id == a.id);
        _saveAccounts();
      }
      await Api.instance.setToken(prevToken);
      if (me != null) _afterLogin();
      notifyListeners();
      return false;
    }
  }

  Future<void> adminLoggedIn(String token) async {
    await Api.instance.setToken(token);
    isAdmin = true;
    final p = await SharedPreferences.getInstance();
    await p.setBool('is_admin', true);
    notifyListeners();
  }

  void _afterLogin() {
    // boshqa akkaunt — ko'rilgan story'lar ro'yxati boshqa
    StorySeen.clear();
    Realtime.instance.connect();
    // haqiqiy push (Firebase): ilova yopiq bo'lsa ham bildirishnoma keladi — telefondagi barcha akkauntlarga
    Push.register(lang, others: _otherTokens).ignore();
    Push.syncAccounts([for (final a in accounts) a.toJson()], me?.id).ignore();
    _sub?.cancel();
    _sub = Realtime.instance.stream.listen((e) {
      if (e.event == 'logout') {
        logout();
      } else if (e.event == 'notification') {
        unreadNotifications++;
        notifyListeners();
        _systemNotify('notif_last_id', e.data, () => _showActivity(e.data));
      } else if (e.event == 'message' || e.event == 'read') {
        // ketma-ket kelgan hodisalarda bitta so'rov yuboriladi
        _countersSoon?.cancel();
        _countersSoon = Timer(const Duration(milliseconds: 700), refreshCounters);
        final m = e.data['message'] as Json?;
        final c = e.data['conversation'] as Json?;
        if (e.event == 'message' && m != null && c != null && (m['userId'] as num?)?.toInt() != me?.id && c['muted'] != true) {
          final chatId = (c['id'] as num?)?.toInt() ?? 0;
          _systemNotify('msg_last_id', m, chatId: chatId, () => _showMessage(m, c, chatId));
        }
      }
    });
    refreshCounters();
  }

  /// Push bilan bir xil ma'lumot: telefon ikkalasini bitta deb biladi
  Map<String, String> _common() => {
    'mg': '1',
    'ts': '${DateTime.now().millisecondsSinceEpoch}',
    'uid': '${me?.id ?? ''}',
    'account': me?.username ?? '',
    'multi': accounts.length > 1 ? '1' : '0',
    'lang': lang,
  };

  Future<void> _showActivity(Json n) async {
    final id = (n['id'] as num?)?.toInt() ?? 0;
    final actor = (n['actor'] as Map?) ?? const {};
    final body = Notifier.notificationText(lang, n);
    final shown = await Push.showNative({
      ..._common(),
      'type': 'activity',
      'title': 'mrgram',
      'body': body,
      'payload': 'notifications',
      'tag': 'n$id',
      'nid': '$id',
      'sender': '${actor['username'] ?? ''}${actor['verified'] == true ? ' ✓' : ''}',
      'avatar': Api.instance.media('${actor['avatar'] ?? ''}'),
    });
    if (!shown) await Notifier.instance.show(id: id, title: 'mrgram', body: body, payload: 'notifications', lang: lang);
  }

  Future<void> _showMessage(Json m, Json c, int chatId) async {
    final from = ((c['members'] as List?) ?? const []).cast<Json>().firstWhere(
      (u) => (u['id'] as num).toInt() == (m['userId'] as num?)?.toInt(),
      orElse: () => <String, dynamic>{},
    );
    final sender = '${from['username'] ?? ''}${from['verified'] == true ? ' ✓' : ''}';
    final group = c['isGroup'] == true;
    final title = '${c['title'] ?? ''}'.isNotEmpty ? '${c['title']}' : (sender.isEmpty ? 'mrgram' : sender);
    final text = Notifier.messageText(lang, m);
    final shown = await Push.showNative({
      ..._common(),
      'type': 'msg',
      'title': title,
      'body': text,
      'payload': 'chat:$chatId',
      'tag': 'chat${chatId}_${me?.id ?? ''}',
      'conv': '$chatId',
      'group': group ? '1' : '0',
      'convTitle': '${c['title'] ?? ''}',
      'sender': sender,
      'senderId': '${m['userId'] ?? ''}',
      'avatar': Api.instance.media('${from['avatar'] ?? ''}'),
      'msgId': '${m['id'] ?? ''}',
      'reply': '1',
    });
    if (!shown) {
      await Notifier.instance.showMessage(
        id: 500000 + chatId % 100000,
        chatTitle: title,
        sender: sender,
        text: text,
        group: group,
        payload: 'chat:$chatId',
        lang: lang,
      );
    }
  }

  /// Tizim bildirishnomasi — ilova ochiq bo'lsa ham ko'rsatiladi (id takrorlanmaydi).
  /// Push ham kelsa — telefon uni ikkinchi marta ko'rsatmaydi (qaysi biri tez yetsa, o'sha chiqadi).
  /// Ochiq turgan chatning xabarlari uchun chiqmaydi.
  void _systemNotify(String key, Json data, Future<void> Function() show, {int? chatId}) {
    final id = (data['id'] as num?)?.toInt() ?? 0;
    if (id == 0) return;
    Notifier.claim(key, id).then((fresh) {
      if (!fresh) return;
      if (foreground && chatId != null && chatId == openChatId) return;
      show();
    });
  }

  Timer? _countersSoon;

  Future<void> refreshCounters() async {
    try {
      final n = await Api.instance.get('/notifications/unread');
      final d = await Api.instance.get('/dm');
      final notif = (n['count'] as num?)?.toInt() ?? 0;
      final chats = (d['unreadTotal'] as num?)?.toInt() ?? 0;
      // o'zgarmagan bo'lsa ilova qayta qurilmaydi
      if (notif == unreadNotifications && chats == unreadChats) return;
      unreadNotifications = notif;
      unreadChats = chats;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> reloadMe() async {
    try {
      final r = await Api.instance.get('/auth/me');
      setMe(User.fromJson(r['user'] as Json));
    } catch (_) {}
  }

  void setMe(User u) {
    me = u;
    for (final a in accounts) {
      if (a.id == u.id) {
        a.username = u.username;
        a.avatar = u.avatar;
      }
    }
    _saveAccounts();
    notifyListeners();
  }

  void bumpFeed() {
    feedVersion++;
    notifyListeners();
  }

  /// Joriy akkauntdan chiqish. Qurilmada boshqa akkaunt bo'lsa — unga o'tiladi.
  Future<void> logout({bool all = false}) async {
    final wasAdmin = isAdmin;
    final leaving = me?.id;
    if (!wasAdmin) await Push.unregister();
    try {
      if (Api.instance.token != null) await Api.instance.post(isAdmin ? '/admin/logout' : '/auth/logout');
    } catch (_) {}
    if (!wasAdmin) {
      if (all) {
        for (final a in accounts.where((a) => a.id != leaving)) {
          Api.instance.postWithToken('/auth/logout', a.token).ignore();
        }
        accounts.clear();
      } else {
        accounts.removeWhere((a) => a.id == leaving);
      }
      await _saveAccounts();
      me = null;
      while (accounts.isNotEmpty) {
        final next = accounts.first;
        if (await switchAccount(next)) return;
        if (accounts.contains(next)) break; // tarmoq xatosi — to'xtaymiz
      }
    }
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

/// Faqat til: tarjima qilingan matnlar boshqa o'zgarishlarda (xabar, hisoblagich) qayta qurilmaydi
class LangScope extends InheritedWidget {
  const LangScope({super.key, required this.lang, required super.child});
  final String lang;

  static String of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LangScope>()?.lang ?? AppScope.read(context).lang;

  @override
  bool updateShouldNotify(LangScope oldWidget) => oldWidget.lang != lang;
}

/// Holatni widget daraxti bo'ylab tarqatish
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
