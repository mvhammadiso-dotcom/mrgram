import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/gif_picker.dart';
import 'staff_screens.dart';

/// Admin rejimi: statistika, foydalanuvchilar, shikoyatlar, jurnal.
/// Oddiy kirish oynasida env'dagi ADMIN_LOGIN/ADMIN_PASSWORD kiritilsa ochiladi.
class AdminShell extends StatefulWidget {
  const AdminShell({super.key});
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _tab = 0;
  final _navKeys = List.generate(6, (_) => GlobalKey<NavigatorState>());

  Widget _nav(int i, Widget root) => Navigator(key: _navKeys[i], onGenerateRoute: (_) => MaterialPageRoute(builder: (_) => root));

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.space_dashboard_rounded, context.t('dashboard')),
      (Icons.people_alt_rounded, context.t('users')),
      (Icons.flag_rounded, context.t('reports')),
      (Icons.verified_rounded, context.t('staff_verify_short')),
      (Icons.support_agent_rounded, 'Support'),
      (Icons.receipt_long_rounded, context.t('audit')),
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final nav = _navKeys[_tab].currentState;
        if (nav != null && nav.canPop()) nav.pop();
      },
      child: Scaffold(
        extendBody: true,
        body: IndexedStack(index: _tab, children: [
          _nav(
            0,
            _Dashboard(
              onOpenUsers: () => setState(() => _tab = 1),
              onOpenReports: () => setState(() => _tab = 2),
              onOpenSupport: () => setState(() => _tab = 4),
            ),
          ),
          _nav(1, const _UsersScreen()),
          _nav(2, const _ReportsScreen()),
          _nav(3, const StaffVerifyScreen()),
          _nav(4, StaffSupportScreen(appBar: _adminBar(context, 'Support'))),
          _nav(5, const _AuditScreen()),
        ]),
        bottomNavigationBar: SafeArea(
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Glass(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                radius: 34,
                blur: 28,
                strength: 1.25,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
                  for (var i = 0; i < items.length; i++)
                    GestureDetector(
                      onTap: () {
                        if (i == _tab) _navKeys[i].currentState?.popUntil((r) => r.isFirst);
                        setState(() => _tab = i);
                      },
                      behavior: HitTestBehavior.opaque,
                      child: SelectPill(
                        selected: _tab == i,
                        radius: 22,
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                        child: AnimatedSize(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          child: Row(children: [
                            Icon(items[i].$1, color: context.pillFg(_tab == i), size: 22),
                            if (_tab == i) ...[
                              const SizedBox(width: 6),
                              Text(items[i].$2, style: TextStyle(color: context.onPill, fontWeight: FontWeight.w600)),
                            ],
                          ]),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

PreferredSizeWidget _adminBar(BuildContext context, String title, {List<Widget> actions = const []}) => GlassTopBar(
      titlePadding: const EdgeInsets.fromLTRB(7, 0, 16, 0),
      titleWidget: Row(mainAxisSize: MainAxisSize.min, children: [
        GlassChip(context.t('admin'), solid: true),
        const SizedBox(width: 8),
        Flexible(
          child: Text(title, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: context.fg)),
        ),
      ]),
      actions: actions,
    );

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
}

// ======================= statistika =======================
class _Dashboard extends StatefulWidget {
  const _Dashboard({required this.onOpenUsers, required this.onOpenReports, required this.onOpenSupport});
  final VoidCallback onOpenUsers;
  final VoidCallback onOpenReports;
  final VoidCallback onOpenSupport;
  @override
  State<_Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<_Dashboard> {
  Json? _s;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/admin/stats');
      if (mounted) setState(() => _s = r);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final tiles = [
      ('st_users', 'users', Icons.people_alt_rounded, widget.onOpenUsers),
      ('st_users_today', 'usersToday', Icons.person_add_alt_1_rounded, widget.onOpenUsers),
      ('st_posts', 'posts', Icons.photo_library_rounded, null),
      ('st_posts_today', 'postsToday', Icons.add_photo_alternate_rounded, null),
      ('st_stories', 'activeStories', Icons.auto_awesome_rounded, null),
      ('st_messages', 'messages', Icons.chat_rounded, null),
      ('st_comments', 'comments', Icons.mode_comment_rounded, null),
      ('st_banned', 'banned', Icons.block_rounded, widget.onOpenUsers),
      ('st_reports', 'openReports', Icons.flag_rounded, widget.onOpenReports),
      ('st_support', 'openSupport', Icons.support_agent_rounded, widget.onOpenSupport),
    ];
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, context.t('dashboard'), actions: [
        GlassIconButton(icon: Icons.settings_rounded, onTap: () => _adminSettings(context)),
      ]),
      body: RefreshIndicator(
        edgeOffset: topInset(context),
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(12, topInset(context), 12, bottomInset(context)),
          children: [
            if (_error != null && s == null)
              EmptyState(icon: Icons.error_outline, title: context.err(_error!), action: GlassButton(label: context.t('retry'), expand: false, onTap: _load))
            else if (s == null)
              const Loader()
            else
              GridView.count(
                crossAxisCount: MediaQuery.of(context).size.width > 700 ? 4 : 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                childAspectRatio: 1.5,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                children: [
                  for (final t in tiles)
                    GestureDetector(
                      onTap: t.$4,
                      child: Glass(
                        radius: 24,
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                          Icon(t.$3, color: (t.$2 == 'openReports' || t.$2 == 'openSupport') && ((s[t.$2] as num?) ?? 0) > 0 ? Brand.like : context.fg),
                          Text(compactNum(((s[t.$2] as num?) ?? 0).toInt()),
                              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: context.fg)),
                          Text(context.t(t.$1), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.fgMuted)),
                        ]),
                      ),
                    ),
                ],
              ),
            const SizedBox(height: 14),
            Glass(
              radius: 20,
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Icon(Icons.privacy_tip_outlined, color: context.fg),
                const SizedBox(width: 10),
                Expanded(child: Text(context.t('admin_privacy_note'), style: TextStyle(color: context.fgMuted, fontSize: 13))),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

void _adminSettings(BuildContext context) {
  final s = AppScope.read(context);
  showActions(context, [
    for (final e in kLanguages.entries) SheetAction(e.value, Icons.translate_rounded, () => s.setLang(e.key)),
    SheetAction(context.t('theme_light'), Icons.light_mode_rounded, () => s.setTheme(ThemeMode.light)),
    SheetAction(context.t('theme_dark'), Icons.dark_mode_rounded, () => s.setTheme(ThemeMode.dark)),
    SheetAction(context.t('logout'), Icons.logout_rounded, () => s.logout(), danger: true),
  ]);
}

// ======================= foydalanuvchilar =======================
class _UsersScreen extends StatefulWidget {
  const _UsersScreen();
  @override
  State<_UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<_UsersScreen> {
  final _q = TextEditingController();
  final List<Json> _users = [];
  String _filter = '';
  int _total = 0;
  int _next = 0;
  bool _loading = true;
  bool _more = true;
  int _req = 0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) _load(more: true);
    });
  }

  Future<void> _load({bool more = false}) async {
    if (more && (!_more || _loading)) return;
    final req = ++_req;
    _loading = true;
    try {
      final r = await Api.instance.get('/admin/users', {'q': _q.text.trim(), 'filter': _filter, 'offset': more ? _next : 0});
      if (!mounted || req != _req) return;
      final list = (r['users'] as List).cast<Json>();
      setState(() {
        if (!more) _users.clear();
        _users.addAll(list);
        _total = (r['total'] as num).toInt();
        _next = (r['next'] as num).toInt();
        _more = list.length >= 50;
      });
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (req == _req) _loading = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, '${context.t('users')} · $_total'),
      body: RefreshIndicator(
        edgeOffset: topInset(context),
        onRefresh: _load,
        child: ListView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: GlassField(
                controller: _q,
                radius: 22,
                hint: '${context.t('search')}: ${context.t('username')}, ${context.t('email')}, ${context.t('phone')}',
                prefix: Icon(Icons.search_rounded, color: context.fgMuted),
                onChanged: (_) => _load(),
              ),
            ),
            SizedBox(
              height: 46,
              child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                for (final f in [('', 'filter_all'), ('banned', 'filter_banned'), ('verified', 'filter_verified')])
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: GlassButton(
                      label: context.t(f.$2),
                      primary: _filter == f.$1,
                      expand: false,
                      height: 36,
                      onTap: () {
                        setState(() => _filter = f.$1);
                        _load();
                      },
                    ),
                  ),
              ]),
            ),
            if (_users.isEmpty && !_loading)
              Padding(padding: const EdgeInsets.all(40), child: Center(child: Text(context.t('no_results'), style: TextStyle(color: context.fgMuted)))),
            for (final u in _users)
              Glass(
                margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                radius: 22,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  leading: Avatar(user: User.fromJson(u), size: 46, ring: 'none'),
                  title: Row(children: [
                    Flexible(child: Text('${u['username']}', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: context.fg))),
                    if (u['verified'] == true) const VerifiedBadge(),
                    if (u['banned'] == true)
                      Container(
                        margin: const EdgeInsets.only(left: 6),
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(color: Brand.like, borderRadius: BorderRadius.circular(6)),
                        child: Text(context.t('banned_label'), style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800)),
                      ),
                  ]),
                  subtitle: Text(
                    [if ('${u['name']}'.isNotEmpty) u['name'], if ('${u['email']}'.isNotEmpty) u['email'], '#${u['id']}'].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.fgMuted),
                  ),
                  trailing: Text('${u['postCount']} ${context.t('posts')}', style: TextStyle(color: context.fgMuted, fontSize: 12)),
                  onTap: () => push(context, _AdminUserScreen(userId: (u['id'] as num).toInt())).then((_) => _load()),
                ),
              ),
            if (_loading) const Loader(),
          ],
        ),
      ),
    );
  }
}

