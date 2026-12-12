import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/post_card.dart';
import 'create_screen.dart';
import 'inbox_screen.dart';
import 'notifications_screen.dart';
import 'story_viewer.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});
  @override
  State<FeedScreen> createState() => FeedScreenState();
}

class FeedScreenState extends State<FeedScreen> {
  final _scroll = ScrollController();
  final List<Post> _posts = [];
  List<StoryGroup> _tray = [];
  List<User> _suggest = [];
  bool _loading = true;
  bool _more = true;
  bool _loadingMore = false;
  Object? _error;
  int _seenVersion = -1;
  int _activeIndex = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = AppScope.of(context).feedVersion;
    if (_seenVersion != -1 && v != _seenVersion) _load();
    _seenVersion = v;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void scrollToTop() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic);
  }

  void _onScroll() {
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 800) _loadMore();
    // eng yuqoridagi ko'rinib turgan post — video faqat shunda ijro etiladi
    final idx = ((_scroll.offset - 120) / 520).floor().clamp(0, (_posts.length - 1).clamp(0, 1 << 20));
    if (idx != _activeIndex) setState(() => _activeIndex = idx);
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        Api.instance.get('/posts/feed'),
        Api.instance.get('/stories/tray'),
        Api.instance.get('/users/suggestions'),
      ]);
      final posts = (results[0]['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      if (!mounted) return;
      setState(() {
        _posts
          ..clear()
          ..addAll(posts);
        _tray = (results[1]['tray'] as List).cast<Json>().map(StoryGroup.fromJson).toList();
        _suggest = (results[2]['users'] as List).cast<Json>().map(User.fromJson).toList();
        _more = posts.length >= 15;
        _loading = false;
        _error = null;
      });
      if (mounted) AppScope.read(context).refreshCounters();
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (!_more || _loadingMore || _posts.isEmpty) return;
    _loadingMore = true;
    try {
      final r = await Api.instance.get('/posts/feed', {'before': _posts.last.id});
      final posts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      if (mounted) {
        setState(() {
          _posts.addAll(posts);
          _more = posts.length >= 15;
        });
      }
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
  }

  Future<void> _openTray(int i) async {
    await openStories(context, _tray, i);
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final me = s.me!;
    final hasMine = _tray.isNotEmpty && _tray.first.user.id == me.id;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        back: false,
        titleWidget: const Padding(padding: EdgeInsets.only(left: 6), child: MrgramLogo(size: 26)),
        actions: [
          GlassIconButton(
            icon: Icons.favorite_border_rounded,
            badge: s.unreadNotifications,
            onTap: () => push(context, const NotificationsScreen()).then((_) => s.refreshCounters()),
          ),
          GlassIconButton(
            icon: Icons.near_me_outlined,
            badge: s.unreadChats,
            onTap: () => push(context, const InboxScreen()).then((_) => s.refreshCounters()),
          ),
        ],
      ),
      body: RefreshIndicator(
        edgeOffset: topInset(context),
        onRefresh: _load,
        child: CustomScrollView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
            // ---- stories qatori ----
            SliverToBoxAdapter(
              child: SizedBox(
                height: 112,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  children: [
                    if (!hasMine)
                      _StoryBubble(
                        user: me,
                        label: context.t('your_story'),
                        ring: 'none',
                        add: true,
                        onTap: () => openStoryCreate(context).then((_) => _load()),
                      ),
                    for (var i = 0; i < _tray.length; i++)
                      _StoryBubble(
                        user: _tray[i].user,
                        label: _tray[i].user.id == me.id ? context.t('your_story') : _tray[i].user.username,
                        ring: _tray[i].allSeen ? 'seen' : 'unseen',
                        closeFriends: _tray[i].hasCloseFriends,
                        add: _tray[i].user.id == me.id,
                        onAdd: () => openStoryCreate(context).then((_) => _load()),
                        onTap: () => _openTray(i),
                      ),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(child: Loader())
            else if (_error != null && _posts.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: Icons.wifi_off_rounded,
                  title: context.err(_error!),
                  action: GlassButton(label: context.t('retry'), expand: false, onTap: () {
                    setState(() => _loading = true);
                    _load();
                  }),
                ),
              )
            else ...[
              if (_posts.isEmpty) SliverToBoxAdapter(child: _Welcome(users: _suggest)),
              SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, i) {
                    final p = _posts[i];
                    final card = PostCard(
                      key: ValueKey(p.id),
                      post: p,
                      active: i == _activeIndex,
                      onDeleted: () => setState(() => _posts.removeWhere((x) => x.id == p.id)),
                    );
                    // 3-postdan keyin tavsiyalar
                    if (i == 2 && _suggest.isNotEmpty) {
                      return Column(children: [card, _SuggestionsRow(users: _suggest)]);
                    }
                    return card;
                  },
                  childCount: _posts.length,
                ),
              ),
              if (_posts.isNotEmpty && !_more)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(children: [
                      Icon(Icons.check_circle_outline_rounded, size: 40, color: context.fg),
                      const SizedBox(height: 8),
                      Text(context.t('caught_up'), style: TextStyle(color: context.fgMuted, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
            ],
            SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
          ],
        ),
      ),
    );
  }
}

