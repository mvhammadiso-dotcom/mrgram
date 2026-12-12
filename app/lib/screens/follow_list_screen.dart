import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Obunachilar / obunalar ro'yxati, qidiruv bilan
class FollowListScreen extends StatefulWidget {
  const FollowListScreen({super.key, required this.username, this.initialTab = 0});
  final String username;
  final int initialTab;
  @override
  State<FollowListScreen> createState() => _FollowListScreenState();
}

class _FollowListScreenState extends State<FollowListScreen> {
  late int _tab = widget.initialTab;
  final _q = TextEditingController();
  List<User>? _users;
  int _req = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final req = ++_req;
    final kind = _tab == 0 ? 'followers' : 'following';
    try {
      final r = await Api.instance.get('/users/${widget.username}/$kind', {'q': _q.text.trim()});
      if (mounted && req == _req) setState(() => _users = (r['users'] as List).cast<Json>().map(User.fromJson).toList());
    } catch (e) {
      if (mounted) setState(() => _users = []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me!;
    final mine = me.username == widget.username;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: widget.username),
      body: ListView(
        padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
        children: [
          Glass(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            radius: 22,
            padding: const EdgeInsets.all(4),
            child: Row(children: [
              for (var i = 0; i < 2; i++)
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _tab = i;
                        _users = null;
                      });
                      _load();
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      height: 38,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        color: _tab == i ? (context.isDark ? Colors.white.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.8)) : null,
                      ),
                      child: Text(context.t(i == 0 ? 'followers' : 'following'),
                          style: TextStyle(fontWeight: FontWeight.w700, color: _tab == i ? context.fg : context.fgMuted)),
                    ),
                  ),
                ),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: GlassField(
              controller: _q,
              hint: context.t('search'),
              prefix: Icon(Icons.search_rounded, color: context.fgMuted),
              onChanged: (_) => _load(),
            ),
          ),
          if (_users == null)
            const Loader()
          else if (_users!.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(child: Text(context.t('no_results'), style: TextStyle(color: context.fgMuted))),
            )
          else
            for (final u in _users!)
              UserTile(
                user: u,
                trailing: mine && _tab == 0 && u.followStatus != 'self'
                    ? SizedBox(
                        width: 120,
                        child: GlassButton(
                          label: context.t('remove'),
                          primary: false,
                          height: 34,
                          onTap: () async {
                            await Api.instance.delete('/users/${u.username}/follower');
                            setState(() => _users!.remove(u));
                          },
                        ),
                      )
                    : null,
              ),
        ],
      ),
    );
  }
}

/// Oddiy foydalanuvchilar ro'yxati (bloklanganlar, yaqin do'stlar, so'rovlar)
class SimpleUserListScreen extends StatefulWidget {
  const SimpleUserListScreen({super.key, required this.title, required this.path, this.trailing});
  final String title;
  final String path;
  final Widget Function(BuildContext, User, VoidCallback reload)? trailing;
  @override
  State<SimpleUserListScreen> createState() => _SimpleUserListScreenState();
}

class _SimpleUserListScreenState extends State<SimpleUserListScreen> {
  List<User>? _users;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get(widget.path);
      if (mounted) setState(() => _users = (r['users'] as List).cast<Json>().map(User.fromJson).toList());
    } catch (_) {
      if (mounted) setState(() => _users = []);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: widget.title),
      body: _users == null
          ? const Loader()
          : _users!.isEmpty
              ? EmptyState(icon: Icons.people_outline_rounded, title: context.t('no_results'))
              : ListView(
                  padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
                  children: [
                    for (final u in _users!)
                      UserTile(user: u, showFollow: false, trailing: widget.trailing?.call(context, u, _load)),
                  ],
                ),
    );
  }
}