// ======================= bitta foydalanuvchi =======================
class _AdminUserScreen extends StatefulWidget {
  const _AdminUserScreen({required this.userId});
  final int userId;
  @override
  State<_AdminUserScreen> createState() => _AdminUserScreenState();
}

class _AdminUserScreenState extends State<_AdminUserScreen> {
  Json? _u;
  int _tab = 0;
  List<Post>? _posts;
  List<Json>? _stories;
  List<Json>? _chats;

  String get _base => '/admin/users/${widget.userId}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get(_base);
      if (!mounted) return;
      setState(() => _u = r['user'] as Json);
      _loadTab();
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _loadTab() async {
    try {
      if (_tab == 0) {
        final r = await Api.instance.get('$_base/posts');
        if (mounted) setState(() => _posts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
      } else if (_tab == 1) {
        final r = await Api.instance.get('$_base/stories');
        if (mounted) setState(() => _stories = (r['stories'] as List).cast<Json>());
      } else {
        final r = await Api.instance.get('$_base/conversations');
        if (mounted) setState(() => _chats = (r['conversations'] as List).cast<Json>());
      }
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _patch(Map<String, dynamic> body) async {
    try {
      final r = await Api.instance.patch(_base, body);
      if (mounted) setState(() => _u = r['user'] as Json);
      if (mounted) toast(context, context.t('saved_ok'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  void _menu() {
    final u = _u!;
    showActions(context, [
      SheetAction(context.t('edit'), Icons.edit_rounded, () => push(context, _AdminEditUser(user: u)).then((_) => _load())),
      SheetAction('${context.t(u['verified'] == true ? 'remove' : 'add')} — ${context.t('verified')}', Icons.verified_rounded,
          () => _patch({'verified': u['verified'] != true})),
      SheetAction(u['banned'] == true ? context.t('unblock') : context.t('ban'), Icons.block_rounded,
          () => _patch({'banned': u['banned'] != true}), danger: u['banned'] != true),
      SheetAction(context.t('logout_sessions'), Icons.devices_other_rounded, () async {
        await Api.instance.post('$_base/logout-all');
        if (mounted) {
          toast(context, context.t('sessions_closed'));
          _load();
        }
      }),
      SheetAction(context.t('delete_account'), Icons.delete_forever_rounded, () async {
        final ok = await confirmDialog(context, context.t('delete_user_q'), context.t('delete'), context.t('cancel'));
        if (!ok) return;
        await Api.instance.delete(_base);
        if (mounted) Navigator.pop(context);
      }, danger: true),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final u = _u;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, u == null ? '…' : '${u['username']}', actions: [
        if (u != null) GlassIconButton(icon: Icons.edit_rounded, onTap: () => push(context, _AdminEditUser(user: u)).then((_) => _load())),
        if (u != null) GlassIconButton(icon: Icons.more_horiz_rounded, onTap: _menu),
      ]),
      body: u == null
          ? const Loader()
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: CustomScrollView(physics: const AlwaysScrollableScrollPhysics(), slivers: [
                SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
                SliverToBoxAdapter(child: _header(u)),
                SliverToBoxAdapter(child: _tabs()),
                ..._content(),
                SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
              ]),
            ),
    );
  }

  Widget _info(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 110, child: Text(label, style: TextStyle(color: context.fgMuted, fontSize: 13))),
          Expanded(child: SelectableText(value.isEmpty ? '—' : value, style: TextStyle(color: context.fg, fontSize: 13))),
        ]),
      );

  Widget _header(Json u) {
    final user = User.fromJson(u);
    return Glass(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      radius: 28,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Avatar(user: user, size: 72, ring: 'none'),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(child: Text('${u['username']}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: context.fg))),
                if (u['verified'] == true) const VerifiedBadge(size: 18),
              ]),
              if ('${u['name']}'.isNotEmpty) Text('${u['name']}', style: TextStyle(color: context.fg)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                if (u['banned'] == true) GlassChip(context.t('banned_label'), dot: Brand.like),
                if (u['isPrivate'] == true) GlassChip(context.t('private_account'), dot: context.fgMuted),
                GlassChip('#${u['id']}'),
              ]),
            ]),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          for (final s in [
            ('postCount', 'posts'),
            ('followerCount', 'followers'),
            ('followingCount', 'following'),
            ('chatCount', 'chats'),
          ])
            Expanded(
              child: Column(children: [
                Text('${u[s.$1]}', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: context.fg)),
                Text(context.t(s.$2), style: TextStyle(fontSize: 12, color: context.fgMuted)),
              ]),
            ),
        ]),
        const Divider(height: 22),
        _info(context.t('email'), '${u['email']}'),
        _info(context.t('phone'), '${u['phone'] ?? ''}'.isEmpty ? '' : '+${u['phone']}'),
        _info(context.t('bio'), '${u['bio']}'),
        _info(context.t('website'), '${u['website']}'),
        _info(context.t('language'), kLanguages['${u['lang']}'] ?? '${u['lang']}'),
        _info(context.t('joined'), _date((u['createdAt'] as num).toInt())),
        _info(context.t('sessions'), '${u['sessionCount']}'),
      ]),
    );
  }

  Widget _tabs() {
    final tabs = [(Icons.grid_on_rounded, 'posts'), (Icons.auto_awesome_rounded, 'stories'), (Icons.chat_rounded, 'chats')];
    return Glass(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      radius: 22,
      padding: const EdgeInsets.all(4),
      child: Row(children: [
        for (var i = 0; i < tabs.length; i++)
          Expanded(
            child: GestureDetector(
              onTap: () {
                setState(() => _tab = i);
                _loadTab();
              },
              child: SelectPill(
                selected: _tab == i,
                height: 40,
                radius: 18,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(tabs[i].$1, size: 18, color: context.pillFg(_tab == i)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(context.t(tabs[i].$2),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w600, color: context.pillFg(_tab == i))),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  List<Widget> _content() {
    if (_tab == 0) {
      final posts = _posts;
      if (posts == null) return const [SliverToBoxAdapter(child: Loader())];
      if (posts.isEmpty) return [SliverToBoxAdapter(child: EmptyState(icon: Icons.photo_library_outlined, title: context.t('no_posts')))];
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          sliver: PostGrid(
            posts: posts,
            onTap: (p) => push(context, _AdminPostScreen(post: p)).then((_) => _loadTab()),
          ),
        ),
      ];
    }
    if (_tab == 1) {
      final stories = _stories;
      if (stories == null) return const [SliverToBoxAdapter(child: Loader())];
      if (stories.isEmpty) return [SliverToBoxAdapter(child: EmptyState(icon: Icons.auto_awesome_outlined, title: context.t('no_posts')))];
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: 9 / 16, mainAxisSpacing: 4, crossAxisSpacing: 4),
            delegate: SliverChildBuilderDelegate((_, i) {
              final s = stories[i];
              return GestureDetector(
                onTap: () => _storyPreview(s),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(fit: StackFit.expand, children: [
                    s['kind'] == 'video' ? VideoThumb(url: '${s['url']}', thumb: '${s['thumb'] ?? ''}') : NetImage('${s['url']}'),
                    Positioned(
                      left: 6,
                      top: 6,
                      child: GlassChip(context.t(s['active'] == true ? 'active' : 'expired'), dot: s['active'] == true ? Brand.online : Colors.grey),
                    ),
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Text('👁 ${s['viewCount']}  ${_date((s['createdAt'] as num).toInt()).split(' ').first}',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 6)])),
                    ),
                  ]),
                ),
              );
            }, childCount: stories.length),
          ),
        ),
      ];
    }
    final chats = _chats;
    if (chats == null) return const [SliverToBoxAdapter(child: Loader())];
    if (chats.isEmpty) return [SliverToBoxAdapter(child: EmptyState(icon: Icons.chat_outlined, title: context.t('no_messages')))];
    return [
      SliverList(
        delegate: SliverChildBuilderDelegate((_, i) {
          final c = chats[i];
          final members = (c['members'] as List).cast<Json>().map(User.fromJson).toList();
          final others = members.where((m) => m.id != widget.userId).toList();
          final title = '${c['title']}'.isNotEmpty ? '${c['title']}' : others.map((m) => m.username).join(', ');
          return Glass(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            radius: 22,
            child: ListTile(
              leading: Avatar(user: others.isNotEmpty ? others.first : null, size: 44, ring: 'none'),
              title: Text(title.isEmpty ? '—' : title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: context.fg)),
              subtitle: Text('${c['messageCount']} ${context.t('messages').toLowerCase()} · ${c['lastText']}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.fgMuted)),
              trailing: c['isGroup'] == true ? const Icon(Icons.group_rounded) : null,
              onTap: () => push(context, _AdminChatScreen(conversationId: (c['id'] as num).toInt(), title: title)).then((_) => _loadTab()),
            ),
          );
        }, childCount: chats.length),
      ),
    ];
  }

  void _storyPreview(Json s) {
    showGlassSheet(context, (ctx) => Padding(
          padding: const EdgeInsets.all(14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: SizedBox(
                height: MediaQuery.of(ctx).size.height * 0.55,
                child: AspectRatio(
                  aspectRatio: 9 / 16,
                  child: s['kind'] == 'video' ? AutoVideo(url: '${s['url']}', muted: ValueNotifier(false)) : NetImage('${s['url']}', fit: BoxFit.cover),
                ),
              ),
            ),
            if ('${s['caption']}'.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${s['caption']}', style: TextStyle(color: ctx.fg))),
            const SizedBox(height: 12),
            GlassButton(
              label: ctx.t('delete'),
              primary: false,
              danger: true,
              onTap: () async {
                await Api.instance.delete('/admin/stories/${s['id']}');
                if (ctx.mounted) Navigator.pop(ctx);
                _loadTab();
              },
            ),
          ]),
        ), full: true);
  }
}

