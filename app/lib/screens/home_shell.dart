import 'dart:math' as math;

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

/// Suzuvchi shisha menyu: chapda bo'limlar kapsulasi, o'ngda alohida qidiruv doirasi.
/// Bo'lim bosilganda tanlov belgisi (yumshoq kapsula) yangi bo'limga silliq siljiydi.
/// Bosib-surish yo'q — faqat bosish: tez va telefonni qiynamaydi.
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

class _LiquidNavBarState extends State<LiquidNavBar> {
  static const _h = 50.0; // menyu ichki balandligi
  static const _pad = 5.0; // shisha ichki chekkasi
  static const _gap = 10.0; // kapsula va doira orasi
  static const _slide = Duration(milliseconds: 300);

  /// qidiruv tanlanganda belgi oxirgi bo'lim joyida so'nib turadi
  late int _lastSlot = math.max(0, widget.pill.indexOf(widget.index));

  void _tap(int i) {
    if (i != widget.index) HapticFeedback.selectionClick();
    widget.onTap(i);
  }

  @override
  Widget build(BuildContext context) {
    final sideSel = widget.index == widget.side;
    final slot = widget.pill.indexOf(widget.index);
    if (slot >= 0) _lastSlot = slot;
    // menyu sahifadan alohida chiziladi: sahifa aylantirilganda menyu qayta chizilmaydi va aksincha
    return RepaintBoundary(
      child: SafeArea(
        top: false,
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Glass(
                      radius: 30,
                      blur: 22,
                      grouped: true,
                      strength: 1.1,
                      padding: const EdgeInsets.all(_pad),
                      child: SizedBox(
                        height: _h,
                        child: LayoutBuilder(
                          builder: (context, c) {
                            final n = widget.pill.length;
                            final tabW = c.maxWidth / n;
                            return Stack(
                              children: [
                                AnimatedPositioned(
                                  duration: _slide,
                                  curve: Curves.easeOutCubic,
                                  left: _lastSlot * tabW + 2,
                                  top: 0,
                                  width: tabW - 4,
                                  height: _h,
                                  child: AnimatedOpacity(
                                    opacity: slot >= 0 ? 1 : 0,
                                    duration: const Duration(milliseconds: 180),
                                    child: const _Lens(radius: _h / 2),
                                  ),
                                ),
                                Row(children: [for (var k = 0; k < n; k++) Expanded(child: _tab(context, widget.pill[k]))]),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: _gap),
                  // alohida qidiruv doirasi: bosilsa — qidiruv bo'limi, uzoq bosilsa — darhol yozish
                  Semantics(
                    label: widget.items[widget.side].label,
                    button: true,
                    selected: sideSel,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _tap(widget.side),
                      onLongPress: widget.onSideLongPress,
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
                              AnimatedOpacity(
                                opacity: sideSel ? 1 : 0,
                                duration: const Duration(milliseconds: 180),
                                child: const _Lens(radius: _h / 2),
                              ),
                              _icon(context, widget.items[widget.side], sideSel),
                            ],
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
      ),
    );
  }

  Widget _tab(BuildContext context, int i) {
    final e = widget.items[i];
    final sel = i == widget.index;
    return Semantics(
      label: e.label,
      button: true,
      selected: sel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => _tap(i),
        onLongPress: widget.onLongPress == null ? null : () => widget.onLongPress!(i),
        child: Center(
          child: AnimatedScale(scale: sel ? 1.06 : 1, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic, child: _icon(context, e, sel)),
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

/// Tanlangan bo'lim ostidagi yumshoq kapsula (orqa fonni o'qimaydi — har kadrda arzon)
class _Lens extends StatelessWidget {
  const _Lens({required this.radius});
  final double radius;
  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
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
