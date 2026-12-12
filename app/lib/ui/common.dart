import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../screens/post_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/reels_screen.dart';
import '../screens/tag_screen.dart';
import 'glass.dart';

// ---------- navigatsiya ----------
Future<T?> push<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

void openProfile(BuildContext context, String username) => push(context, ProfileScreen(username: username));
void openTag(BuildContext context, String tag) => push(context, TagScreen(tag: tag));
/// To'rdagi post bosilganda: rasm bo'lsa — kattalashib post ko'rinishi ochiladi,
/// video bo'lsa — reels kabi vertikal surib ko'riladigan oyna (shu to'rdagi videolar bilan).
void openPost(BuildContext context, Post post, {List<Post>? list, String? heroTag}) {
  final all = list ?? [post];
  if (post.firstIsVideo) {
    final videos = all.where((p) => p.firstIsVideo).toList();
    Navigator.of(context).push(ZoomRoute(page: ReelsScreen(list: videos, initial: post, heroTag: heroTag)));
  } else {
    Navigator.of(context).push(ZoomRoute(page: PostListScreen(posts: all, initial: post, heroTag: heroTag)));
  }
}

/// Kattalashib ochiladigan sahifa o'tishi (Hero bilan birga ishlaydi)
class ZoomRoute<T> extends PageRouteBuilder<T> {
  ZoomRoute({required Widget page})
      : super(
          transitionDuration: const Duration(milliseconds: 300),
          reverseTransitionDuration: const Duration(milliseconds: 240),
          pageBuilder: (_, _, _) => page,
          transitionsBuilder: (_, a, _, child) {
            final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
            return FadeTransition(
              opacity: c,
              child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(c), child: child),
            );
          },
        );
}

/// Post muqovasi (Hero uchishi paytida ko'rsatiladi)
Widget postCover(Post p) {
  if (p.media.isEmpty) return const ColoredBox(color: Colors.black);
  final m = p.media.first;
  return m.isVideo ? VideoThumb(url: m.url, thumb: m.thumb) : NetImage(m.url);
}

/// Media atrofidagi Hero (tag bo'lmasa — o'zgarishsiz)
Widget mediaHero(String? tag, Post post, Widget child) => tag == null
    ? child
    : Hero(
        tag: tag,
        flightShuttleBuilder: (_, _, _, _, _) => ClipRect(child: postCover(post)),
        child: child,
      );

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
      expand: true,
      height: widget.compact ? 32 : 36,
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
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Row(children: [
          Avatar(user: user, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(user.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: context.fg)),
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
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 92, maxWidth: 124),
              child: IntrinsicWidth(child: FollowButton(user: user, compact: true)),
            ),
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
        mainAxisSpacing: 1.5,
        crossAxisSpacing: 1.5,
        childAspectRatio: reels ? 9 / 16 : 3 / 4,
      ),
      delegate: SliverChildBuilderDelegate(
        (context, i) {
          final tag = 'g${identityHashCode(posts)}-${posts[i].id}';
          return PostThumb(
            post: posts[i],
            heroTag: onTap == null ? tag : null,
            onTap: () => onTap != null ? onTap!(posts[i]) : openPost(context, posts[i], list: posts, heroTag: tag),
          );
        },
        childCount: posts.length,
      ),
    );
  }
}

class PostThumb extends StatelessWidget {
  const PostThumb({super.key, required this.post, this.onTap, this.heroTag});
  final Post post;
  final VoidCallback? onTap;
  final String? heroTag;
  @override
  Widget build(BuildContext context) {
    final m = post.media.isNotEmpty ? post.media.first : null;
    return GestureDetector(
      onTap: onTap,
      child: Stack(fit: StackFit.expand, children: [
        if (m == null) Container(color: Colors.black12) else mediaHero(heroTag, post, postCover(post)),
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
        if ((post.isReel || (m?.isVideo ?? false)) && post.likeCount != null)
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

/// Video muqovasi (to'rlarda). Video pleyer ochilmaydi — tezlik uchun faqat muqova rasmi
class VideoThumb extends StatelessWidget {
  const VideoThumb({super.key, required this.url, this.thumb = ''});
  final String url;
  final String thumb;
  @override
  Widget build(BuildContext context) {
    if (thumb.isNotEmpty) return NetImage(thumb);
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2C2C2E), Color(0xFF0A0A0B)],
        ),
      ),
      child: Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white70, size: 34)),
    );
  }
}

