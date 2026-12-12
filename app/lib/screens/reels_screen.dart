import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'comments_sheet.dart';
import 'create_screen.dart';
import 'share_sheet.dart';

/// Vertikal videolar lentasi
class ReelsScreen extends StatefulWidget {
  const ReelsScreen({super.key, this.active = true, this.initial, this.list});
  final bool active;
  final Post? initial;
  final List<Post>? list;
  @override
  State<ReelsScreen> createState() => _ReelsScreenState();
}

class _ReelsScreenState extends State<ReelsScreen> {
  final List<Post> _reels = [];
  late final PageController _page = PageController();
  int _index = 0;
  bool _loading = true;
  bool _more = true;

  @override
  void initState() {
    super.initState();
    if (widget.list != null) {
      _reels.addAll(widget.list!.where((p) => p.media.isNotEmpty && p.media.first.isVideo));
      _loading = false;
      _more = false;
      final i = widget.initial == null ? 0 : _reels.indexWhere((p) => p.id == widget.initial!.id);
      _index = i < 0 ? 0 : i;
      WidgetsBinding.instance.addPostFrameCallback((_) => _page.jumpToPage(_index));
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/posts/reels');
      final list = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      if (mounted) {
        setState(() {
          _reels
            ..clear()
            ..addAll(list);
          _more = list.length >= 10;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (!_more || _reels.isEmpty) return;
    _more = false;
    final r = await Api.instance.get('/posts/reels', {'before': _reels.last.id});
    final list = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
    if (mounted) {
      setState(() {
        _reels.addAll(list);
        _more = list.length >= 10;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(children: [
          if (_loading)
            const Loader()
          else if (_reels.isEmpty)
            Theme(
              data: ThemeData.dark(),
              child: EmptyState(
                icon: Icons.smart_display_outlined,
                title: context.t('no_posts'),
                action: GlassButton(
                  label: context.t('new_reel'),
                  expand: false,
                  onTap: () => openCreate(context, initialMode: CreateMode.reel).then((_) => _load()),
                ),
              ),
            )
          else
            RefreshIndicator(
              onRefresh: _load,
              child: PageView.builder(
                controller: _page,
                scrollDirection: Axis.vertical,
                itemCount: _reels.length,
                onPageChanged: (i) {
                  setState(() => _index = i);
                  if (i >= _reels.length - 3) _loadMore();
                },
                itemBuilder: (_, i) => _ReelItem(
                  key: ValueKey(_reels[i].id),
                  post: _reels[i],
                  play: widget.active && i == _index,
                ),
              ),
            ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 0),
              child: Row(children: [
                if (Navigator.of(context).canPop())
                  GlassIconButton(icon: Icons.arrow_back_ios_new_rounded, color: Colors.white, onTap: () => Navigator.pop(context)),
                Text(context.t('reels'),
                    style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800, shadows: [Shadow(blurRadius: 10)])),
                const Spacer(),
                GlassIconButton(
                  icon: Icons.photo_camera_outlined,
                  color: Colors.white,
                  onTap: () => openCreate(context, initialMode: CreateMode.reel).then((_) => _load()),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class _ReelItem extends StatefulWidget {
  const _ReelItem({super.key, required this.post, required this.play});
  final Post post;
  final bool play;
  @override
  State<_ReelItem> createState() => _ReelItemState();
}

class _ReelItemState extends State<_ReelItem> {
  bool _paused = false;
  int _burst = 0;
  VideoPlayerController? _c;
  static final _muted = ValueNotifier<bool>(false);

  Post get p => widget.post;

  Future<void> _like({bool only = false}) async {
    if (only && p.liked) return;
    final was = p.liked;
    setState(() {
      p.liked = !was;
      if (p.likeCount != null) p.likeCount = p.likeCount! + (was ? -1 : 1);
    });
    try {
      was ? await Api.instance.delete('/posts/${p.id}/like') : await Api.instance.post('/posts/${p.id}/like');
    } catch (_) {}
  }

  Future<void> _save() async {
    final was = p.saved;
    setState(() => p.saved = !was);
    try {
      was ? await Api.instance.delete('/posts/${p.id}/save') : await Api.instance.post('/posts/${p.id}/save');
    } catch (_) {}
  }

  Widget _action(IconData icon, String? label, VoidCallback onTap, {Color color = Colors.white}) => GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(children: [
            Icon(icon, color: color, size: 30, shadows: const [Shadow(blurRadius: 10, color: Colors.black54)]),
            if (label != null)
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 8)])),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final m = p.media.first;
    return GestureDetector(
      onTap: () {
        setState(() => _paused = !_paused);
        _paused ? _c?.pause() : _c?.play();
      },
      onDoubleTap: () {
        setState(() => _burst++);
        _like(only: true);
      },
      child: Stack(fit: StackFit.expand, children: [
        AutoVideo(url: m.url, play: widget.play && !_paused, muted: _muted, onReady: (c) => _c = c),
        // pastki qorong'i gradient — matn o'qilishi uchun
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black26, Colors.transparent, Colors.transparent, Colors.black54],
              stops: [0, 0.2, 0.6, 1],
            ),
          ),
        ),
        HeartBurst(trigger: _burst),
        if (_paused) const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white70, size: 80)),
        Positioned(
          right: 8,
          bottom: bottomInset(context),
          child: Column(children: [
            _action(p.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                p.likeCount == null ? null : compactNum(p.likeCount!), _like,
                color: p.liked ? Brand.like : Colors.white),
            if (!p.commentsOff)
              _action(Icons.chat_bubble_outline_rounded, compactNum(p.commentCount), () => showComments(context, p).then((_) => setState(() {}))),
            _action(Icons.send_outlined, null, () => showShareSheet(context, p)),
            _action(p.saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, null, _save),
            ValueListenableBuilder<bool>(
              valueListenable: _muted,
              builder: (_, muted, _) => _action(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, null, () => _muted.value = !muted),
            ),
          ]),
        ),
        Positioned(
          left: 12,
          right: 70,
          bottom: bottomInset(context),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Avatar(user: p.user, size: 34, ring: 'none', onTap: () => openProfile(context, p.user.username)),
              const SizedBox(width: 8),
              Flexible(
                child: GestureDetector(
                  onTap: () => openProfile(context, p.user.username),
                  child: Text(p.user.username,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 8)])),
                ),
              ),
              if (p.user.verified) const VerifiedBadge(),
              const SizedBox(width: 8),
              if (p.user.followStatus == 'none')
                SizedBox(width: 110, child: Theme(data: ThemeData.dark(), child: FollowButton(user: p.user, compact: true, onChanged: (_) => setState(() {})))),
            ]),
            if (p.caption.isNotEmpty) ...[
              const SizedBox(height: 8),
              RichCaption(
                text: p.caption,
                maxLines: 2,
                style: const TextStyle(color: Colors.white, fontSize: 14, shadows: [Shadow(blurRadius: 8)]),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}
