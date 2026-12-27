import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../core/models.dart';
import '../core/notifier.dart';
import '../core/shake.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/liquid_glass.dart';
import 'accounts_sheet.dart';
import 'chat_screen.dart';
import 'notifications_screen.dart';
import 'update_screen.dart';
import 'explore_screen.dart';
import 'feed_screen.dart';
import 'inbox_screen.dart';
import 'permissions_screen.dart';
import 'post_screen.dart';
import 'profile_screen.dart';
import 'reels_screen.dart';
import 'report_sheet.dart';
import 'staff_screens.dart';
import 'verify_screen.dart';

/// Asosiy oyna: 5 ta bo'lim va pastda suzuvchi liquid glass menyu
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  /// Bir martalik: bosh ekran ochilganda shu bo'lim tanlanadi (masalan, ro'yxatdan o'tgach — profil)
  static int? startTab;
  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> {
  static const _feed = 0, _reels = 1, _inbox = 2, _explore = 3, _profile = 4;
  static const profileTab = _profile;
  int _tab = _feed;
  final _feedKey = GlobalKey<FeedScreenState>();
  final _reelsKey = GlobalKey<ReelsScreenState>();
  final _navKeys = List.generate(5, (_) => GlobalKey<NavigatorState>());

  /// Har bo'limning hero boshqaruvchisi bir marta yaratiladi (har qayta qurishda yangisi emas)
  final _heroes = List.generate(5, (_) => MaterialApp.createMaterialHeroController());

  static bool _webLinkUsed = false;

  /// Reels ustidagi menyu mavzusi — har qayta qurishda yangidan yaratilmaydi
  static ThemeData? _darkTheme;

  /// Bo'limlar birinchi ochilganda quriladi (ilova tezroq ochiladi)
  final _built = <int>{_feed};

  @override
  void initState() {
    super.initState();
    final start = HomeShell.startTab;
    HomeShell.startTab = null;
    if (start != null) {
      _tab = start;
      _built.add(start);
    }
    homeTab.value = _tab;
    Notifier.onTap = _onNotificationTap;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final p = Notifier.pendingTap;
      Notifier.pendingTap = null;
      if (p != null) _onNotificationTap(p);
      // brauzerda mrgram.onrender.com/@nom yoki /p/123 ochilgan bo'lsa
      if (kIsWeb && !_webLinkUsed) {
        _webLinkUsed = true;
        final l = linkPayload(Uri.base);
        if (l != null) _onNotificationTap(l);
      }
      _askOnce();
    });
    _prebuild();
    _shake.start();
    _life = AppLifecycleListener(onHide: _shake.stop, onShow: _shake.start);
    _verifyTimer = Timer(const Duration(milliseconds: 2500), _maybeVerifyPrompt);
  }

  // ---------------- Support: telefon qattiq silkitilsa ----------------
  late final _shake = ShakeDetector(onShake: _onShake);
  late final AppLifecycleListener _life;
  bool _shakeOpen = false;

  Future<void> _onShake() async {
    if (_shakeOpen || !mounted) return;
    // boshqa oyna (masalan, kamera yoki to'liq ekran video) ochiq bo'lsa ham kichik so'rov chiqadi
    _shakeOpen = true;
    HapticFeedback.heavyImpact();
    try {
      final yes = await showGlassSheet<bool>(context, (ctx) => const _ShakeSupportSheet());
      if (yes == true && mounted) await showSupportCompose(context);
    } finally {
      _shakeOpen = false;
    }
  }

  // ---------------- Tasdiqlash nishonini olish taklifi ----------------
  /// har ilova ochilganda (jarayon boshida) bir marta, Asosiy bo'limda
  static bool _verifyAsked = false;
  Timer? _verifyTimer;

  Future<void> _maybeVerifyPrompt() async {
    if (_verifyAsked || !mounted) return;
    final s = AppScope.read(context);
    final me = s.me;
    if (me == null || me.verified || me.staff) return;
    if (_introOpen || _tab != _feed || (_navKeys[_feed].currentState?.canPop() ?? false)) {
      // foydalanuvchi boshqa joyda — Asosiy'ga qaytganda
      _verifyTimer = Timer(const Duration(seconds: 3), _maybeVerifyPrompt);
      return;
    }
    _verifyAsked = true;
    final key = 'verify_prompt_off_${me.id}';
    final p = await SharedPreferences.getInstance();
    if (p.getBool(key) ?? false) return;
    try {
      final r = await Api.instance.get('/verify');
      final status = (r['request'] as Json?)?['status'];
      if (status == 'pending' || r['verified'] == true) return;
    } catch (_) {
      return;
    }
    if (!mounted || _tab != _feed) return;
    final res = await showGlassSheet<String>(context, (ctx) => const _VerifyPromptSheet());
    if (!mounted) return;
    if (res == 'never') {
      await p.setBool(key, true);
    } else if (res == 'get') {
      _navKeys[_tab].currentState?.push(MaterialPageRoute(builder: (_) => const VerifyScreen()));
    }
  }

  /// Pastki menyu sekin tuyulmasligi uchun: bo'limlar bosilgan zahoti emas, ilova ochilgach
  /// birin-ketin (har biri alohida kadrda) oldindan quriladi — bosilganda tayyor turadi.
  Timer? _prebuildTimer;
  void _prebuild([int step = 0]) {
    const order = [_inbox, _profile, _explore, _reels];
    if (step >= order.length) return;
    _prebuildTimer = Timer(Duration(milliseconds: step == 0 ? 1500 : 700), () {
      if (!mounted) return;
      if (!_built.contains(order[step])) setState(() => _built.add(order[step]));
      _prebuild(step + 1);
    });
  }

  @override
  void dispose() {
    _prebuildTimer?.cancel();
    _verifyTimer?.cancel();
    _shake.stop();
    _life.dispose();
    if (Notifier.onTap == _onNotificationTap) Notifier.onTap = null;
    for (final h in _heroes) {
      h.dispose();
    }
    super.dispose();
  }

  /// Ro'yxatdan o'tgan / shu telefonda birinchi kirgan zahoti — ilova ruxsatlari so'raladi
  bool _introOpen = false;
  Future<void> _askOnce() async {
    _introOpen = true;
    await maybeShowUpdated(context);
    _introOpen = false;
    if (mounted) await PermissionsIntroScreen.maybeShow(context);
  }

  Future<void> _onNotificationTap(String payload) async {
    if (!mounted) return;
    // boshqa akkauntga kelgan bildirishnoma: "as:<akkaunt id>:<ekran>" — avval o'sha akkauntga o'tiladi
    if (payload.startsWith('as:')) {
      final rest = payload.substring(3);
      final i = rest.indexOf(':');
      if (i <= 0) return;
      final uid = int.tryParse(rest.substring(0, i));
      final inner = rest.substring(i + 1);
      final s = AppScope.read(context);
      if (uid == null || uid == s.me?.id) return _onNotificationTap(inner);
      final account = s.accounts.where((a) => a.id == uid).firstOrNull;
      if (account == null) return;
      // akkaunt almashgach yangi bosh ekran shu sahifani ochadi
      Notifier.pendingTap = inner;
      if (!await s.switchAccount(account)) Notifier.pendingTap = null;
      return;
    }
    if (payload == 'update') {
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const UpdateScreen()));
    } else if (payload == 'notifications') {
      _select(_feed);
      _navKeys[_feed].currentState?.push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
    } else if (payload == 'staff:support') {
      // foydalanuvchilar supportga yozgan — Xabarlar'dagi "Support" tabi
      _navKeys[_inbox].currentState?.popUntil((r) => r.isFirst);
      _select(_inbox);
      inboxSupportRequest.value++;
    } else if (payload == 'support' || payload == 'verify' || payload == 'staff:verify' || payload == 'staff:reports') {
      final page = switch (payload) {
        'support' => const SupportScreen(),
        'verify' => const VerifyScreen(),
        'staff:verify' => const StaffVerifyScreen(),
        _ => const StaffReportsScreen(),
      };
      if (payload == 'support') _select(_inbox);
      _navKeys[_tab].currentState?.push(MaterialPageRoute(builder: (_) => page));
    } else if (payload.startsWith('link:')) {
      final l = linkPayload(Uri.tryParse(payload.substring(5)) ?? Uri());
      if (l != null) _onNotificationTap(l);
    } else if (payload.startsWith('user:')) {
      final name = payload.substring(5);
      if (name.isEmpty) return;
      _navKeys[_tab].currentState?.push(MaterialPageRoute(builder: (_) => ProfileScreen(username: name)));
    } else if (payload.startsWith('post:')) {
      final id = int.tryParse(payload.substring(5));
      if (id == null) return;
      _navKeys[_tab].currentState?.push(MaterialPageRoute(builder: (_) => PostByIdScreen(id: id)));
    } else if (payload.startsWith('chat:')) {
      _select(_inbox);
      try {
        final r = await Api.instance.get('/dm/${payload.substring(5)}');
        final c = Conversation.fromJson(r['conversation'] as Json);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => ChatScreen(conversation: c)));
        });
      } catch (_) {}
    }
  }

  void _select(int i) {
    if (i == _tab) {
      // qayta bosilsa — boshiga qaytish
      final nav = _navKeys[i].currentState;
      if (nav != null && nav.canPop()) {
        nav.popUntil((r) => r.isFirst);
      } else if (i == _feed) {
        _feedKey.currentState?.scrollToTop();
      } else if (i == _reels) {
        // Reels'da turib yana bosilsa — ko'rganlariga o'xshash yangi videolar
        _reelsKey.currentState?.refresh();
      }
      return;
    }
    setState(() {
      _tab = i;
      _built.add(i);
    });
    homeTab.value = i;
  }

  /// Reels tugmasi bosib turilsa — qiziqishlardan qat'i nazar, hali ko'rilmagan videolar
  void _freshReels() {
    HapticFeedback.mediumImpact();
    _navKeys[_reels].currentState?.popUntil((r) => r.isFirst);
    if (_tab != _reels) _select(_reels);
    final st = _reelsKey.currentState;
    if (st != null) {
      st.refresh(fresh: true);
    } else {
      // bo'lim endi qurilyapti — keyingi kadrda
      WidgetsBinding.instance.addPostFrameCallback((_) => _reelsKey.currentState?.refresh(fresh: true));
    }
  }

  /// Qidiruv tugmasi uzoq bosilsa — qidiruv bo'limi ochiladi va darhol yozishga tayyor
  void _searchNow() {
    HapticFeedback.mediumImpact();
    _navKeys[_explore].currentState?.popUntil((r) => r.isFirst);
    if (_tab != _explore) _select(_explore);
    exploreSearchRequest.value++;
  }

  Widget _tabNav(int i, Widget Function() root) {
    if (!_built.contains(i)) return const SizedBox.shrink();
    // Ko'rinmayotgan bo'limda animatsiya va videolar to'xtaydi (TickerMode) — telefon qotmasligi uchun
    return TickerMode(
      enabled: i == _tab,
      child: HeroControllerScope(
        controller: _heroes[i],
        child: Navigator(
          key: _navKeys[i],
          onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => root()),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    final me = s.me!;
    final onReels = _tab == _reels;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _navKeys[_tab].currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
        } else if (_tab != _feed) {
          _select(_feed);
        }
      },
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(
          index: _tab,
          children: [
            _tabNav(_feed, () => FeedScreen(key: _feedKey)),
            _tabNav(_reels, () => ReelsScreen(key: _reelsKey, tabIndex: _reels)),
            _tabNav(_inbox, () => const InboxScreen()),
            _tabNav(_explore, () => const ExploreScreen()),
            _tabNav(_profile, () => ProfileScreen(username: me.username, isTab: true)),
          ],
        ),
        // menyu (nishonlar, avatar) holat o'zgarganda faqat o'zi qayta quriladi
        bottomNavigationBar: ListenableBuilder(
          listenable: s,
          builder: (context, _) {
            final me = s.me!;
            return Theme(
              // Reels'da menyu video ustida suzadi: qorong'i liquid glass, oq 3D belgilar
              data: onReels ? (_darkTheme ??= buildTheme(Brightness.dark)) : Theme.of(context),
              child: Builder(
                builder: (context) => LiquidNavBar(
                  index: _tab,
                  onTap: _select,
                  // menyuda: bosh sahifa, reels, xabarlar, profil; qidiruv — alohida doira tugma
                  pill: const [_feed, _reels, _inbox, _profile],
                  side: _explore,
                  onSideLongPress: _searchNow,
                  items: [
                    NavEntry(Icons.home_outlined, Icons.home_rounded, context.t('home')),
                    NavEntry(Icons.slow_motion_video_rounded, Icons.smart_display_rounded, context.t('reels')),
                    NavEntry(Icons.near_me_outlined, Icons.near_me_rounded, context.t('messages'), badge: s.unreadChats),
                    NavEntry(Icons.search_rounded, Icons.manage_search_rounded, context.t('explore')),
                    NavEntry(null, null, context.t('profile'), dot: s.updateAvailable),
                  ],
                  profile: (selected) => Container(
                    padding: const EdgeInsets.all(1.6),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: selected ? context.fg : Colors.transparent, width: 1.6),
                    ),
                    child: Avatar(user: me, size: 26, ring: 'none'),
                  ),
                  onLongPress: (i) {
                    if (i == _profile) showAccountSwitcher(context);
                    if (i == _reels) _freshReels();
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class NavEntry {
  const NavEntry(this.icon, this.active, this.label, {this.badge = 0, this.dot = false});
  final IconData? icon;
  final IconData? active;
  final String label;
  final int badge;
  final bool dot;
}

/// Suzuvchi liquid glass menyu: chapda bo'limlar kapsulasi, o'ngda alohida qidiruv doirasi.
/// Bosilsa — tomchi yangi bo'limga oqib o'tadi. Bosib turib surilsa — tomchi ko'tarilib barmoq
/// ortidan yuradi (ostidagi belgilar shishada sinadi) va barmoq ostidagi bo'lim darhol ochiladi.
///
/// Tezlik uchun: shisha kapsula animatsiya paytida qayta qurilmaydi — faqat tomchi va belgilar
/// masshtabi yangilanadi; yotgan tomchi orqa fonni o'qimaydi, faqat ko'tarilgan tomchi haqiqiy linza.
class LiquidNavBar extends StatefulWidget {
  const LiquidNavBar({
    super.key,
    required this.index,
    required this.items,
    required this.onTap,
    required this.profile,
    required this.pill,
    required this.side,
    this.onLongPress,
    this.onSideLongPress,
  });

  /// tanlangan bo'lim (items indeksi)
  final int index;

  /// barcha bo'limlar, indeks tartibida
  final List<NavEntry> items;

  /// kapsuladagi bo'limlar (chapdan o'ngga)
  final List<int> pill;

  /// alohida doira tugmadagi bo'lim (qidiruv)
  final int side;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onLongPress;
  final VoidCallback? onSideLongPress;
  final Widget Function(bool selected) profile;

  @override
  State<LiquidNavBar> createState() => _LiquidNavBarState();
}

class _LiquidNavBarState extends State<LiquidNavBar> with TickerProviderStateMixin {
  static const _h = 50.0; // menyu ichki balandligi
  static const _pad = 5.0; // shisha ichki chekkasi
  static const _gap = 10.0; // kapsula va doira orasi
  // bo'limdan bo'limga oqish: biroz tebranib to'xtaydi (suv tomchisi)
  static const _flow = SpringDescription(mass: 1, stiffness: 420, damping: 28);
  // barmoq ortidan: tez, ozgina kechikib (suyuqlik)
  static const _follow = SpringDescription(mass: 1, stiffness: 900, damping: 52);

  /// tomchi markazi (kapsuladagi o'rin birligida: 0 — birinchi bo'lim)
  late final AnimationController _pos = AnimationController.unbounded(vsync: this, value: _slot(widget.index).toDouble());

  /// ko'tarilish: 0 — menyuda yotibdi, 1 — barmoq ostida ko'tarilgan linza
  late final AnimationController _lift = AnimationController(vsync: this, duration: const Duration(milliseconds: 160));

  /// tomchi ko'rinishi: qidiruv tanlanganda kapsuladagi tomchi yig'ilib yo'qoladi
  late final AnimationController _show = AnimationController(vsync: this, duration: const Duration(milliseconds: 240), value: _inPill ? 1 : 0);

  late final Listenable _anim = Listenable.merge([_pos, _lift, _show]);

  double _tabW = 1;
  double? _downX;
  int _downSlot = 0;
  bool _dragging = false;
  bool _longPressed = false;
  int _hapticSlot = -1;

  /// Surish paytida ochilgan bo'lim (ota vidjet hali qayta qurilmagan bo'lishi mumkin)
  int _liveIndex = 0;

  /// Surilayotganda bo'lim barmoq bir zum to'xtagandagina ochiladi: har belgi ustidan o'tishda butun
  /// bo'limni qayta chizish tomchini qotirib qo'yardi
  Timer? _liveTimer;

  /// Kapsulaning to'liq eni (shisha chekkasi bilan)
  double get _pillW => _tabW * _n + _pad * 2;

  /// Barmoq kapsuladan o'ngga — qidiruv doirasi ustiga chiqdimi
  bool _overSide(double x) => x > _pillW + _gap * 0.4;

  int get _n => widget.pill.length;
  bool get _inPill => widget.pill.contains(widget.index);
  int _slot(int index) => math.max(0, widget.pill.indexOf(index));

  @override
  void didUpdateWidget(LiquidNavBar old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    if (_inPill) {
      if (_show.value < 0.05) _pos.value = _slot(widget.index).toDouble(); // qidiruvdan qaytishda — shu joyda paydo bo'ladi
      _show.animateTo(1, curve: Curves.easeOutCubic);
      if (_downX == null) _flowTo(_slot(widget.index));
    } else {
      _show.animateTo(0, curve: Curves.easeInCubic);
    }
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    _pos.dispose();
    _lift.dispose();
    _show.dispose();
    super.dispose();
  }

  void _flowTo(num target, {SpringDescription spring = _flow}) {
    _pos.animateWith(SpringSimulation(spring, _pos.value, target.toDouble(), _pos.velocity));
  }

  // barmoq koordinatasi kapsula bo'yicha; shisha ichki chekkasi (_pad) chiqarib tashlanadi
  int _slotAt(double x) => ((x - _pad) / _tabW).floor().clamp(0, _n - 1);
  double _centerAt(double x) => ((x - _pad) / _tabW - 0.5).clamp(0.0, _n - 1.0);

  void _down(PointerDownEvent e) {
    if (_downX != null) return; // ikkinchi barmoq
    _downX = e.localPosition.dx;
    _downSlot = _slotAt(_downX!);
    _dragging = false;
    _longPressed = false;
    _hapticSlot = _downSlot;
    _liveIndex = widget.index;
    if (_show.value < 0.05) _pos.value = _downSlot.toDouble();
    _show.animateTo(1, curve: Curves.easeOutCubic);
    _lift.forward();
    _flowTo(_downSlot);
  }

  /// Surilayotganda barmoq ostidagi bo'lim darhol ochiladi (qo'yib yuborishni kutmaydi)
  void _switchLive(int index) {
    _liveTimer?.cancel();
    _liveTimer = null;
    if (index == _liveIndex) return;
    _liveIndex = index;
    widget.onTap(index);
  }

  /// Barmoq shu bo'lim ustida 180 ms tursa — ochiladi; tebranish esa darhol (sezgi uchun)
  void _switchSoon(int index) {
    _liveTimer?.cancel();
    HapticFeedback.selectionClick();
    _liveTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted && _downX != null) _switchLive(index);
    });
  }

  void _move(PointerMoveEvent e) {
    final x0 = _downX;
    if (x0 == null || _longPressed) return;
    final x = e.localPosition.dx;
    if (!_dragging && (x - x0).abs() > 6) _dragging = true;
    if (!_dragging) return;
    // kapsuladan chiqib qidiruv doirasiga o'tsa — qidiruv bo'limi
    if (_overSide(x)) {
      if (_hapticSlot != -1) _switchSoon(widget.side);
      _hapticSlot = -1;
      _show.animateTo(0, curve: Curves.easeInCubic);
      return;
    }
    if (_show.value < 0.99 && _show.status != AnimationStatus.forward) _show.animateTo(1, curve: Curves.easeOutCubic);
    _flowTo(_centerAt(x), spring: _follow);
    final t = _slotAt(x);
    if (t != _hapticSlot) {
      _hapticSlot = t;
      _switchSoon(widget.pill[t]);
    }
  }

  void _up(PointerUpEvent e) {
    if (_downX == null) return;
    final x = e.localPosition.dx;
    if (_dragging) {
      // bo'lim surish paytida allaqachon ochilgan — qayta bosish (boshiga qaytish) bo'lmaydi
      if (_overSide(x)) {
        _release(_slot(widget.index));
        _switchLive(widget.side);
        _show.animateTo(0);
        return;
      }
      final slot = _centerAt(x).round();
      _release(slot);
      _switchLive(widget.pill[slot]);
      return;
    }
    _release(_downSlot);
    if (!_longPressed) {
      HapticFeedback.selectionClick();
      widget.onTap(widget.pill[_downSlot]);
    } else if (!_inPill) {
      _show.animateTo(0);
    }
  }

  void _cancel() {
    _liveTimer?.cancel();
    if (_downX == null) return;
    _release(_slot(widget.index));
    if (!_inPill) _show.animateTo(0);
  }

  void _release(int slot) {
    _downX = null;
    _dragging = false;
    _flowTo(slot);
    _lift.animateBack(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOutBack);
  }

  /// Tezlikdan cho'zilish: 0..1 (suv tomchisi harakatda uzunlashadi va yupqalashadi)
  double get _stretch => (_pos.velocity.abs() * _tabW / 1600).clamp(0.0, 1.0);

  /// Tomchi to'rtburchagi (kapsula ichidagi koordinatada)
  Rect _drop() {
    final lift = _lift.value;
    final st = _stretch;
    final show = _show.value.clamp(0.0, 1.0);
    final w = (_tabW - 4) * (1 + 0.45 * st) * (1 + 0.16 * lift) * show;
    final h = (_h * (1 - 0.14 * st) + 14 * lift) * (0.4 + 0.6 * show);
    final cx = (_pos.value + 0.5) * _tabW;
    return Rect.fromCenter(center: Offset(cx, _h / 2), width: math.max(w, 0), height: math.max(h, 0));
  }

  @override
  Widget build(BuildContext context) {
    final sideSel = widget.index == widget.side;
    return SafeArea(
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(child: _pillBar(context)),
                const SizedBox(width: _gap),
                // alohida qidiruv doirasi: bosilsa — qidiruv bo'limi, uzoq bosilsa — darhol yozish
                Semantics(
                  label: widget.items[widget.side].label,
                  button: true,
                  selected: sideSel,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      if (!sideSel) HapticFeedback.selectionClick();
                      widget.onTap(widget.side);
                    },
                    onLongPress: widget.onSideLongPress,
                    child: LiquidPress(
                      grow: 0.12,
                      child: Glass(
                        radius: (_h + _pad * 2) / 2,
                        blur: 22,
                        grouped: true,
                        strength: 1.1,
                        padding: const EdgeInsets.all(_pad),
                        child: SizedBox(
                          width: _h,
                          height: _h,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              AnimatedScale(
                                scale: sideSel ? 1 : 0.4,
                                duration: const Duration(milliseconds: 320),
                                curve: sideSel ? Curves.easeOutBack : Curves.easeInCubic,
                                child: AnimatedOpacity(
                                  opacity: sideSel ? 1 : 0,
                                  duration: const Duration(milliseconds: 180),
                                  child: const _Lens(radius: _h / 2),
                                ),
                              ),
                              _icon(context, widget.items[widget.side], sideSel),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pillBar(BuildContext context) {
    // ichki qism (tomchi + belgilar) alohida chiziladi: tomchi yurganda shisha kapsula qayta chizilmaydi
    final inner = RepaintBoundary(
      child: SizedBox(
        height: _h,
        child: LayoutBuilder(
          builder: (context, c) {
            _tabW = c.maxWidth / _n;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                // menyuda yotgan tomchi (belgilar ostida) — oddiy, orqa fonni o'qimaydi
                AnimatedBuilder(
                  animation: _anim,
                  child: _Lens(radius: _h / 2),
                  builder: (context, lens) {
                    if (_lift.value >= 0.02 || _show.value <= 0.02) return const SizedBox.shrink();
                    final r = _drop();
                    return Positioned.fromRect(rect: r, child: lens!);
                  },
                ),
                Row(children: [for (var k = 0; k < _n; k++) Expanded(child: _tab(context, k))]),
              ],
            );
          },
        ),
      ),
    );
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: (_) => _cancel(),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Glass(radius: 30, blur: 22, grouped: true, strength: 1.1, padding: const EdgeInsets.all(_pad), child: inner),
          // ko'tarilgan tomchi — belgilar ustida haqiqiy linza (faqat barmoq bosib turganda)
          AnimatedBuilder(
            animation: _anim,
            builder: (context, _) {
              if (_lift.value < 0.02 || _show.value <= 0.02) return const SizedBox.shrink();
              final r = _drop().shift(const Offset(_pad, _pad));
              return Positioned.fromRect(
                rect: r,
                child: IgnorePointer(child: _Lens(radius: r.height / 2, lifted: true)),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, int slot) {
    final i = widget.pill[slot];
    final e = widget.items[i];
    final on = _icon(context, e, true);
    final off = _icon(context, e, false);
    return Semantics(
      label: e.label,
      button: true,
      selected: i == widget.index,
      onTap: () => widget.onTap(i),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onLongPress: widget.onLongPress == null
            ? null
            : () {
                _longPressed = true;
                widget.onLongPress!(i);
              },
        child: Center(
          // faqat masshtab va faol/nofaol belgi tanlanadi — belgilarning o'zi qayta qurilmaydi
          child: AnimatedBuilder(
            animation: _anim,
            builder: (context, _) {
              final pos = _pos.value, lift = _lift.value, show = _show.value.clamp(0.0, 1.0);
              final near = (1 - (slot - pos).abs()).clamp(0.0, 1.0) * show;
              final moving = lift > 0.02 || _pos.isAnimating;
              final sel = show >= 0.5 && (moving ? pos.round() == slot : i == widget.index);
              return Transform.scale(scale: 1 + 0.05 * near + 0.22 * lift * near, child: sel ? on : off);
            },
          ),
        ),
      ),
    );
  }

  Widget _icon(BuildContext context, NavEntry e, bool sel) {
    final Widget icon = e.icon == null ? widget.profile(sel) : Glyph3D(sel ? e.active! : e.icon!, size: 26);
    if (e.badge == 0 && !e.dot) return icon;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        icon,
        Positioned(
          right: -6,
          top: -4,
          child: e.badge > 0
              ? Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  constraints: const BoxConstraints(minWidth: 17),
                  decoration: BoxDecoration(
                    color: Brand.like,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: context.bg, width: 1.5),
                  ),
                  child: Text(
                    e.badge > 99 ? '99+' : '${e.badge}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                  ),
                )
              : Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: Brand.like,
                    shape: BoxShape.circle,
                    border: Border.all(color: context.bg, width: 1.5),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Shisha tomchi. Menyuda yotganda — belgilar ostida yengil tusli (orqa fonni o'qimaydi, arzon);
/// ko'tarilganda — belgilar ustida haqiqiy tiniq linza (qirralarida ostidagi belgilar sinadi).
class _Lens extends StatelessWidget {
  const _Lens({required this.radius, this.lifted = false});
  final double radius;
  final bool lifted;
  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    if (lifted && LiquidGlassShader.available && liquidGlassOn.value) {
      return LiquidGlassClip(radius: radius, style: LiquidGlassStyle.droplet(dark), child: const SizedBox.expand());
    }
    if (lifted) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withValues(alpha: dark ? 0.16 : 0.34),
              Colors.white.withValues(alpha: dark ? 0.04 : 0.12),
            ],
          ),
          border: Border.all(color: Colors.white.withValues(alpha: dark ? 0.42 : 0.95), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.35 : 0.12),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [Colors.white.withValues(alpha: 0.20), Colors.white.withValues(alpha: 0.09)]
              : [Colors.black.withValues(alpha: 0.05), Colors.black.withValues(alpha: 0.09)],
        ),
        border: Border.all(color: dark ? Colors.white.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.9), width: 1),
        boxShadow: dark ? null : [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 6, offset: const Offset(0, 2))],
      ),
    );
  }
}

/// Telefon silkitilganda: "Supportga yozasizmi?"
class _ShakeSupportSheet extends StatelessWidget {
  const _ShakeSupportSheet();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.support_agent_rounded, size: 40, color: Brand.verified),
        const SizedBox(height: 10),
        Text(
          context.t('shake_support_q'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: context.fg),
        ),
        const SizedBox(height: 6),
        Text(
          context.t('shake_support_sub'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: context.fgMuted),
        ),
        const SizedBox(height: 16),
        GlassButton(label: context.t('write_support'), icon: Icons.edit_rounded, onTap: () => Navigator.pop(context, true)),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.t('no_thanks'), style: TextStyle(color: context.fgMuted)),
        ),
      ],
    ),
  );
}

/// Ilova ochilganda: "Tasdiqlash nishonini oling" — Olish | Boshqa ko'rsatmaslik
class _VerifyPromptSheet extends StatelessWidget {
  const _VerifyPromptSheet();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.verified_rounded, size: 44, color: Brand.verified),
        const SizedBox(height: 10),
        Text(
          context.t('verify_prompt_title'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: context.fg),
        ),
        const SizedBox(height: 6),
        Text(
          context.t('verify_prompt_body'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13.5, height: 1.35, color: context.fgMuted),
        ),
        const SizedBox(height: 16),
        GlassButton(label: context.t('verify_get'), icon: Icons.verified_rounded, onTap: () => Navigator.pop(context, 'get')),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.pop(context, 'never'),
          child: Text(context.t('dont_show_again'), style: TextStyle(color: context.fgMuted)),
        ),
      ],
    ),
  );
}
