import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../screens/post_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/tag_screen.dart';
import 'glass.dart';

// ---------- navigatsiya ----------
Future<T?> push<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

void openProfile(BuildContext context, String username) => push(context, ProfileScreen(username: username));
void openTag(BuildContext context, String tag) => push(context, TagScreen(tag: tag));
void openPost(BuildContext context, Post post, {List<Post>? list}) =>
    push(context, PostListScreen(posts: list ?? [post], initial: post));

/// Matndagi #hashtag va @mention'larni bosiladigan qiladi
class RichCaption extends StatefulWidget {
  const RichCaption({super.key, required this.text, this.username, this.maxLines, this.style});
  final String text;
  final String? username;
  final int? maxLines;
  final TextStyle? style;
  @override
  State<RichCaption> createState() => _RichCaptionState();
}

class _RichCaptionState extends State<RichCaption> {
  bool _expanded = false;
  final List<TapGestureRecognizer> _rec = [];

  @override
  void dispose() {
    for (final r in _rec) {
      r.dispose();
    }
    super.dispose();
  }

  TapGestureRecognizer _tap(VoidCallback fn) {
    final r = TapGestureRecognizer()..onTap = fn;
    _rec.add(r);
    return r;
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _rec) {
      r.dispose();
    }
    _rec.clear();
    final base = widget.style ?? TextStyle(color: context.fg, fontSize: 14, height: 1.35);
    final link = base.copyWith(fontWeight: FontWeight.w700);
    final spans = <InlineSpan>[];
    if (widget.username != null) {
      spans.add(TextSpan(
        text: '${widget.username} ',
        style: base.copyWith(fontWeight: FontWeight.w700),
        recognizer: _tap(() => openProfile(context, widget.username!)),
      ));
    }
    final re = RegExp(r'([#@][\p{L}\p{N}_.]+)', unicode: true);
    var last = 0;
    for (final m in re.allMatches(widget.text)) {
      if (m.start > last) spans.add(TextSpan(text: widget.text.substring(last, m.start)));
      final token = m.group(0)!;
      final value = token.substring(1).replaceAll(RegExp(r'\.+$'), '');
      spans.add(TextSpan(
        text: token,
        style: link,
        recognizer: _tap(() => token.startsWith('#') ? openTag(context, value) : openProfile(context, value)),
      ));
      last = m.end;
    }
    if (last < widget.text.length) spans.add(TextSpan(text: widget.text.substring(last)));
    final rich = Text.rich(
      TextSpan(style: base, children: spans),
      maxLines: _expanded ? null : widget.maxLines,
      overflow: _expanded || widget.maxLines == null ? TextOverflow.visible : TextOverflow.ellipsis,
    );
    if (widget.maxLines == null || _expanded) return rich;
    return GestureDetector(onTap: () => setState(() => _expanded = true), child: rich);
  }
}

