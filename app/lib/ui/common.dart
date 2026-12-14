import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/media_cache.dart';
import '../core/models.dart';
import '../screens/post_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/reels_screen.dart';
import '../screens/tag_screen.dart';
import 'glass.dart';

// ---------- navigatsiya ----------
Future<T?> push<T>(BuildContext context, Widget page) => Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));

/// Butun ekranda ochiladigan sahifa (pastki menyu ko'rinmaydi) — masalan, chat
Future<T?> pushFull<T>(BuildContext context, Widget page) => Navigator.of(context, rootNavigator: true).push<T>(MaterialPageRoute(builder: (_) => page));

void openProfile(BuildContext context, String username) => push(context, ProfileScreen(username: username));
void openTag(BuildContext context, String tag) => push(context, TagScreen(tag: tag));

/// To'rdagi post bosilganda: rasm bo'lsa — kattalashib post ko'rinishi ochiladi,
/// video bo'lsa — reels kabi vertikal surib ko'riladigan oyna (shu to'rdagi videolar bilan).
void openPost(BuildContext context, Post post, {List<Post>? list, String? heroTag}) {
  final all = list ?? [post];
  if (post.firstIsVideo) {
    // bir post ro'yxatda ikki marta bo'lsa (masalan, sahifalar orasida takrorlansa) — bittasi qoladi
    final seen = <int>{};
    final videos = [
      for (final p in all)
        if (p.firstIsVideo && seen.add(p.id)) p,
    ];
    // butun ekran: pastki menyu yashiriladi, pastda "Izoh qo'shish" qatori
    Navigator.of(context, rootNavigator: true).push(
      ZoomRoute(
        page: ReelsScreen(list: videos, initial: post, heroTag: heroTag),
      ),
    );
  } else {
    Navigator.of(context).push(
      ZoomRoute(
        page: PostListScreen(posts: all, initial: post, heroTag: heroTag),
      ),
    );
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
    : KeepHero(
        tag: tag,
        shuttle: (_) => ClipRect(child: postCover(post)),
        child: child,
      );

/// Hero, lekin uchish paytida ichidagi widget (video pleyer) o'chirilib qayta yaratilmaydi —
/// joyida ko'rinmas holda qoladi. Shunda lentaga qaytilganda video boshidan yuklanmaydi
/// (qora miltillash yo'q), ochilayotgan reels esa uchish paytidayoq yuklana boshlaydi.
class KeepHero extends StatefulWidget {
  const KeepHero({super.key, required this.tag, required this.shuttle, required this.child});
  final Object tag;
  final WidgetBuilder shuttle;
  final Widget child;
  @override
  State<KeepHero> createState() => _KeepHeroState();
}

class _KeepHeroState extends State<KeepHero> {
  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) => Hero(
    tag: widget.tag,
    flightShuttleBuilder: (ctx, _, _, _, _) => widget.shuttle(ctx),
    placeholderBuilder: (ctx, size, child) => SizedBox.fromSize(
      size: size,
      // faqat ochiq (joriy) sahifadagi video ishlaydi: yopilayotgan reels darhol to'xtaydi
      child: TickerMode(
        enabled: ModalRoute.isCurrentOf(ctx) ?? true,
        child: Opacity(opacity: 0, child: child),
      ),
    ),
    child: KeyedSubtree(key: _key, child: widget.child),
  );
}

/// Matndagi #hashtag va @mention'larni bosiladigan qiladi
class RichCaption extends StatefulWidget {
  const RichCaption({super.key, required this.text, this.username, this.maxLines, this.style, this.verified = false});

  /// muallif tasdiqlangan — nomidan keyin belgi
  final bool verified;
  final String text;
  final String? username;
  final int? maxLines;
  final TextStyle? style;
  @override
  State<RichCaption> createState() => _RichCaptionState();
}

/// #teg, @foydalanuvchi va havolalar (https://..., www..., sayt.uz)
final _tokenRe = RegExp(
  r'([#@][\p{L}\p{N}_.]+)|(https?://\S+|www\.\S+|\b[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)*\.(?:uz|com|ru|org|net|io|me|app|dev|co|info|xyz|tv|site|online|store|pro|tech|kz|tj|kg|edu|gov|link|bio)(?:/\S*)?)',
  unicode: true,
);

/// Havolani telefon brauzerida ochish (faqat http/https)
Future<void> openUrl(BuildContext context, String raw) async {
  var s = raw.trim();
  if (s.isEmpty) return;
  if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://').hasMatch(s)) s = 'https://$s';
  final uri = Uri.tryParse(s);
  var ok = false;
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https') && uri.host.isNotEmpty) {
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
  if (!ok && context.mounted) toast(context, context.t('link_open_failed'));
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
      spans.add(
        TextSpan(
          text: widget.verified ? widget.username : '${widget.username} ',
          style: base.copyWith(fontWeight: FontWeight.w700),
          recognizer: _tap(() => openProfile(context, widget.username!)),
        ),
      );
      if (widget.verified) spans.addAll([verifiedSpan(size: (base.fontSize ?? 14) * 0.9), const TextSpan(text: ' ')]);
    }
    var last = 0;
    for (final m in _tokenRe.allMatches(widget.text)) {
      if (m.start > last) spans.add(TextSpan(text: widget.text.substring(last, m.start)));
      var token = m.group(0)!;
      if (m.group(1) == null) {
        // havola: oxiridagi tinish belgilari havolaga kirmaydi
        final url = token.replaceAll(RegExp(r'[.,!?;:)\]]+$'), '');
        spans.add(TextSpan(text: url, style: link, recognizer: _tap(() => openUrl(context, url))));
        if (url.length < token.length) spans.add(TextSpan(text: token.substring(url.length)));
      } else {
        final value = token.substring(1).replaceAll(RegExp(r'\.+$'), '');
        spans.add(TextSpan(text: token, style: link, recognizer: _tap(() => token.startsWith('#') ? openTag(context, value) : openProfile(context, value))));
      }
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
      final r = u.followStatus == 'none' ? await Api.instance.post('/users/${u.username}/follow') : await Api.instance.delete('/users/${u.username}/follow');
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
    return GlassButton(label: label, primary: primary, loading: _busy, expand: true, height: widget.compact ? 32 : 36, onTap: _onTap);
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
        child: Row(
          children: [
            Avatar(user: user, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          user.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: context.fg),
                        ),
                      ),
                      if (user.verified) const VerifiedBadge(),
                    ],
                  ),
                  if ((subtitle ?? user.name).isNotEmpty)
                    Text(
                      subtitle ?? user.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.fgMuted, fontSize: 13),
                    ),
                ],
              ),
            ),
            if (trailing != null)
              trailing!
            else if (showFollow && user.followStatus != 'self')
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 92, maxWidth: 124),
                child: IntrinsicWidth(child: FollowButton(user: user, compact: true)),
              ),
          ],
        ),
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
      delegate: SliverChildBuilderDelegate((context, i) {
        final tag = 'g${identityHashCode(posts)}-${posts[i].id}';
        return PostThumb(
          post: posts[i],
          heroTag: onTap == null ? tag : null,
          onTap: () => onTap != null ? onTap!(posts[i]) : openPost(context, posts[i], list: posts, heroTag: tag),
        );
      }, childCount: posts.length),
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
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (m == null) Container(color: Colors.black12) else mediaHero(heroTag, post, postCover(post)),
          Positioned(
            top: 6,
            right: 6,
            child: Row(
              children: [
                if (post.pinned) const _ThumbIcon(Icons.push_pin_rounded),
                if (post.media.length > 1) const _ThumbIcon(Icons.collections_rounded) else if (m?.isVideo ?? false) const _ThumbIcon(Icons.movie_rounded),
              ],
            ),
          ),
          // videolarda — ko'rishlar soni (▶ 1.1k)
          if (post.isReel || (m?.isVideo ?? false))
            Positioned(
              left: 6,
              bottom: 6,
              child: Row(
                children: [
                  const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 17,
                    shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                  ),
                  const SizedBox(width: 1),
                  Text(
                    compactNum(post.viewCount),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ThumbIcon extends StatelessWidget {
  const _ThumbIcon(this.icon);
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4),
    child: Icon(
      icon,
      color: Colors.white,
      size: 18,
      shadows: const [Shadow(color: Colors.black54, offset: Offset(0, 1))],
    ),
  );
}

/// Video muqovasi (to'rlarda). Video pleyer ochilmaydi — tezlik uchun faqat muqova rasmi
class VideoThumb extends StatelessWidget {
  const VideoThumb({super.key, required this.url, this.thumb = '', this.fit = BoxFit.cover});
  final String url;
  final String thumb;
  final BoxFit fit;
  @override
  Widget build(BuildContext context) {
    if (thumb.isNotEmpty) return NetImage(thumb, fit: fit);
    // muqova saqlanmagan (eski yoki muqovasiz yuklangan) video — qora o'rniga videoning birinchi kadri
    return _FirstFrame(url: url, fit: fit);
  }
}

class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder();
  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF2C2C2E), Color(0xFF0A0A0B)]),
    ),
    child: Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white70, size: 34)),
  );
}