// ======================= foydalanuvchini tahrirlash =======================
class _AdminEditUser extends StatefulWidget {
  const _AdminEditUser({required this.user});
  final Json user;
  @override
  State<_AdminEditUser> createState() => _AdminEditUserState();
}

class _AdminEditUserState extends State<_AdminEditUser> {
  late final _username = TextEditingController(text: '${widget.user['username']}');
  late final _name = TextEditingController(text: '${widget.user['name']}');
  late final _email = TextEditingController(text: '${widget.user['email']}');
  late final _phone = TextEditingController(text: '${widget.user['phone'] ?? ''}'.isEmpty ? '' : '+${widget.user['phone']}');
  late final _bio = TextEditingController(text: '${widget.user['bio']}');
  late final _website = TextEditingController(text: '${widget.user['website']}');
  final _password = TextEditingController();
  late String _avatar = '${widget.user['avatar']}';
  late String _lang = '${widget.user['lang']}';
  late bool _private = widget.user['isPrivate'] == true;
  late bool _verified = widget.user['verified'] == true;
  late bool _banned = widget.user['banned'] == true;
  bool _busy = false;

  Future<void> _pickAvatar() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 800, imageQuality: 88);
    if (x == null) return;
    try {
      final r = await Api.instance.upload(await x.readAsBytes(), x.mimeType ?? mimeFromName(x.name));
      setState(() => _avatar = r['url'] as String);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await Api.instance.patch('/admin/users/${widget.user['id']}', {
        'username': _username.text.trim(),
        'name': _name.text.trim(),
        'email': _email.text.trim(),
        'phone': _phone.text.trim(),
        'bio': _bio.text,
        'website': _website.text.trim(),
        'avatar': _avatar,
        'lang': _lang,
        'isPrivate': _private,
        'verified': _verified,
        'banned': _banned,
        if (_password.text.isNotEmpty) 'password': _password.text,
      });
      if (mounted) {
        toast(context, context.t('saved_ok'));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _f(String label, TextEditingController c, {int maxLines = 1, bool obscure = false, String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 4),
            child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.fgMuted)),
          ),
          GlassField(controller: c, maxLines: maxLines, obscure: obscure, hint: hint),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, context.t('edit'), actions: [
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: GlassButton(label: context.t('save'), expand: false, height: 36, loading: _busy, onTap: _save),
        ),
      ]),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context), 14, bottomInset(context)),
        children: [
          Center(
            child: GestureDetector(
              onTap: _pickAvatar,
              child: Avatar(user: User(id: 0, username: _username.text, avatar: _avatar), size: 96, ring: 'none'),
            ),
          ),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            TextButton(onPressed: _pickAvatar, child: Text(context.t('change_photo'))),
            if (_avatar.isNotEmpty) TextButton(onPressed: () => setState(() => _avatar = ''), child: Text(context.t('remove_photo'))),
          ]),
          _f(context.t('username'), _username),
          _f(context.t('full_name'), _name),
          _f(context.t('email'), _email),
          _f(context.t('phone'), _phone),
          _f(context.t('bio'), _bio, maxLines: 4),
          _f(context.t('website'), _website),
          _f(context.t('set_password'), _password, obscure: true, hint: context.t('password_keep')),
          Glass(
            radius: 22,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              ListTile(
                leading: Icon(Icons.translate_rounded, color: context.fg),
                title: Text(context.t('language'), style: TextStyle(color: context.fg)),
                trailing: DropdownButton<String>(
                  value: kLanguages.containsKey(_lang) ? _lang : 'uz',
                  underline: const SizedBox.shrink(),
                  items: [for (final e in kLanguages.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => setState(() => _lang = v ?? _lang),
                ),
              ),
              SwitchListTile(
                secondary: Icon(Icons.lock_outline_rounded, color: context.fg),
                title: Text(context.t('private_account'), style: TextStyle(color: context.fg)),
                value: _private,
                onChanged: (v) => setState(() => _private = v),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.verified_rounded, color: Brand.verified),
                title: Text(context.t('verified'), style: TextStyle(color: context.fg)),
                value: _verified,
                onChanged: (v) => setState(() => _verified = v),
              ),
              SwitchListTile(
                secondary: const Icon(Icons.block_rounded, color: Brand.like),
                title: Text(context.t('ban'), style: const TextStyle(color: Brand.like)),
                value: _banned,
                onChanged: (v) => setState(() => _banned = v),
              ),
            ]),
          ),
        ],
      ),
    );
  }
}