class _StoryBubble extends StatelessWidget {
  const _StoryBubble({
    required this.user,
    required this.label,
    required this.ring,
    required this.onTap,
    this.add = false,
    this.onAdd,
    this.closeFriends = false,
  });
  final User user;
  final String label;
  final String ring;
  final VoidCallback onTap;
  final bool add;
  final VoidCallback? onAdd;
  final bool closeFriends;
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 82,
        child: Column(children: [
          const SizedBox(height: 6),
          Stack(clipBehavior: Clip.none, children: [
            Avatar(user: user, size: 66, ring: ring == 'none' ? 'seen' : ring, closeFriends: closeFriends),
            if (add)
              Positioned(
                right: 0,
                bottom: 0,
                child: GestureDetector(
                  onTap: onAdd ?? onTap,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: context.bg),
                    padding: const EdgeInsets.all(2),
                    child: GlassPill(circle: true, shadow: false, child: Icon(Icons.add_rounded, size: 15, color: context.onPill)),
                  ),
                ),
              ),
          ]),
          const SizedBox(height: 6),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: context.fg, fontWeight: ring == 'unseen' ? FontWeight.w600 : FontWeight.w400)),
        ]),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.users});
  final List<User> users;
  @override
  Widget build(BuildContext context) {
    return Glass(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 14),
      radius: 28,
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Column(children: [
        const MrgramMark(size: 56),
        const SizedBox(height: 12),
        Text(context.t('welcome'), style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: context.fg)),
        const SizedBox(height: 4),
        Text(context.t('welcome_hint'), textAlign: TextAlign.center, style: TextStyle(color: context.fgMuted)),
        const SizedBox(height: 10),
        for (final u in users.take(8))
          UserTile(user: u, subtitle: u.reason == 'mutual' ? context.t('mutual') : (u.name.isNotEmpty ? u.name : context.t('popular'))),
      ]),
    );
  }
}

class _SuggestionsRow extends StatelessWidget {
  const _SuggestionsRow({required this.users});
  final List<User> users;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
          child: Text(context.t('suggested'), style: TextStyle(fontWeight: FontWeight.w700, color: context.fg)),
        ),
        SizedBox(
          height: 210,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            itemCount: users.length,
            itemBuilder: (_, i) {
              final u = users[i];
              return Glass(
                margin: const EdgeInsets.symmetric(horizontal: 4),
                radius: 24,
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: 130,
                  child: Column(children: [
                    Avatar(user: u, size: 72, onTap: () => openProfile(context, u.username)),
                    const SizedBox(height: 8),
                    Text(u.username,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, color: context.fg)),
                    Text(u.reason == 'mutual' ? context.t('mutual') : context.t('popular'),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.fgMuted)),
                    const Spacer(),
                    FollowButton(user: u, compact: true),
                  ]),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

/// Lentadagi "+" tugmasi uchun tez kirish
Future<void> openStoryCreate(BuildContext context) => openCreate(context, initialMode: CreateMode.story);
