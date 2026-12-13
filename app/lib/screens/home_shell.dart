import 'dart:math' as math;

import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../core/models.dart';
import '../core/notifier.dart';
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

/// Asosiy oyna: 5 ta bo'lim va pastda suzuvchi liquid glass menyu
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> {
  static const _feed = 0, _reels = 1, _inbox = 2, _explore = 3, _profile = 4;
  int _tab = _feed;
  final _feedKey = GlobalKey<FeedScreenState>();
  final _navKeys = List.generate(5, (_) => GlobalKey<NavigatorState>());

  /// Har bo'limning hero boshqaruvchisi bir marta yaratiladi (har qayta qurishda yangisi emas)
  final _heroes = List.generate(5, (_) => MaterialApp.createMaterialHeroController());

  static bool _webLinkUsed = false;

  /// Bo'limlar birinchi ochilganda quriladi (ilova tezroq ochiladi)
  final _built = <int>{_feed};

  @override
  void initState() {
    super.initState();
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
  }

  @override
  void dispose() {
    if (Notifier.onTap == _onNotificationTap) Notifier.onTap = null;
    for (final h in _heroes) {
      h.dispose();
    }
    super.dispose();
  }

  /// Ro'yxatdan o'tgan / shu telefonda birinchi kirgan zahoti — ilova ruxsatlari so'raladi
  Future<void> _askOnce() => PermissionsIntroScreen.maybeShow(context);

  Future<void> _onNotificationTap(String payload) async {
    if (!mounted) return;
    if (payload == 'update') {
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const UpdateScreen()));
    } else if (payload == 'notifications') {
      _select(_feed);
      _navKeys[_feed].currentState?.push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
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
      }
      return;
    }
    setState(() {
      _tab = i;
      _built.add(i);
    });
    homeTab.value = i;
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
            _tabNav(_reels, () => const ReelsScreen(tabIndex: _reels)),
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
              data: onReels ? buildTheme(Brightness.dark) : Theme.of(context),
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
/// Tanlangan bo'lim ostidagi shisha "tomchi" bir bo'limdan ikkinchisiga suyuqlikdek oqib o'tadi:
/// tezlikka qarab cho'ziladi va yupqalashadi, joyiga prujinadek tebranib o'tiradi. Bosilganda tomchi
/// ko'tariladi (kattalashib, belgilar ustida tiniq linza bo'ladi, ostidagi belgi kattalashadi),
/// barmoq bilan surib boshqa bo'limga olib borsa bo'ladi.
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
  static const _flow = SpringDescription(mass: 1, stiffness: 430, damping: 27);
  // barmoq ortidan: tez, lekin ozgina kechikib (suyuqlik)
  static const _follow = SpringDescription(mass: 1, stiffness: 1100, damping: 56);

  /// tomchi markazi (kapsuladagi o'rin birligida: 0 — birinchi bo'lim)
  late final AnimationController _pos = AnimationController.unbounded(vsync: this, value: _slot(widget.index).toDouble());

  /// ko'tarilish: 0 — menyuda yotibdi, 1 — barmoq ostida ko'tarilgan linza
  late final AnimationController _lift = AnimationController(vsync: this, duration: const Duration(milliseconds: 170));

  /// tomchi ko'rinishi: qidiruv tanlanganda kapsuladagi tomchi yig'ilib yo'qoladi
  late final AnimationController _show = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: _inPill ? 1 : 0);

  double _tabW = 1;
  double? _downX;
  int _downSlot = 0;
  bool _dragging = false;
  bool _longPressed = false;
  int _hapticSlot = -1;

  int get _n => widget.pill.length;
  bool get _inPill => widget.pill.contains(widget.index);
  int _slot(int index) => math.max(0, widget.pill.indexOf(index));

  @override
  void didUpdateWidget(LiquidNavBar old) {
    super.didUpdateWidget(old);
    if (old.index == widget.index) return;
    if (_inPill) {
      if (_show.value < 0.05) _pos.value = _slot(widget.index).toDouble(); // qidiruvdan qaytishda — shu joyda paydo bo'ladi
      _show.animateTo(1, curve: Curves.easeOutBack);
      if (_downX == null) _flowTo(_slot(widget.index));
    } else {
      _show.animateTo(0, curve: Curves.easeInCubic);
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    _lift.dispose();
    _show.dispose();
    super.dispose();
  }

  void _flowTo(num target, {SpringDescription spring = _flow}) {
    _pos.animateWith(SpringSimulation(spring, _pos.value, target.toDouble(), _pos.velocity));
  }

  int _slotAt(double x) => ((x - _pad) / _tabW).floor().clamp(0, _n - 1);
  double _centerAt(double x) => ((x - _pad) / _tabW - 0.5).clamp(0.0, _n - 1.0);

  void _down(PointerDownEvent e) {
    if (_downX != null) return; // ikkinchi barmoq
    _downX = e.localPosition.dx;
    _downSlot = _slotAt(_downX!);
    _dragging = false;
    _longPressed = false;
    _hapticSlot = _downSlot;
    if (_show.value < 0.05) _pos.value = _downSlot.toDouble();
    _show.animateTo(1, curve: Curves.easeOutBack);
    _lift.forward();
    _flowTo(_downSlot);
  }

  void _move(PointerMoveEvent e) {
    final x0 = _downX;
    if (x0 == null) return;
    final x = e.localPosition.dx;
    if (!_dragging && (x - x0).abs() > 6) _dragging = true;
    if (!_dragging) return;
    _flowTo(_centerAt(x), spring: _follow);
    final t = _slotAt(x);
    if (t != _hapticSlot) {
      _hapticSlot = t;
      HapticFeedback.selectionClick();
    }
  }

  void _up(PointerUpEvent e) {
    if (_downX == null) return;
    final slot = _dragging ? _centerAt(e.localPosition.dx).round() : _downSlot;
    _release(slot);
    if (!_longPressed) {
      if (_dragging) HapticFeedback.lightImpact();
      widget.onTap(widget.pill[slot]);
    } else if (!_inPill) {
      _show.animateTo(0);
    }
  }

  void _cancel() {
    if (_downX == null) return;
    _release(_slot(widget.index));
    if (!_inPill) _show.animateTo(0);
  }

  void _release(int slot) {
    _downX = null;
    _dragging = false;
    _flowTo(slot);
    _lift.animateBack(0, duration: const Duration(milliseconds: 340), curve: Curves.easeOutBack);
  }

  /// Tezlikdan cho'zilish: 0..1 (suv tomchisi harakatda uzunlashadi va yupqalashadi)
  double get _stretch => (_pos.velocity.abs() * _tabW / 1500).clamp(0.0, 1.0);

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
                    onTap: () => widget.onTap(widget.side),
                    onLongPress: widget.onSideLongPress,
                    child: LiquidPress(
                      grow: 0.14,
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
                                scale: sideSel ? 1 : 0.3,
                                duration: const Duration(milliseconds: 380),
                                curve: sideSel ? Curves.easeOutBack : Curves.easeInCubic,
                                child: AnimatedOpacity(
                                  opacity: sideSel ? 1 : 0,
                                  duration: const Duration(milliseconds: 200),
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
    return LayoutBuilder(
      builder: (context, c) {
        _tabW = (c.maxWidth - _pad * 2) / _n;
        return Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: (_) => _cancel(),
          child: AnimatedBuilder(
            animation: Listenable.merge([_pos, _lift, _show]),
            builder: (context, _) {
              final lift = _lift.value;
              final st = _stretch;
              final pos = _pos.value;
              final show = _show.value.clamp(0.0, 1.2);
              // tomchi o'lchami: harakatda cho'ziladi, ko'tarilganda kattalashadi
              final w = (_tabW - 4) * (1 + 0.55 * st) * (1 + 0.18 * lift) * show;
              final h = (_h * (1 - 0.16 * st) + 16 * lift) * (0.4 + 0.6 * show.clamp(0.0, 1.0));
              final cx = _pad + (pos + 0.5) * _tabW;
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Glass(
                    radius: 30,
                    blur: 22,
                    grouped: true,
                    strength: 1.1,
                    padding: const EdgeInsets.all(_pad),
                    child: SizedBox(
                      height: _h,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // menyuda yotgan tomchi (belgilar ostida)
                          if (lift < 0.02 && show > 0.02)
                            Positioned(
                              left: cx - _pad - w / 2,
                              top: (_h - h) / 2,
                              width: w,
                              height: h,
                              child: _Lens(radius: h / 2),
                            ),
                          Row(children: [for (var k = 0; k < _n; k++) Expanded(child: _tab(context, k, pos, lift, show))]),
                        ],
                      ),
                    ),
                  ),
                  // ko'tarilgan tomchi — belgilar ustida tiniq linza
                  if (lift >= 0.02 && show > 0.02)
                    Positioned(
                      left: cx - w / 2,
                      top: _pad + _h / 2 - h / 2,
                      width: w,
                      height: h,
                      child: IgnorePointer(child: _Lens(radius: h / 2, lifted: true)),
                    ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _tab(BuildContext context, int slot, double pos, double lift, double show) {
    final i = widget.pill[slot];
    final e = widget.items[i];
    // tomchi ustidan o'tayotgan bo'lim "faol" ko'rinadi; ko'tarilgan linza ostidagi belgi kattalashadi
    final near = (1 - (slot - pos).abs()).clamp(0.0, 1.0) * show.clamp(0.0, 1.0);
    final sel = show < 0.5 ? false : (lift > 0.02 || _pos.isAnimating ? pos.round() == slot : i == widget.index);
    final scale = 1 + 0.06 * near + 0.24 * lift * near;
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
          child: Transform.scale(scale: scale, child: _icon(context, e, sel)),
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

/// Shisha tomchi. Menyuda yotganda — belgilar ostida yengil tusli; ko'tarilganda — belgilar
/// ustida tiniq linza (qirralarida orqadagi belgilar sinadi, yorug' aks bilan).
class _Lens extends StatelessWidget {
  const _Lens({required this.radius, this.lifted = false});
  final double radius;
  final bool lifted;
  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    if (LiquidGlassShader.available) {
      return LiquidGlassClip(radius: radius, style: lifted ? LiquidGlassStyle.droplet(dark) : LiquidGlassStyle.switcher(dark), child: const SizedBox.expand());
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
