import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Hashtag sahifasi: #tag bo'yicha barcha postlar
class TagScreen extends StatefulWidget {
  const TagScreen({super.key, required this.tag});
  final String tag;
  @override
  State<TagScreen> createState() => _TagScreenState();
}

class _TagScreenState extends State<TagScreen> {
  List<Post>? _posts;
  Object? _error;

  @override
  void initState() {
    super.initState();
    Api.instance.get('/posts/tag/${Uri.encodeComponent(widget.tag)}').then((r) {
      if (mounted) setState(() => _posts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
    }).catchError((Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final posts = _posts;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: '#${widget.tag}'),
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
        SliverToBoxAdapter(
          child: Glass(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            radius: 26,
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Glass(
                radius: 36,
                strength: 1.5,
                child: SizedBox(width: 72, height: 72, child: Icon(Icons.tag_rounded, color: context.fg, size: 36)),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('#${widget.tag}', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: context.fg)),
                  if (posts != null)
                    Text('${compactNum(posts.length)} ${context.t('posts')}', style: TextStyle(color: context.fgMuted)),
                ]),
              ),
            ]),
          ),
        ),
        if (_error != null)
          SliverFillRemaining(hasScrollBody: false, child: EmptyState(icon: Icons.error_outline, title: context.err(_error!)))
        else if (posts == null)
          const SliverToBoxAdapter(child: Loader())
        else if (posts.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(icon: Icons.photo_library_outlined, title: context.t('no_posts')),
          )
        else
          PostGrid(posts: posts),
        SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
      ]),
    );
  }
}
