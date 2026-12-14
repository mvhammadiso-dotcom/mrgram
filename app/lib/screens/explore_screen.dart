import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Kashf etish: ommabop postlar mozaikasi + qidiruv (akkauntlar, teglar)
/// Pastki menyudagi qidiruv tugmasi uzoq bosilganda oshiriladi: qidiruv maydoni darhol
/// faollashadi (klaviatura ochiladi)
final exploreSearchRequest = ValueNotifier<int>(0);
int _exploreSearchHandled = 0;

class ExploreScreen extends StatefulWidget {
  const ExploreScreen({super.key});
  @override
  State<ExploreScreen> createState() => _ExploreScreenState();
}

class _ExploreScreenState extends State<ExploreScreen> {
  final _q = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final List<Post> _posts = [];
  int _next = 0;
  bool _loading = true;
  bool _more = true;
  bool _searching = false;
  List<User> _users = [];
  List<Json> _tags = [];
  List<String> _recent = [];
  Timer? _debounce;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _loadRecent();
    _focus.addListener(() => setState(() => _searching = _focus.hasFocus || _q.text.isNotEmpty));
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 600) _loadMore();
    });
    exploreSearchRequest.addListener(_focusRequested);
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusRequested());
  }

  void _focusRequested() {
    if (!mounted || exploreSearchRequest.value == _exploreSearchHandled) return;
    _exploreSearchHandled = exploreSearchRequest.value;
    setState(() => _searching = true);
    _focus.requestFocus();
  }

  @override
  void dispose() {
    exploreSearchRequest.removeListener(_focusRequested);
    _debounce?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/posts/explore');
      if (!mounted) return;
      setState(() {
        _posts
          ..clear()
          ..addAll((r['posts'] as List).cast<Json>().map(Post.fromJson));
        _next = (r['next'] as num).toInt();
        _more = _posts.length >= 30;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (!_more || _loading) return;
    _loading = true;
    try {
      final r = await Api.instance.get('/posts/explore', {'offset': _next});
      final list = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      if (mounted) {
        setState(() {
          // tartib vaqtga qarab o'zgaradi: oldingi sahifadagilar qayta kelsa — tashlab ketiladi
          final have = _posts.map((p) => p.id).toSet();
          _posts.addAll(list.where((p) => have.add(p.id)));
          _next = (r['next'] as num).toInt();
          _more = list.length >= 30;
        });
      }
    } finally {
      _loading = false;
    }
  }

  Future<void> _loadRecent() async {
    final p = await SharedPreferences.getInstance();
    if (mounted) setState(() => _recent = p.getStringList('recent_search') ?? []);
  }

  Future<void> _remember(String s) async {
    _recent
      ..remove(s)
      ..insert(0, s);
    if (_recent.length > 15) _recent = _recent.sublist(0, 15);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('recent_search', _recent);
  }

  void _onChanged(String v) {
    setState(() => _searching = true);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      if (v.trim().isEmpty) {
        setState(() {
          _users = [];
          _tags = [];
        });
        return;
      }
      try {
        final r = await Api.instance.get('/search', {'q': v.trim()});
        if (!mounted || _q.text != v) return;
        setState(() {
          _users = (r['users'] as List).cast<Json>().map(User.fromJson).toList();
          _tags = (r['tags'] as List).cast<Json>();
        });
      } catch (_) {}
    });
  }

  void _cancelSearch() {
    _q.clear();
    _focus.unfocus();
    setState(() {
      _searching = false;
      _users = [];
      _tags = [];
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(GlassTopBar.height),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
            child: Row(
              children: [
                Expanded(
                  child: GlassField(
                    controller: _q,
                    focusNode: _focus,
                    radius: 20,
                    hint: context.t('search'),
                    prefix: Icon(Icons.search_rounded, size: 20, color: context.fgMuted),
                    onChanged: _onChanged,
                    onSubmitted: (v) {
                      if (v.trim().isNotEmpty) _remember(v.trim());
                    },
                  ),
                ),
                if (_searching) TextButton(onPressed: _cancelSearch, child: Text(context.t('cancel'))),
              ],
            ),
          ),
        ),
      ),
      body: _searching ? _searchView() : _gridView(),
    );
  }

  Widget _searchView() {
    final q = _q.text.trim();
    if (q.isEmpty) {
      return ListView(
        padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
        children: [
          if (_recent.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.t('recent'),
                      style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      final p = await SharedPreferences.getInstance();
                      await p.remove('recent_search');
                      setState(() => _recent = []);
                    },
                    child: Text(context.t('delete')),
                  ),
                ],
              ),
            ),
          for (final r in _recent)
            ListTile(
              leading: Icon(r.startsWith('#') ? Icons.tag_rounded : Icons.history_rounded, color: context.fgMuted),
              title: Text(r, style: TextStyle(color: context.fg)),
              onTap: () {
                _q.text = r;
                _onChanged(r);
              },
            ),
        ],
      );
    }
    return ListView(
      padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
      children: [
        Glass(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          radius: 22,
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              for (var i = 0; i < 2; i++)
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _tab = i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        color: _tab == i ? (context.isDark ? Colors.white.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.8)) : null,
                      ),
                      child: Text(
                        context.t(i == 0 ? 'accounts' : 'tags'),
                        style: TextStyle(fontWeight: FontWeight.w700, color: _tab == i ? context.fg : context.fgMuted),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (_tab == 0) ...[
          if (_users.isEmpty)
            Padding(
              padding: const EdgeInsets.all(30),
              child: Center(
                child: Text(context.t('no_results'), style: TextStyle(color: context.fgMuted)),
              ),
            ),
          for (final u in _users)
            UserTile(
              user: u,
              showFollow: false,
              subtitle: [if (u.name.isNotEmpty) u.name, '${compactNum(u.followerCount)} ${context.t('followers')}'].join(' • '),
              onTap: () {
                _remember(u.username);
                openProfile(context, u.username);
              },
            ),
        ] else ...[
          if (_tags.isEmpty)
            Padding(
              padding: const EdgeInsets.all(30),
              child: Center(
                child: Text(context.t('no_results'), style: TextStyle(color: context.fgMuted)),
              ),
            ),
          for (final t in _tags)
            ListTile(
              leading: Glass(
                radius: 22,
                padding: const EdgeInsets.all(10),
                child: Icon(Icons.tag_rounded, color: context.fg),
              ),
              title: Text(
                '#${t['tag']}',
                style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
              ),
              subtitle: Text('${compactNum((t['count'] as num).toInt())} ${context.t('posts')}', style: TextStyle(color: context.fgMuted)),
              onTap: () {
                _remember('#${t['tag']}');
                openTag(context, '${t['tag']}');
              },
            ),
        ],
      ],
    );
  }

  Widget _gridView() {
    if (_loading && _posts.isEmpty) return const Loader();
    return RefreshIndicator(
      edgeOffset: topInset(context),
      onRefresh: _load,
      child: CustomScrollView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
          if (_posts.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(icon: Icons.explore_outlined, title: context.t('no_posts')),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, block) => _MosaicBlock(posts: _posts.skip(block * 5).take(5).toList(), bigLeft: block.isOdd, all: _posts),
                childCount: (_posts.length / 5).ceil(),
              ),
            ),
          SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
        ],
      ),
    );
  }
}

/// 5 ta postdan iborat mozaika bloki: bitta katta (2x2) va to'rtta kichik
class _MosaicBlock extends StatelessWidget {
  const _MosaicBlock({required this.posts, required this.bigLeft, required this.all});
  final List<Post> posts;
  final bool bigLeft;
  final List<Post> all;

  Widget _cell(BuildContext context, int i) {
    if (i >= posts.length) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.all(0.75),
      child: ClipRect(
        child: Builder(
          builder: (context) {
            final tag = 'x${identityHashCode(all)}-${posts[i].id}';
            return PostThumb(
              post: posts[i],
              heroTag: tag,
              onTap: () => openPost(context, posts[i], list: all, heroTag: tag),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final s = c.maxWidth / 3;
        final big = SizedBox(width: s, height: s * 2, child: _cell(context, 0));
        final small = SizedBox(
          width: s * 2,
          height: s * 2,
          child: GridView.count(
            crossAxisCount: 2,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            children: [for (var i = 1; i < 5; i++) _cell(context, i)],
          ),
        );
        return Row(children: bigLeft ? [big, small] : [small, big]);
      },
    );
  }
}
