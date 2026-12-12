import 'package:material_ui/material_ui.dart';

import '../core/app_state.dart';
import '../core/i18n.dart';
import '../ui/glass.dart';
import 'create_screen.dart';
import 'explore_screen.dart';
import 'feed_screen.dart';
import 'profile_screen.dart';
import 'reels_screen.dart';

/// Asosiy oyna: 5 ta bo'lim va pastda suzuvchi shisha menyu
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> {
  int _tab = 0;
  final _feedKey = GlobalKey<FeedScreenState>();
  final _navKeys = List.generate(5, (_) => GlobalKey<NavigatorState>());

  void _select(int i) {
    if (i == 2) {
      openCreate(context);
      return;
    }
    if (i == _tab) {
      // qayta bosilsa — boshiga qaytish
      final nav = _navKeys[i].currentState;
      if (nav != null && nav.canPop()) {
        nav.popUntil((r) => r.isFirst);
      } else if (i == 0) {
        _feedKey.currentState?.scrollToTop();
      }
      return;
    }
    setState(() => _tab = i);
  }

  Widget _tabNav(int i, Widget root) {
    return Navigator(
      key: _navKeys[i],
      onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => root),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final me = s.me!;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _navKeys[_tab].currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
        } else if (_tab != 0) {
          setState(() => _tab = 0);
        }
      },
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(index: _tab, children: [
          _tabNav(0, FeedScreen(key: _feedKey)),
          _tabNav(1, const ExploreScreen()),
          const SizedBox.shrink(),
          _tabNav(3, ReelsScreen(active: _tab == 3)),
          _tabNav(4, ProfileScreen(username: me.username, isTab: true)),
        ]),
        bottomNavigationBar: SafeArea(
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Glass(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                radius: 34,
                blur: 28,
                strength: 1.25,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                  _NavItem(icon: Icons.home_outlined, active: Icons.home_rounded, selected: _tab == 0, label: context.t('home'), onTap: () => _select(0)),
                  _NavItem(icon: Icons.search_rounded, active: Icons.manage_search_rounded, selected: _tab == 1, label: context.t('explore'), onTap: () => _select(1)),
                  _CreateButton(onTap: () => _select(2)),
                  _NavItem(icon: Icons.smart_display_outlined, active: Icons.smart_display_rounded, selected: _tab == 3, label: context.t('reels'), onTap: () => _select(3)),
                  _ProfileItem(selected: _tab == 4, onTap: () => _select(4)),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.icon, required this.active, required this.selected, required this.label, required this.onTap});
  final IconData icon;
  final IconData active;
  final bool selected;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SelectPill(
          selected: selected,
          solid: false,
          radius: 24,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Icon(selected ? active : icon, size: 26, color: selected ? context.fg : context.fgMuted),
        ),
      ),
    );
  }
}

class _CreateButton extends StatelessWidget {
  const _CreateButton({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: GlassPill(
        width: 52,
        height: 40,
        radius: 16,
        child: Icon(Icons.add_rounded, color: context.onPill, size: 28),
      ),
    );
  }
}

class _ProfileItem extends StatelessWidget {
  const _ProfileItem({required this.selected, required this.onTap});
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final me = AppScope.of(context).me;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: selected ? context.fg : Colors.transparent, width: 1.6),
          ),
          child: Avatar(user: me, size: 28, ring: 'none'),
        ),
      ),
    );
  }
}
