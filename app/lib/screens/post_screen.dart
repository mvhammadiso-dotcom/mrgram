import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/post_card.dart';

/// Profil yoki qidiruv to'ridan bosilganda: tanlangan postdan boshlab ro'yxat
class PostListScreen extends StatefulWidget {
  const PostListScreen({super.key, required this.posts, required this.initial, this.title, this.heroTag});
  final List<Post> posts;
  final Post initial;
  final String? title;
  final String? heroTag;
  @override
  State<PostListScreen> createState() => _PostListScreenState();
}

class _PostListScreenState extends State<PostListScreen> {
  late final List<Post> _posts = List.of(widget.posts);
  final _keys = <int, GlobalKey>{};
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final k = _keys[widget.initial.id];
      if (k?.currentContext != null) Scrollable.ensureVisible(k!.currentContext!, alignment: 0.02);
    });
  }

  @override
  Widget build(BuildContext context) {
    // tanlangan postgacha bo'lganlarini ham chizish uchun oddiy Column (postlar soni cheklangan)
    final start = _posts.indexWhere((p) => p.id == widget.initial.id).clamp(0, _posts.length);
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: widget.title ?? (widget.initial.isReel ? context.t('reels') : context.t('posts'))),
      body: ListView.builder(
        controller: _scroll,
        padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
        itemCount: _posts.length - start,
        itemBuilder: (_, i) {
          final p = _posts[start + i];
          return PostCard(
            key: _keys.putIfAbsent(p.id, GlobalKey.new),
            post: p,
            active: i == 0,
            heroTag: i == 0 ? widget.heroTag : null,
            onDeleted: () {
              setState(() => _posts.removeWhere((x) => x.id == p.id));
              if (_posts.isEmpty) Navigator.pop(context);
            },
          );
        },
      ),
    );
  }
}

/// Bitta postni id bo'yicha ochish (bildirishnomalar, DM)
class PostByIdScreen extends StatelessWidget {
  const PostByIdScreen({super.key, required this.id});
  final int id;
  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: Api.instance.get('/posts/$id'),
      builder: (context, snap) {
        if (snap.hasData) {
          final p = Post.fromJson(snap.data!['post'] as Json);
          return PostListScreen(posts: [p], initial: p);
        }
        return Scaffold(
          extendBodyBehindAppBar: true,
          appBar: const GlassTopBar(),
          body: snap.hasError
              ? EmptyState(icon: Icons.hide_image_outlined, title: context.err(snap.error!))
              : const Loader(),
        );
      },
    );
  }
}

/// Postni yoqtirganlar ro'yxati
class LikesScreen extends StatefulWidget {
  const LikesScreen({super.key, required this.postId});
  final int postId;
  @override
  State<LikesScreen> createState() => _LikesScreenState();
}

class _LikesScreenState extends State<LikesScreen> {
  List<User>? _users;
  final _q = TextEditingController();
  @override
  void initState() {
    super.initState();
    Api.instance.get('/posts/${widget.postId}/likes').then((r) {
      if (mounted) setState(() => _users = (r['users'] as List).cast<Json>().map(User.fromJson).toList());
    }).catchError((_) {
      if (mounted) setState(() => _users = []);
    });
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.toLowerCase();
    final list = (_users ?? []).where((u) => q.isEmpty || u.username.contains(q) || u.name.toLowerCase().contains(q)).toList();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('liked_by_title')),
      body: _users == null
          ? const Loader()
          : ListView(
              padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                  child: GlassField(
                    controller: _q,
                    hint: context.t('search'),
                    prefix: Icon(Icons.search_rounded, color: context.fgMuted),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                for (final u in list) UserTile(user: u),
              ],
            ),
    );
  }
}