// ======================= postni boshqarish =======================
class _AdminPostScreen extends StatefulWidget {
  const _AdminPostScreen({required this.post});
  final Post post;
  @override
  State<_AdminPostScreen> createState() => _AdminPostScreenState();
}

class _AdminPostScreenState extends State<_AdminPostScreen> {
  late final _caption = TextEditingController(text: widget.post.caption);
  late final _location = TextEditingController(text: widget.post.location);
  late bool _commentsOff = widget.post.commentsOff;
  late bool _likesHidden = widget.post.likesHidden;
  late bool _archived = widget.post.archived;
  List<Json>? _comments;
  bool _busy = false;
  int _page = 0;

  @override
  void initState() {
    super.initState();
    _loadComments();
  }

  Future<void> _loadComments() async {
    final r = await Api.instance.get('/admin/posts/${widget.post.id}/comments');
    if (mounted) setState(() => _comments = (r['comments'] as List).cast<Json>());
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await Api.instance.patch('/admin/posts/${widget.post.id}', {
        'caption': _caption.text,
        'location': _location.text.trim(),
        'commentsOff': _commentsOff,
        'likesHidden': _likesHidden,
        'archived': _archived,
      });
      if (mounted) toast(context, context.t('saved_ok'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context, context.t('delete_post_q'), context.t('delete'), context.t('cancel'));
    if (!ok) return;
    await Api.instance.delete('/admin/posts/${widget.post.id}');
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.post;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, '${context.t('post')} #${p.id}', actions: [
        GlassIconButton(icon: Icons.delete_outline_rounded, color: Brand.like, onTap: _delete),
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: GlassButton(label: context.t('save'), expand: false, height: 36, loading: _busy, onTap: _save),
        ),
      ]),
      body: ListView(
        padding: EdgeInsets.fromLTRB(12, topInset(context), 12, bottomInset(context)),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: p.isReel ? 9 / 16 : (p.media.isEmpty ? 1 : p.media.first.aspect),
              child: Stack(fit: StackFit.expand, children: [
                PageView.builder(
                  itemCount: p.media.length,
                  onPageChanged: (i) => setState(() => _page = i),
                  itemBuilder: (_, i) => p.media[i].isVideo
                      ? AutoVideo(url: p.media[i].url, play: i == _page, cover: false, muted: ValueNotifier(false))
                      : NetImage(p.media[i].url, fit: BoxFit.contain),
                ),
                if (p.media.length > 1)
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Glass(
                      radius: 14,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Text('${_page + 1}/${p.media.length}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 10),
          Text('❤ ${p.likeCount ?? 0}   💬 ${p.commentCount}   · ${_date(p.createdAt)}', style: TextStyle(color: context.fgMuted)),
          const SizedBox(height: 10),
          GlassField(controller: _location, hint: context.t('location'), prefix: Icon(Icons.place_outlined, color: context.fgMuted)),
          const SizedBox(height: 8),
          GlassField(controller: _caption, hint: context.t('caption_hint'), maxLines: 6),
          const SizedBox(height: 8),
          Glass(
            radius: 22,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              SwitchListTile(title: Text(context.t('turn_off_comments'), style: TextStyle(color: context.fg)), value: _commentsOff, onChanged: (v) => setState(() => _commentsOff = v)),
              SwitchListTile(title: Text(context.t('hide_likes'), style: TextStyle(color: context.fg)), value: _likesHidden, onChanged: (v) => setState(() => _likesHidden = v)),
              SwitchListTile(title: Text(context.t('archive_post'), style: TextStyle(color: context.fg)), value: _archived, onChanged: (v) => setState(() => _archived = v)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 6),
            child: Text('${context.t('comments')} · ${_comments?.length ?? 0}', style: TextStyle(fontWeight: FontWeight.w800, color: context.fg)),
          ),
          if (_comments == null) const Loader(),
          for (final c in _comments ?? const <Json>[])
            Glass(
              margin: const EdgeInsets.only(bottom: 6),
              radius: 18,
              child: ListTile(
                contentPadding: EdgeInsets.only(left: c['parentId'] != null ? 36 : 12, right: 4),
                leading: Avatar(user: User.fromJson(c['user'] as Json), size: 34, ring: 'none'),
                title: Text('${(c['user'] as Json)['username']}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: context.fg)),
                subtitle: Text('${c['text']}', style: TextStyle(color: context.fg)),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, color: Brand.like),
                  onPressed: () async {
                    await Api.instance.delete('/admin/comments/${c['id']}');
                    _loadComments();
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ======================= chatni ko'rish =======================
class _AdminChatScreen extends StatefulWidget {
  const _AdminChatScreen({required this.conversationId, required this.title});
  final int conversationId;
  final String title;
  @override
  State<_AdminChatScreen> createState() => _AdminChatScreenState();
}

class _AdminChatScreenState extends State<_AdminChatScreen> {
  List<Json>? _messages;
  Map<int, User> _members = {};
  bool _more = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool older = false}) async {
    final before = older && (_messages?.isNotEmpty ?? false) ? _messages!.first['id'] : null;
    final r = await Api.instance.get('/admin/conversations/${widget.conversationId}/messages', {'before': before});
    final list = (r['messages'] as List).cast<Json>();
    if (!mounted) return;
    setState(() {
      _members = {for (final m in (r['members'] as List).cast<Json>().map(User.fromJson)) m.id: m};
      _messages = older ? [...list, ...?_messages] : list;
      _more = list.length >= 100;
    });
  }

  String _body(Json m) {
    if (m['deleted'] == true) return '🗑 ${context.t('msg_deleted')}';
    return switch ('${m['kind']}') {
      'image' => '🖼 ${context.t('photo')}',
      'video' => '🎬 ${context.t('video')}',
      'post' => '📎 ${context.t('sent_post')} #${m['postId']}',
      'story_reply' => '↩ ${context.t('replied_story')}: ${m['text']}',
      'system' => context.t('${m['text']}'),
      _ => '${m['text']}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final msgs = _messages;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, widget.title, actions: [
        GlassIconButton(
          icon: Icons.delete_forever_rounded,
          color: Brand.like,
          onTap: () async {
            final ok = await confirmDialog(context, context.t('delete_chat_q'), context.t('delete'), context.t('cancel'));
            if (!ok) return;
            await Api.instance.delete('/admin/conversations/${widget.conversationId}');
            if (context.mounted) Navigator.pop(context);
          },
        ),
      ]),
      body: msgs == null
          ? const Loader()
          : ListView(
              padding: EdgeInsets.fromLTRB(12, topInset(context), 12, bottomInset(context)),
              children: [
                if (_more) Center(child: TextButton(onPressed: () => _load(older: true), child: Text(context.t('earlier')))),
                for (final m in msgs)
                  Builder(builder: (_) {
                    final u = _members[(m['userId'] as num).toInt()];
                    final media = '${m['mediaUrl']}';
                    return Glass(
                      margin: const EdgeInsets.only(bottom: 6),
                      radius: 18,
                      padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Avatar(user: u, size: 30, ring: 'none'),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Text(u?.username ?? '#${m['userId']}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: context.fg)),
                              const SizedBox(width: 6),
                              Text(_date((m['createdAt'] as num).toInt()), style: TextStyle(fontSize: 11, color: context.fgMuted)),
                            ]),
                            const SizedBox(height: 2),
                            SelectableText(_body(m), style: TextStyle(color: m['deleted'] == true ? context.fgMuted : context.fg)),
                            if (media.isNotEmpty && m['deleted'] != true && m['kind'] == 'image')
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(height: 160, child: NetImage(media, fit: BoxFit.contain))),
                              ),
                          ]),
                        ),
                        if (m['deleted'] != true)
                          IconButton(
                            icon: const Icon(Icons.delete_outline_rounded, color: Brand.like, size: 20),
                            onPressed: () async {
                              await Api.instance.delete('/admin/messages/${m['id']}');
                              setState(() => m['deleted'] = true);
                            },
                          ),
                      ]),
                    );
                  }),
              ],
            ),
    );
  }
}