/// Obuna tugmasi: holatga qarab matn va uslub o'zgaradi
class FollowButton extends StatefulWidget {
  const FollowButton({super.key, required this.user, this.compact = false, this.onChanged});
  final User user;
  final bool compact;
  final ValueChanged<User>? onChanged;
  @override
  State<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<FollowButton> {
  bool _busy = false;

  Future<void> _toggle() async {
    final u = widget.user;
    setState(() => _busy = true);
    try {
      final r = u.followStatus == 'none'
          ? await Api.instance.post('/users/${u.username}/follow')
          : await Api.instance.delete('/users/${u.username}/follow');
      final nu = User.fromJson(r['user'] as Json);
      u.followStatus = nu.followStatus;
      u.followerCount = nu.followerCount;
      u.canSee = nu.canSee;
      widget.onChanged?.call(nu);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _onTap() async {
    final u = widget.user;
    if (u.followStatus == 'accepted') {
      final ok = await confirmDialog(context, '${context.t('unfollow')} @${u.username}?', context.t('unfollow'), context.t('cancel'));
      if (!ok) return;
    }
    await _toggle();
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    if (u.followStatus == 'self') return const SizedBox.shrink();
    final primary = u.followStatus == 'none';
    final label = switch (u.followStatus) {
      'accepted' => context.t('following_btn'),
      'pending' => context.t('requested'),
      _ => u.followsYou ? context.t('follow_back') : context.t('follow'),
    };
    return GlassButton(
      label: label,
      primary: primary,
      loading: _busy,
      expand: !widget.compact,
      height: widget.compact ? 34 : 40,
      onTap: _onTap,
    );
  }
}

/// Foydalanuvchi qatori (ro'yxatlarda)
class UserTile extends StatelessWidget {
  const UserTile({super.key, required this.user, this.trailing, this.subtitle, this.onTap, this.showFollow = true});
  final User user;
  final Widget? trailing;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool showFollow;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap ?? () => openProfile(context, user.username),
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(children: [
          Avatar(user: user, size: 48),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(user.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700, color: context.fg)),
                ),
                if (user.verified) const VerifiedBadge(),
              ]),
              if ((subtitle ?? user.name).isNotEmpty)
                Text(subtitle ?? user.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.fgMuted, fontSize: 13)),
            ]),
          ),
          if (trailing != null)
            trailing!
          else if (showFollow && user.followStatus != 'self')
            SizedBox(width: 120, child: FollowButton(user: user, compact: true)),
        ]),
      ),
    );
  }
}

/// Profil va qidiruvdagi 3 ustunli to'r
class PostGrid extends StatelessWidget {
  const PostGrid({super.key, required this.posts, this.reels = false, this.onTap});
  final List<Post> posts;
  final bool reels;
  final void Function(Post)? onTap;
  @override
  Widget build(BuildContext context) {
    return SliverGrid(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
        childAspectRatio: reels ? 9 / 16 : 1,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, i) => PostThumb(post: posts[i], onTap: () => (onTap ?? (p) => openPost(context, p, list: posts))(posts[i])),
        childCount: posts.length,
      ),
    );
  }
}

class PostThumb extends StatelessWidget {
  const PostThumb({super.key, required this.post, this.onTap});
  final Post post;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final m = post.media.isNotEmpty ? post.media.first : null;
    return GestureDetector(
      onTap: onTap,
      child: Stack(fit: StackFit.expand, children: [
        if (m == null)
          Container(color: Colors.black12)
        else if (m.isVideo)
          VideoThumb(url: m.url)
        else
          NetImage(m.url),
        Positioned(
          top: 6,
          right: 6,
          child: Row(children: [
            if (post.pinned) const _ThumbIcon(Icons.push_pin_rounded),
            if (post.media.length > 1)
              const _ThumbIcon(Icons.collections_rounded)
            else if (m?.isVideo ?? false)
              const _ThumbIcon(Icons.movie_rounded),
          ]),
        ),
        if (post.isReel && post.likeCount != null)
          Positioned(
            left: 6,
            bottom: 6,
            child: Row(children: [
              const Icon(Icons.favorite_rounded, color: Colors.white, size: 14, shadows: [Shadow(blurRadius: 6)]),
              const SizedBox(width: 3),
              Text(compactNum(post.likeCount!),
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 6)])),
            ]),
          ),
      ]),
    );
  }
}

class _ThumbIcon extends StatelessWidget {
  const _ThumbIcon(this.icon);
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Icon(icon, color: Colors.white, size: 18, shadows: const [Shadow(blurRadius: 8, color: Colors.black54)]),
      );
}

/// Videoning birinchi kadri (to'rlarda)
class VideoThumb extends StatefulWidget {
  const VideoThumb({super.key, required this.url});
  final String url;
  @override
  State<VideoThumb> createState() => _VideoThumbState();
}