/// Avtomatik ijro etiladigan video (lenta va reels uchun).
/// Pleyer faqat kerak bo'lganda (play=true yoki bosilganda) ochiladi — telefon qotmasligi uchun.
class AutoVideo extends StatefulWidget {
  const AutoVideo({
    super.key,
    required this.url,
    this.play = true,
    this.loop = true,
    this.cover = true,
    this.onReady,
    this.muted,
    this.thumb = '',
    this.preload = false,
  });
  final String url;
  final bool play;

  /// Ko'rinmasa ham oldindan yuklab qo'yish (keyingi reel tez boshlanishi uchun)
  final bool preload;
  final bool loop;
  final bool cover;
  final ValueChanged<VideoPlayerController>? onReady;
  final ValueNotifier<bool>? muted;
  final String thumb;
  @override
  State<AutoVideo> createState() => AutoVideoState();
}

/// Butun ilova bo'yicha ovoz holati: boshida o'chiq; telefonning ovoz (+) tugmasi yoki videoga bir marta bosish yoqadi
final globalMuted = ValueNotifier<bool>(true);

class AutoVideoState extends State<AutoVideo> {
  VideoPlayerController? c;
  bool _failed = false;
  bool _manual = false;

  ValueNotifier<bool> get _muted => widget.muted ?? globalMuted;
  bool get _shouldPlay => widget.play || _manual;

  Timer? _idle;

  @override
  void initState() {
    super.initState();
    _muted.addListener(_applyVolume);
    if (widget.play || widget.preload) _ensure();
  }

  void _ensure() {
    if (c != null) return;
    final ctrl = VideoPlayerController.networkUrl(Uri.parse(Api.instance.media(widget.url)));
    c = ctrl;
    ctrl
      ..setLooping(widget.loop)
      ..initialize().then((_) {
        if (!mounted) return;
        _applyVolume();
        if (_shouldPlay) ctrl.play();
        widget.onReady?.call(ctrl);
        setState(() {});
      }).catchError((_) {
        if (mounted) setState(() => _failed = true);
      });
    setState(() {});
  }

  void _applyVolume() => c?.setVolume(_muted.value ? 0 : 1);

  @override
  void didUpdateWidget(AutoVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.play || widget.preload) {
      _idle?.cancel();
      _ensure();
    }
    if (oldWidget.play != widget.play && c?.value.isInitialized == true) {
      _shouldPlay ? c!.play() : c!.pause();
    }
    // ko'rinmay qolgan video bir necha soniyadan keyin xotiradan bo'shatiladi (telefon qotmasligi uchun)
    if (!widget.play && !widget.preload && !_manual && c != null) {
      _idle?.cancel();
      _idle = Timer(const Duration(seconds: 4), _release);
    }
  }

  void _release() {
    if (!mounted || widget.play || widget.preload || _manual) return;
    final old = c;
    setState(() => c = null);
    old?.dispose();
  }

  @override
  void dispose() {
    _idle?.cancel();
    _muted.removeListener(_applyVolume);
    c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = c;
    if (_failed) return Container(color: Colors.black, child: const Center(child: Icon(Icons.error_outline, color: Colors.white54)));
    if (v == null || !v.value.isInitialized) {
      return GestureDetector(
        onTap: v == null
            ? () {
                _manual = true;
                _ensure();
              }
            : null,
        child: Stack(fit: StackFit.expand, children: [
          VideoThumb(url: widget.url, thumb: widget.thumb),
          if (v != null)
            const Center(child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
        ]),
      );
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
/// Asosiy oynadagi tanlangan bo'lim (reels faqat o'z bo'limida ijro etiladi)
final homeTab = ValueNotifier<int>(0);

double bottomInset(BuildContext context) => MediaQuery.of(context).padding.bottom + 84;
double topInset(BuildContext context) => MediaQuery.of(context).padding.top + GlassTopBar.height;
