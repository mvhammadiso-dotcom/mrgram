import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/disk_json.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/post_card.dart';
import 'create_screen.dart';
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

  /// Tavsiya videolar: har pastga tortishda yangi seed — boshqa videolar. Sahifalash: obunalar
  /// kursori (_cursor/_cid) va shu paytgacha olingan tavsiyalar soni (_sug)
  String _seed = '';
  int _since = 0;
  int _sug = 0;
  int _cursor = 0;
  int _cid = 0;

  /// Har bir post kartasining kaliti — ekrandagi haqiqiy o'rnini o'lchash uchun
  final Map<int, GlobalKey> _cardKeys = {};
  bool _pickScheduled = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    // diskdagi lenta avval qo'yiladi: undagi eng yangi post bilan solishtirib, obunalarda yangi
    // narsa bo'lmasa tepaga yangi tavsiya video chiqadi
    _restore().whenComplete(() {
      if (mounted) _load(fresh: true);
    });
  }

  String? get _diskKey {
    final id = AppScope.read(context).me?.id;
    return id == null ? null : 'feed_$id';
  }

  /// Oxirgi lenta diskdan — ilova ochilishi bilan ko'rinadi, internetdan yangisi kelgach almashadi
  Future<void> _restore() async {
    final key = _diskKey;
    if (key == null) return;
    final c = await DiskJson.read(key);
    if (c == null || !mounted || !_loading) return;
    try {
      _apply(c['feed'] as Json, c['tray'] as Json, c['suggest'] as Json);
    } catch (_) {}
  }

  void _apply(Json feed, Json tray, Json suggest) {
    final posts = (feed['posts'] as List).cast<Json>().map(Post.fromJson).toList();
    setState(() {
      _posts
        ..clear()
        ..addAll(posts);
      _tray = (tray['tray'] as List).cast<Json>().map(StoryGroup.fromJson).toList();
      _suggest = (suggest['users'] as List).cast<Json>().map(User.fromJson).toList();
      _readPaging(feed, posts);
      _loading = false;
      _error = null;
      _activeIndex = 0;
    });
  }

  /// Server javobidagi sahifalash ma'lumoti (eski server: faqat postlar soni)
  void _readPaging(Json feed, List<Post> posts) {
    if (feed['more'] is bool) {
      _more = feed['more'] == true;
      _cursor = (feed['cursor'] as num?)?.toInt() ?? 0;
      _cid = (feed['cid'] as num?)?.toInt() ?? 0;
      _sug = (feed['sug'] as num?)?.toInt() ?? 0;
    } else {
      _more = posts.length >= 15;
      final own = posts.where((p) => !p.suggested);
      _cursor = own.isEmpty ? 0 : own.last.feedTs;
      _cid = own.isEmpty ? 0 : own.last.id;
      _sug = 0;
    }
  }

  AppState? _app;

  /// Boshqa joyda post qo'shilsa/o'chirilsa lenta yangilanadi (boshqa o'zgarishlarda qayta qurilmaydi)
  void _onApp() {
    final v = _app!.feedVersion;
    if (v != _seenVersion) {
      _seenVersion = v;
      _load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.read(context);
    if (!identical(s, _app)) {
      _app?.removeListener(_onApp);
      _app = s..addListener(_onApp);
      _seenVersion = s.feedVersion;
    }
  }

  @override
  void dispose() {
    _app?.removeListener(_onApp);
    _scroll.dispose();
    super.dispose();
  }

  void scrollToTop() {
    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic);
  }

  void _onScroll() {
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 800) _loadMore();
    _schedulePick();
  }

  /// Keyingi kadrda faol postni aniqlash (bir kadrda bir martadan ko'p emas)
  void _schedulePick() {
    if (_pickScheduled) return;
    _pickScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pickScheduled = false;
      if (mounted) _pickActive();
    });
  }

  /// Ekranda eng ko'p ko'rinib turgan post faol bo'ladi — uning videosi o'zi (ovozsiz) ijro etiladi
  void _pickActive() {
    final viewport = context.findRenderObject() as RenderBox?;
    if (viewport == null || !viewport.hasSize) return;
    final topEdge = topInset(context);
    final bottomEdge = viewport.size.height - bottomInset(context);
    var best = -1;
    var bestVisible = 0.0;
    for (var i = 0; i < _posts.length; i++) {
      final box = _cardKeys[_posts[i].id]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      final bottom = top + box.size.height;
      final visible = (bottom < bottomEdge ? bottom : bottomEdge) - (top > topEdge ? top : topEdge);
      if (visible > bestVisible) {
        bestVisible = visible;
        best = i;
      }
    }
    if (best >= 0 && best != _activeIndex) setState(() => _activeIndex = best);
  }

  /// [fresh] — pastga tortilganda: yangi seed, ya'ni yangi tavsiya videolar. Obunalarda yangi post
  /// bo'lmasa server tepaga ko'rilmagan tavsiya videoni qo'yadi. Boshqa paytlarda (story'dan
  /// qaytish, post qo'shish) tavsiyalar o'zgarmaydi — lentadagi joy yo'qolmaydi.
  Future<void> _load({bool fresh = false}) async {
    if (fresh || _seed.isEmpty) {
      _seed = '${DateTime.now().millisecondsSinceEpoch}';
      final own = _posts.where((p) => !p.suggested);
      _since = own.isEmpty ? 0 : own.map((p) => p.feedTs).reduce((a, b) => a > b ? a : b);
    }
    try {
      final results = await Future.wait([
        Api.instance.get('/posts/feed', {'seed': _seed, if (_since > 0) 'since': _since}),
        Api.instance.get('/stories/tray'),
        Api.instance.get('/users/suggestions'),
      ]);
      if (!mounted) return;
      _apply(results[0], results[1], results[2]);
      final key = _diskKey;
      if (key != null) DiskJson.write(key, {'feed': results[0], 'tray': results[1], 'suggest': results[2]});
      // kirishi bilan ekrandagi video o'zi boshlanadi
      _schedulePick();
      // story'lar ochilganda kutmasin: birinchi 10 tasi oldindan yuklanadi
      final me = AppScope.read(context).me;
      final next = _tray.where((g) => !g.muted && !g.allSeen && g.user.id != me?.id).toList();
      if (next.isNotEmpty) preloadStories(next, 0, -1);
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
      // repost qilinganlar ham lentada: tartib post yoki repost vaqtiga qarab; orada tavsiya videolar
      final r = await Api.instance.get('/posts/feed', {'seed': _seed, 'cursor': _cursor, 'cid': _cid, 'sug': _sug});
      final posts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      if (mounted) {
        setState(() {
          final have = _posts.map((p) => p.id).toSet();
          _posts.addAll(posts.where((p) => !have.contains(p.id)));
          _readPaging(r, posts);
        });
      }
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
  }

  Future<void> _openTray(int i) async {
    // ovozsiz qilinganlar ketma-ket ko'rishga qo'shilmaydi, faqat o'zi bosilsa ochiladi
    final g = _tray[i];
    final list = g.muted ? [g] : _tray.where((x) => !x.muted).toList();
    await openStories(context, list, list.indexOf(g));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.read(context);
    final me = s.me!;
    final hasMine = _tray.isNotEmpty && _tray.first.user.id == me.id;
    return Scaffold(
      body: Stack(
        children: [
          _body(context, s, me, hasMine),
          // yuqorida umumiy fon yo'q: "+", logotip va bildirishnomalar alohida suzuvchi shisha bo'laklar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FloatingTopBar(
              leading: FloatingIconButton(icon: Icons.add_rounded, size: 28, onTap: () => openCreate(context).then((_) => _load())),
              title: const MrgramLogo(size: 24),
              trailing: ListenableBuilder(
                listenable: s,
                builder: (context, _) => FloatingIconButton(
                  icon: Icons.favorite_border_rounded,
                  badge: s.unreadNotifications,
                  onTap: () => push(context, const NotificationsScreen()).then((_) => s.refreshCounters()),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, AppState s, User me, bool hasMine) {
    return RefreshIndicator(
      edgeOffset: topInset(context),
      onRefresh: () => _load(fresh: true),
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
          // ---- stories qatori ----
          SliverToBoxAdapter(
            child: SizedBox(
              height: 116,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                children: [
                  if (!hasMine)
                    _StoryBubble(user: me, label: context.t('your_story'), ring: 'none', add: true, onTap: () => openStoryCreate(context).then((_) => _load())),
                  for (var i = 0; i < _tray.length; i++)
                    Opacity(
                      // ovozsiz qilinganlar — oxirida, xira
                      opacity: _tray[i].muted ? 0.42 : 1,
                      child: _StoryBubble(
                        user: _tray[i].user,
                        label: _tray[i].user.id == me.id ? context.t('your_story') : _tray[i].user.username,
                        ring: _tray[i].allSeen || _tray[i].muted ? 'seen' : 'unseen',
                        closeFriends: _tray[i].hasCloseFriends,
                        add: _tray[i].user.id == me.id,
                        onAdd: () => openStoryCreate(context).then((_) => _load()),
                        onTap: () => _openTray(i),
                      ),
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
                action: GlassButton(
                  label: context.t('retry'),
                  expand: false,
                  onTap: () {
                    setState(() => _loading = true);
                    _load();
                  },
                ),
              ),
            )
          else ...[
            if (_posts.isEmpty) SliverToBoxAdapter(child: _Welcome(users: _suggest)),
            SliverList(
              delegate: SliverChildBuilderDelegate((context, i) {
                final p = _posts[i];
                final card = KeyedSubtree(
                  key: _cardKeys.putIfAbsent(p.id, () => GlobalKey()),
                  child: PostCard(
                    key: ValueKey(p.id),
                    post: p,
                    list: _posts,
                    active: i == _activeIndex,
                    onDeleted: () => setState(() => _posts.removeWhere((x) => x.id == p.id)),
                  ),
                );
                final item = p.suggested ? Column(mainAxisSize: MainAxisSize.min, children: [const _SuggestedLabel(), card]) : card;
                // 3-postdan keyin tavsiyalar
                if (i == 2 && _suggest.isNotEmpty) {
                  return Column(
                    children: [
                      item,
                      _SuggestionsRow(users: _suggest),
                    ],
                  );
                }
                return item;
              }, childCount: _posts.length),
            ),
            if (_posts.isNotEmpty && !_more)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Icon(Icons.check_circle_outline_rounded, size: 40, color: context.fg),
                      const SizedBox(height: 8),
                      Text(
                        context.t('caught_up'),
                        style: TextStyle(color: context.fgMuted, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
          ],
          SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
        ],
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
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 84,
        child: Column(
          children: [
            const SizedBox(height: 6),
            // halqa bo'lmasa ham uning joyi saqlanadi — hamma doiralar bir xil o'lchamda, yozuvlar bir qatorda
            Stack(
              clipBehavior: Clip.none,
              children: [
                Avatar(user: user, size: 62, ring: ring, closeFriends: closeFriends, reserveRing: true, openStory: false),
                if (add)
                  Positioned(
                    right: 2,
                    bottom: 2,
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
              ],
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15),
                      style: TextStyle(
                        fontSize: 12,
                        color: ring == 'seen' ? context.fgMuted : context.fg,
                        fontWeight: ring == 'unseen' ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ),
                  // o'zimning "Sizning story" yozuvida emas
                  if (!add && user.verified) const VerifiedBadge(size: 11),
                ],
              ),
            ),
          ],
        ),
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
      child: Column(
        children: [
          const MrgramMark(size: 56),
          const SizedBox(height: 12),
          Text(
            context.t('welcome'),
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: context.fg),
          ),
          const SizedBox(height: 4),
          Text(
            context.t('welcome_hint'),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.fgMuted),
          ),
          const SizedBox(height: 10),
          for (final u in users.take(8))
            UserTile(user: u, subtitle: u.reason == 'mutual' ? context.t('mutual') : (u.name.isNotEmpty ? u.name : context.t('popular'))),
        ],
      ),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
            child: Text(
              context.t('suggested'),
              style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
            ),
          ),
          SizedBox(
            height: 196,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: users.length,
              itemBuilder: (_, i) {
                final u = users[i];
                return Glass(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  radius: 18,
                  shadow: false,
                  padding: const EdgeInsets.all(10),
                  child: SizedBox(
                    width: 128,
                    child: Column(
                      children: [
                        Avatar(user: u, size: 64, onTap: () => openProfile(context, u.username)),
                        const SizedBox(height: 8),
                        NameBadge(
                          u.username,
                          verified: u.verified,
                          style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
                        ),
                        Text(
                          u.reason == 'mutual' ? context.t('mutual') : context.t('popular'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: context.fgMuted),
                        ),
                        const Spacer(),
                        FollowButton(user: u, compact: true),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Lentadagi "+" tugmasi uchun tez kirish
Future<void> openStoryCreate(BuildContext context) => openCreate(context, initialMode: CreateMode.story);

/// Tavsiya video kartasi ustidagi kichik yozuv
class _SuggestedLabel extends StatelessWidget {
  const _SuggestedLabel();
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      child: Row(
        children: [
          Icon(Icons.auto_awesome_rounded, size: 15, color: context.fgMuted),
          const SizedBox(width: 6),
          Text(
            context.t('suggested_for_you'),
            style: TextStyle(color: context.fgMuted, fontSize: 12.5, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