class _VideoThumbState extends State<VideoThumb> {
  VideoPlayerController? _c;
  @override
  void initState() {
    super.initState();
    _c = VideoPlayerController.networkUrl(Uri.parse(Api.instance.media(widget.url)))
      ..initialize().then((_) {
        if (mounted) setState(() {});
      }).catchError((_) {});
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null || !c.value.isInitialized) {
      return Container(color: Colors.black, child: const Icon(Icons.play_circle_outline_rounded, color: Colors.white54));
    }
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
    );
  }
}

/// Avtomatik ijro etiladigan video (lenta va reels uchun)
class AutoVideo extends StatefulWidget {
  const AutoVideo({super.key, required this.url, this.play = true, this.loop = true, this.cover = true, this.onReady, this.muted});
  final String url;
  final bool play;
  final bool loop;
  final bool cover;
  final ValueChanged<VideoPlayerController>? onReady;
  final ValueNotifier<bool>? muted;
  @override
  State<AutoVideo> createState() => AutoVideoState();
}

/// Butun ilova bo'yicha ovoz holati (lentadagi videolar uchun)
final globalMuted = ValueNotifier<bool>(true);

class AutoVideoState extends State<AutoVideo> {
  VideoPlayerController? c;
  bool _failed = false;

  ValueNotifier<bool> get _muted => widget.muted ?? globalMuted;

  @override
  void initState() {
    super.initState();
    _muted.addListener(_applyVolume);
    c = VideoPlayerController.networkUrl(Uri.parse(Api.instance.media(widget.url)))
      ..setLooping(widget.loop)
      ..initialize().then((_) {
        if (!mounted) return;
        _applyVolume();
        if (widget.play) c!.play();
        widget.onReady?.call(c!);
        setState(() {});
      }).catchError((_) {
        if (mounted) setState(() => _failed = true);
      });
  }

  void _applyVolume() => c?.setVolume(_muted.value ? 0 : 1);

  @override
  void didUpdateWidget(AutoVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.play != widget.play && c?.value.isInitialized == true) {
      widget.play ? c!.play() : c!.pause();
    }
  }

  @override
  void dispose() {
    _muted.removeListener(_applyVolume);
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = c;
    if (_failed) return Container(color: Colors.black, child: const Icon(Icons.error_outline, color: Colors.white54));
    if (v == null || !v.value.isInitialized) {
      return Container(color: Colors.black, child: const Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final player = SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v));
    return ColoredBox(
      color: Colors.black,
      child: widget.cover
          ? FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge, child: player)
          : Center(child: AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v))),
    );
  }
}

/// Ikki marta bosilganda chiqadigan katta yurak animatsiyasi
class HeartBurst extends StatefulWidget {
  const HeartBurst({super.key, required this.trigger});
  final int trigger;
  @override
  State<HeartBurst> createState() => _HeartBurstState();
}

class _HeartBurstState extends State<HeartBurst> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 750));
  @override
  void didUpdateWidget(HeartBurst old) {
    super.didUpdateWidget(old);
    if (old.trigger != widget.trigger) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) {
          if (_c.value == 0 || _c.value == 1) return const SizedBox.shrink();
          final t = _c.value;
          final scale = t < 0.3 ? Curves.easeOutBack.transform(t / 0.3) * 1.15 : (t < 0.8 ? 1.0 : 1 - (t - 0.8) * 2);
          final opacity = t < 0.75 ? 1.0 : (1 - (t - 0.75) / 0.25);
          return Center(
            child: Opacity(
              opacity: opacity.clamp(0, 1),
              child: Transform.scale(
                scale: scale,
                child: const Icon(Icons.favorite_rounded,
                    size: 110, color: Colors.white, shadows: [Shadow(blurRadius: 24, color: Colors.black45)]),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Pastki menyu uchun bo'sh joy (suzuvchi menyu kontentni yopmasligi uchun)
double bottomInset(BuildContext context) => MediaQuery.of(context).padding.bottom + 96;
double topInset(BuildContext context) => MediaQuery.of(context).padding.top + 72;