/// Videoning birinchi kadri (ijro etilmaydi, ovozsiz). Bir vaqtda faqat bir nechtasi ochiladi —
/// qolganlari oddiy fon bilan turadi, telefon qotmasligi uchun.
class _FirstFrame extends StatefulWidget {
  const _FirstFrame({required this.url, required this.fit});
  final String url;
  final BoxFit fit;
  @override
  State<_FirstFrame> createState() => _FirstFrameState();
}

class _FirstFrameState extends State<_FirstFrame> {
  static int _live = 0;
  static const _max = 4;
  VideoPlayerController? _c;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(_FirstFrame old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _stop();
      _start();
    }
  }

  void _start() {
    final u = Api.instance.media(widget.url);
    if (u.isEmpty || _live >= _max) return;
    _live++;
    final c = MediaCache.instance.controllerNow(widget.url, options: VideoPlayerOptions(mixWithOthers: true), save: false);
    _c = c;
    c
        .initialize()
        .then((_) async {
          if (!mounted || _c != c) return;
          await c.setVolume(0);
          // ba'zi videolarning 0-kadri qora — sal keyingisi olinadi
          await c.seekTo(const Duration(milliseconds: 150));
          if (mounted && _c == c) setState(() => _ready = true);
        })
        .catchError((_) {});
  }

  void _stop() {
    final c = _c;
    if (c == null) return;
    _c = null;
    _ready = false;
    _live--;
    c.dispose();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null || !_ready || !c.value.isInitialized || c.value.size.isEmpty) return const _ThumbPlaceholder();
    return ColoredBox(
      color: Colors.black,
      child: FittedBox(
        fit: widget.fit,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: c.value.size.width,
          height: c.value.size.height,
          child: IgnorePointer(child: VideoPlayer(c)),
        ),
      ),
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
    this.onRelease,
    this.muted,
    this.thumb = '',
    this.preload = false,
    this.portraitCover = false,
    this.aspectHint = 0,
  });
  final String url;
  final bool play;

  /// true bo'lsa — faqat tik (portret) video ekranni to'ldiradi; yotiq/kvadrat video
  /// kesilmasdan (kattalashmasdan) to'liq ko'rsatiladi
  final bool portraitCover;

  /// Video yuklanmasdan oldingi taxminiy eni/bo'yi (post ma'lumotidan), muqova shunga qarab joylanadi
  final double aspectHint;

  /// Ko'rinmasa ham oldindan yuklab qo'yish (keyingi reel tez boshlanishi uchun)
  final bool preload;
  final bool loop;
  final bool cover;
  final ValueChanged<VideoPlayerController>? onReady;

  /// Pleyer xotiradan bo'shatilishidan oldin (unga ulangan tinglovchilarni olib tashlash uchun)
  final VoidCallback? onRelease;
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

  /// Video ekranda ko'rinib turibdimi: boshqa bo'limga o'tilsa yoki ustidan sahifa ochilsa
  /// (TickerMode o'chadi) — ijro to'xtaydi. Aks holda yashirin video telefonni qotiradi.
  bool _onstage = true;

  ValueNotifier<bool> get _muted => widget.muted ?? globalMuted;
  bool get _wanted => widget.play || _manual;
  bool get _shouldPlay => _wanted && _onstage;
  bool get _keep => _onstage && (_wanted || widget.preload);

  Timer? _idle;

  @override
  void initState() {
    super.initState();
    _muted.addListener(_applyVolume);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final on = TickerMode.valuesOf(context).enabled;
    if (on != _onstage || c == null) {
      _onstage = on;
      _sync();
    }
  }

  @override
  void didUpdateWidget(AutoVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  /// Holatni (ko'rinish, play, preload) pleyerga moslaydi
  void _sync() {
    if (_keep) {
      _idle?.cancel();
      _ensure();
    }
    final ctrl = c;
    if (ctrl != null && ctrl.value.isInitialized) {
      if (_shouldPlay) {
        if (!ctrl.value.isPlaying) ctrl.play();
      } else if (ctrl.value.isPlaying) {
        ctrl.pause();
      }
    }
    // kerak bo'lmay qolgan pleyer bir necha soniyadan keyin xotiradan bo'shatiladi
    if (!_keep && ctrl != null && !(_idle?.isActive ?? false)) {
      _idle = Timer(const Duration(seconds: 4), _release);
    }
  }

  bool _opening = false;

  void _ensure() {
    if (c != null || _opening) return;
    // video diskda bo'lsa — fayldan (qayta yuklanmaydi)
    final now = MediaCache.instance.fileNow(widget.url);
    if (now != null) return _attach(VideoPlayerController.file(now));
    _opening = true;
    MediaCache.instance.controller(widget.url).then((ctrl) {
      _opening = false;
      if (!mounted || !_keep || c != null) {
        ctrl.dispose();
        return;
      }
      _attach(ctrl);
    });
  }

  /// birinchi kadr haqiqatan chizildimi: shungacha muqova ustida turadi (qora miltillamasin)
  bool _frame = false;

  void _watchFrame() {
    final ctrl = c;
    if (ctrl == null || _frame) return;
    if (ctrl.value.isInitialized && ctrl.value.position > Duration.zero) {
      ctrl.removeListener(_watchFrame);
      if (mounted) setState(() => _frame = true);
    }
  }

  void _attach(VideoPlayerController ctrl) {
    c = ctrl;
    _frame = false;
    ctrl.addListener(_watchFrame);
    ctrl
      ..setLooping(widget.loop)
      ..initialize()
          .then((_) {
            if (!mounted || c != ctrl) return;
            _applyVolume();
            if (_shouldPlay) ctrl.play();
            widget.onReady?.call(ctrl);
            setState(() {});
          })
          .catchError((_) {
            if (mounted && c == ctrl) setState(() => _failed = true);
          });
    if (mounted) setState(() {});
  }

  void _applyVolume() => c?.setVolume(_muted.value ? 0 : 1);

  void _release() {
    if (!mounted || _keep) return;
    final old = c;
    _manual = false;
    widget.onRelease?.call();
    old?.removeListener(_watchFrame);
    setState(() {
      c = null;
      _frame = false;
    });
    old?.dispose();
  }

  @override
  void dispose() {
    _idle?.cancel();
    _muted.removeListener(_applyVolume);
    c?.dispose();
    super.dispose();
  }

  bool _cover(double aspect) => widget.cover && !(widget.portraitCover && aspect > 0 && aspect >= 0.75);

  @override
  Widget build(BuildContext context) {
    final v = c;
    if (_failed) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(child: Icon(Icons.error_outline, color: Colors.white54)),
      );
    }
    if (v == null || !v.value.isInitialized) {
      return GestureDetector(
        onTap: v == null
            ? () {
                _manual = true;
                _sync();
              }
            : null,
        child: ColoredBox(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              VideoThumb(url: widget.url, thumb: widget.thumb, fit: _cover(widget.aspectHint) ? BoxFit.cover : BoxFit.contain),
              if (v != null)
                const Center(
                  child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                ),
            ],
          ),
        ),
      );
    }
    final aspect = v.value.aspectRatio;
    final cover = _cover(aspect);
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover)
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(
                width: v.value.size.width,
                height: v.value.size.height,
                child: IgnorePointer(child: VideoPlayer(v)),
              ),
            )
          else
            Center(
              child: AspectRatio(
                aspectRatio: aspect,
                child: IgnorePointer(child: VideoPlayer(v)),
              ),
            ),
          // pleyer tayyor, lekin kadr hali yo'q — muqova ko'rinib turadi
          if (!_frame && widget.thumb.isNotEmpty)
            IgnorePointer(
              child: VideoThumb(url: widget.url, thumb: widget.thumb, fit: cover ? BoxFit.cover : BoxFit.contain),
            ),
        ],
      ),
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
                child: const Icon(
                  Icons.favorite_rounded,
                  size: 110,
                  color: Colors.white,
                  shadows: [Shadow(color: Colors.black45, offset: Offset(0, 1))],
                ),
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

double bottomInset(BuildContext context) {
  final b = MediaQuery.paddingOf(context).bottom;
  // Asosiy oynada (Scaffold.extendBody) pastki padding suzuvchi menyu balandligini allaqachon o'z ichiga oladi
  return b >= 56 ? b + 12 : b + 24;
}

double topInset(BuildContext context) => MediaQuery.of(context).padding.top + GlassTopBar.height;
