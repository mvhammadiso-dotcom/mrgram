import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/notifier.dart';
import '../core/permissions.dart';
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

  /// Birinchi kirishda bildirishnomalarga ruxsat so'raladi (Android 13+)
  Future<void> _askOnce() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool('asked_notifications') ?? false) return;
    await p.setBool('asked_notifications', true);
    await Permissions.request(AppPermission.notifications);
  }

  Future<void> _onNotificationTap(String payload) async {
    if (!mounted) return;
    if (payload == 'update') {
      Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => const UpdateScreen()));
    } else if (payload == 'notifications') {
      _select(_feed);
      _navKeys[_feed].currentState?.push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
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
    final darkBar = _tab == _reels;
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
              // Reels ustida menyu doim qorong'i shisha
              data: darkBar ? buildTheme(Brightness.dark) : Theme.of(context),
              child: Builder(
                builder: (context) => LiquidNavBar(
                  index: _tab,
                  // Reels'da menyu qora fon ustida — xiralashtirish kerak emas (video ustida har kadrda qayta hisoblanmaydi)
                  solid: darkBar,
                  onTap: _select,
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

/// Suzuvchi liquid glass menyu: tanlangan bo'lim ostida "linza" sirpanib o'tadi
class LiquidNavBar extends StatelessWidget {
  const LiquidNavBar({super.key, required this.index, required this.items, required this.onTap, required this.profile, this.onLongPress, this.solid = false});

  /// true — xiralashtirishsiz to'q panel (Reels qora foni ustida)
  final bool solid;
  final int index;
  final List<NavEntry> items;
  final ValueChanged<int> onTap;
  final ValueChanged<int>? onLongPress;
  final Widget Function(bool selected) profile;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Glass(
            margin: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            radius: 30,
            blur: solid ? 0 : 22,
            grouped: true,
            strength: solid ? 1.6 : 1.1,
            padding: const EdgeInsets.all(5),
            child: SizedBox(
              height: 50,
              child: LayoutBuilder(
                builder: (context, c) {
                  final w = c.maxWidth / items.length;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 360),
                        curve: Curves.easeOutBack,
                        left: w * index + 2,
                        top: 0,
                        bottom: 0,
                        width: w - 4,
                        child: const _Lens(),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < items.length; i++)
                            Expanded(
                              child: Semantics(
                                label: items[i].label,
                                button: true,
                                selected: i == index,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => onTap(i),
                                  onLongPress: onLongPress == null ? null : () => onLongPress!(i),
                                  child: Center(child: _icon(context, i)),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _icon(BuildContext context, int i) {
    final e = items[i];
    final sel = i == index;
    final Widget icon = e.icon == null
        ? profile(sel)
        : AnimatedScale(scale: sel ? 1.08 : 1, duration: const Duration(milliseconds: 200), child: Glyph3D(sel ? e.active! : e.icon!, size: 26));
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

/// Tanlangan bo'lim ostidagi shisha linza (ichki yaltirash bilan)
class _Lens extends StatelessWidget {
  const _Lens();
  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    if (LiquidGlassShader.available) {
      return LiquidGlassClip(radius: 26, style: LiquidGlassStyle.switcher(dark), child: const SizedBox.expand());
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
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