// ======================= shikoyatlar =======================
class _ReportsScreen extends StatefulWidget {
  const _ReportsScreen();
  @override
  State<_ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<_ReportsScreen> {
  List<Json>? _reports;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Api.instance.get('/admin/reports');
    if (mounted) setState(() => _reports = (r['reports'] as List).cast<Json>());
  }

  @override
  Widget build(BuildContext context) {
    final list = _reports;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, context.t('reports')),
      body: list == null
          ? const Loader()
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(12, topInset(context), 12, bottomInset(context)),
                children: [
                  if (list.isEmpty) EmptyState(icon: Icons.flag_outlined, title: context.t('no_results')),
                  for (final r in list)
                    Glass(
                      margin: const EdgeInsets.only(bottom: 8),
                      radius: 22,
                      padding: const EdgeInsets.all(12),
                      child: Opacity(
                        opacity: r['resolved'] == true ? 0.55 : 1,
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Icon(Icons.flag_rounded, color: r['resolved'] == true ? context.fgMuted : Brand.like, size: 18),
                            const SizedBox(width: 6),
                            Text('${r['type']} #${r['targetId']}', style: TextStyle(fontWeight: FontWeight.w800, color: context.fg)),
                            const Spacer(),
                            Text(_date((r['createdAt'] as num).toInt()), style: TextStyle(fontSize: 12, color: context.fgMuted)),
                          ]),
                          const SizedBox(height: 6),
                          Text('${context.t('reporter')}: ${(r['reporter'] as Json?)?['username'] ?? '—'}', style: TextStyle(color: context.fgMuted)),
                          if (r['targetUser'] != null)
                            GestureDetector(
                              onTap: () => push(context, _AdminUserScreen(userId: ((r['targetUser'] as Json)['id'] as num).toInt())),
                              child: Text('${context.t('target')}: ${(r['targetUser'] as Json)['username']} →',
                                  style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
                            ),
                          if ('${r['reason']}'.isNotEmpty) Text('${r['reason']}', style: TextStyle(color: context.fg)),
                          // shikoyat qilingan GIF'ning o'zi
                          if (r['type'] == 'gif' && '${r['preview'] ?? ''}'.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(width: 140, height: 140, child: GifView(url: '${r['preview']}')),
                              ),
                            ),
                          const SizedBox(height: 8),
                          Row(children: [
                            if (r['type'] == 'gif' && '${r['preview'] ?? ''}'.isNotEmpty)
                              GlassButton(
                                label: context.t('delete'),
                                primary: false,
                                danger: true,
                                expand: false,
                                height: 34,
                                onTap: () async {
                                  await Api.instance.delete('/admin/gifs/${r['targetId']}');
                                  await Api.instance.post('/admin/reports/${r['id']}/resolve');
                                  _load();
                                },
                              ),
                            if (r['type'] == 'post')
                              GlassButton(
                                label: context.t('delete'),
                                primary: false,
                                danger: true,
                                expand: false,
                                height: 34,
                                onTap: () async {
                                  await Api.instance.delete('/admin/posts/${r['targetId']}');
                                  await Api.instance.post('/admin/reports/${r['id']}/resolve');
                                  _load();
                                },
                              ),
                            if (r['type'] == 'comment')
                              GlassButton(
                                label: context.t('delete'),
                                primary: false,
                                danger: true,
                                expand: false,
                                height: 34,
                                onTap: () async {
                                  await Api.instance.delete('/admin/comments/${r['targetId']}');
                                  await Api.instance.post('/admin/reports/${r['id']}/resolve');
                                  _load();
                                },
                              ),
                            const SizedBox(width: 6),
                            // shikoyatchiga javob: unga Xabarlar'dagi "Support" orqali boradi
                            GlassButton(
                              label: context.t('staff_reply'),
                              icon: Icons.reply_rounded,
                              primary: false,
                              expand: false,
                              height: 34,
                              onTap: () async {
                                if (await showSupportReply(context, (r['id'] as num).toInt())) _load();
                              },
                            ),
                            const Spacer(),
                            if (r['resolved'] != true)
                              GlassButton(
                                label: context.t('resolve'),
                                expand: false,
                                height: 34,
                                onTap: () async {
                                  await Api.instance.post('/admin/reports/${r['id']}/resolve');
                                  _load();
                                },
                              )
                            else
                              Text(context.t('resolved'), style: TextStyle(color: context.fgMuted)),
                          ]),
                        ]),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

// ======================= jurnal =======================
class _AuditScreen extends StatefulWidget {
  const _AuditScreen();
  @override
  State<_AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<_AuditScreen> {
  List<Json>? _entries;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Api.instance.get('/admin/audit');
    if (mounted) setState(() => _entries = (r['entries'] as List).cast<Json>());
  }

  @override
  Widget build(BuildContext context) {
    final list = _entries;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: _adminBar(context, context.t('audit')),
      body: list == null
          ? const Loader()
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(12, topInset(context), 12, bottomInset(context)),
                children: [
                  for (final e in list)
                    Glass(
                      margin: const EdgeInsets.only(bottom: 6),
                      radius: 16,
                      child: ListTile(
                        dense: true,
                        title: Text('${e['action']}  ${e['target_type']}${e['target_id'] != null ? ' #${e['target_id']}' : ''}',
                            style: TextStyle(fontWeight: FontWeight.w700, color: context.fg)),
                        subtitle: Text([_date((e['created_at'] as num).toInt()), if ('${e['details']}'.isNotEmpty) '${e['details']}', '${e['ip']}'].join(' · '),
                            style: TextStyle(color: context.fgMuted)),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
