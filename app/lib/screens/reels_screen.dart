import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/media_cache.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'comments_sheet.dart';
import 'create_screen.dart';
import 'share_sheet.dart';
import '../ui/post_social.dart';

/// Vertikal videolar lentasi.
///  - [tabIndex] berilsa — asosiy oynadagi Reels bo'limi (tavsiyalar, pastga tortib yangilash)
///  - [list] berilsa — to'r/profildan ochilgan videolar (tepaga surib keyingisiga o'tiladi)
class ReelsScreen extends StatefulWidget {
  const ReelsScreen({super.key, this.tabIndex, this.initial, this.list, this.heroTag});
  final int? tabIndex;
  final Post? initial;
  final List<Post>? list;

  /// To'rdan ochilganda kattalashish animatsiyasi uchun
  final String? heroTag;
  @override
  State<ReelsScreen> createState() => ReelsScreenState();
}

/// Videoni oxirigacha ko'rgach keyingisiga avtomatik o'tish
final reelsAutoScroll = ValueNotifier<bool>(false);

class ReelsScreenState extends State<ReelsScreen> {
  /// ikki barmoq bilan kattalashtirilayotganda sahifa almashmaydi
  bool _zooming = false;
  final List<Post> _reels = [];
  late PageController _page;
  int _index = 0;
  int _heroIndex = -1;
  bool _loading = true;
  bool _more = true;
  bool _loadingMore = false;
  String _seed = '';
  final _rnd = math.Random();

  /// 'for_you' — ko'rganlariga o'xshash; 'fresh' — qiziqishdan qat'i nazar ko'rilmaganlar
  String _mode = 'for_you';
  String? _pendingMode;
  int _loadId = 0;

  /// Shu safar ekranda ko'rsatilgan videolar — yangilaganda ular oxirga suriladi
  /// (oxirigacha ko'rilmagan bo'lsa ham bir xil video tepada qolmasin)
  final _shown = <int>{};
  final _refreshKey = GlobalKey<RefreshIndicatorState>();

  bool get _isTab => widget.tabIndex != null;

  @override
  void initState() {
    super.initState();
    if (widget.list != null) {
      // takroriy post bo'lsa sahifalar kaliti to'qnashmasin
      final seen = <int>{};
      _reels.addAll(widget.list!.where((p) => p.firstIsVideo && seen.add(p.id)));
      _loading = false;
      _more = false;
      final i = widget.initial == null ? 0 : _reels.indexWhere((p) => p.id == widget.initial!.id);
      _index = i < 0 ? 0 : i;
      _heroIndex = _index;
      _page = PageController(initialPage: _index);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _preloadAhead();
      });
    } else {
      _page = PageController();
      _load();
    }
    homeTab.addListener(_onTab);
  }

  void _onTab() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    homeTab.removeListener(_onTab);
    _page.dispose();
    super.dispose();
  }

  /// Pastki menyudagi Reels tugmasi: bir marta bosilsa — ko'rganlariga o'xshash yangi tavsiyalar,
  /// bosib turilsa ([fresh]) — qiziqishlardan qat'i nazar hali ko'rilmagan videolar
  void refresh({bool fresh = false}) {
    if (!_isTab) return;
    _pendingMode = fresh ? 'fresh' : 'for_you';
    if (fresh) toast(context, context.t('reels_fresh'));
    final ind = _refreshKey.currentState;
    if (ind != null && !_loading) {
      ind.show();
    } else {
      _load();
    }
  }

  /// Yangi tavsiyalar to'plami (yangi seed — boshqa tartib)
  Future<void> _load() async {
    _mode = _pendingMode ?? 'for_you';
    _pendingMode = null;
    _seed = '${DateTime.now().millisecondsSinceEpoch}${_rnd.nextInt(999)}';
    final id = ++_loadId;
    try {
      final r = await Api.instance.get('/posts/reels', {'seed': _seed, 'offset': 0, 'mode': _mode});
      final list = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      // eskiroq so'rov kech qaytsa, yangisining ustiga yozmaydi
      if (!mounted || id != _loadId) return;
      if (_isTab && _reels.isNotEmpty) _shown.add(_reels[_index.clamp(0, _reels.length - 1)].id);
      final fresh = [...list.where((p) => !_shown.contains(p.id)), ...list.where((p) => _shown.contains(p.id))];
      setState(() {
        _reels
          ..clear()
          ..addAll(fresh);
        _more = r['more'] == true;
        _loading = false;
        _index = 0;
      });
      if (_page.hasClients) _page.jumpToPage(0);
      // ilova ochilayotganda lenta bilan raqobat qilmasin: bo'lim ko'rinsa darhol, aks holda biroz keyin
      if (homeTab.value == widget.tabIndex) {
        _preloadAhead();
      } else {
        Future<void>.delayed(const Duration(seconds: 6), () {
          if (mounted) _preloadAhead();
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    if (!_more || _loadingMore || _reels.isEmpty || !_isTab) return;
    _loadingMore = true;
    var added = 0;
    try {
      final id = _loadId;
      final r = await Api.instance.get('/posts/reels', {'seed': _seed, 'offset': _reels.length, 'mode': _mode});
      if (id != _loadId) return;
      final list = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList();
      if (mounted) {
        setState(() {
          final have = _reels.map((p) => p.id).toSet();
          final fresh = list.where((p) => !have.contains(p.id)).toList();
          added = fresh.length;
          _reels.addAll(fresh);
          _more = r['more'] == true && list.isNotEmpty;
        });
      }
    } catch (_) {
    } finally {
      _loadingMore = false;
    }
    // ro'yxatda yetarlicha oldinda bo'lguncha zanjir bo'lib davom etadi
    if (mounted && added > 0) _preloadAhead();
  }

  /// Ko'rilayotgan reel'dan keyingi 3 tasi diskka oldindan yuklanadi (aylantirganda darhol ochiladi);
  /// ro'yxatda 10 ta qolmasa — yana olinadi (faqat ma'lumot, video emas)
  static const _ahead = 3;
  static const _aheadList = 10;
  void _preloadAhead() {
    if (_reels.isEmpty) return;
    final next = _reels.skip(_index + 1).take(_ahead).toList();
    MediaCache.instance.preloadVideos([
      for (final p in next)
        if (p.firstIsVideo) p.media.first.url,
    ]);
    MediaCache.instance.preloadImages([
      for (final p in next.take(8))
        if (p.media.isNotEmpty && p.media.first.thumb.isNotEmpty) p.media.first.thumb,
    ]);
    if (_reels.length - 1 - _index < _aheadList) _loadMore();
  }

  void _next() {
    if (_index < _reels.length - 1) _page.nextPage(duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic);
  }

  void _openComments() {
    if (_reels.isEmpty) return;
    final p = _reels[_index.clamp(0, _reels.length - 1)];
    if (p.commentsOff) return;
    showComments(context, p).then((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    // faqat ko'rinib turganda ijro etiladi: o'z bo'limida va ustidan to'liq sahifa ochilmagan bo'lsa
    // (pastdan chiqadigan oynalar — izohlar, ulashish — ochilganda video to'xtamaydi)
    final visible = (!_isTab || homeTab.value == widget.tabIndex) && TickerMode.valuesOf(context).enabled;
    final mq = MediaQuery.of(context);
    final current = _reels.isEmpty ? null : _reels[_index.clamp(0, _reels.length - 1)];
    // video pastki menyu / izoh qatori ortigacha cho'ziladi (ular video ustida suzadi);
    // tugmalar va matn ulardan yuqorida turadi. Reels bo'limida padding.bottom = menyu balandligi (Scaffold.extendBody),
    // to'r/profildan ochilganda — izoh qatori balandligi (48 + 8 + 8) va tizim paneli.
    final navInset = _isTab ? mq.padding.bottom : 64 + mq.padding.bottom;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: buildTheme(Brightness.dark),
        child: Builder(
          builder: (context) {
            return Scaffold(
              backgroundColor: Colors.black,
              resizeToAvoidBottomInset: false,
              // video ekranning eng tepasidan (holat paneli ortidan) boshlanadi va pastgacha cho'ziladi;
              // yuqori qator holat paneli ostida, "Izoh qo'shish" qatori video ustida suzadi
              body: Stack(
                children: [
                  if (_loading)
                    const Loader()
                  else if (_reels.isEmpty)
                    EmptyState(
                      icon: Icons.smart_display_outlined,
                      title: context.t('no_posts'),
                      action: GlassButton(
                        label: context.t('new_reel'),
                        expand: false,
                        onTap: () => openCreate(context, initialMode: CreateMode.reel).then((_) => _load()),
                      ),
                    )
                  else
                    RefreshIndicator(
                      key: _refreshKey,
                      // birinchi videoda pastga tortilsa — yangi tavsiyalar
                      onRefresh: _isTab ? _load : () async {},
                      notificationPredicate: (n) => _isTab && n.depth == 0,
                      edgeOffset: mq.padding.top + 44,
                      color: Colors.white,
                      backgroundColor: Colors.black87,
                      child: PageView.builder(
                        controller: _page,
                        scrollDirection: Axis.vertical,
                        physics: _zooming ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(parent: ClampingScrollPhysics()),
                        itemCount: _reels.length,
                        onPageChanged: (i) {
                          if (_isTab && _index < _reels.length) _shown.add(_reels[_index].id);
                          setState(() => _index = i);
                          _preloadAhead();
                        },
                        itemBuilder: (_, i) => _ReelItem(
                          key: ValueKey(_reels[i].id),
                          post: _reels[i],
                          play: visible && i == _index,
                          preload: visible && i == _index + 1,
                          bottomInset: navInset,
                          heroTag: i == _heroIndex ? widget.heroTag : null,
                          onEnded: _next,
                          onHide: () => setState(() => _reels.removeAt(i)),
                          onZoom: (z) {
                            if (z != _zooming) setState(() => _zooming = z);
                          },
                        ),
                      ),
                    ),
                  Positioned(top: mq.padding.top + 2, left: 4, right: 6, child: _topRow(context)),
                  if (!_isTab)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: _CommentBar(post: current, onTap: _openComments),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _topRow(BuildContext context) => Row(
    children: [
      if (!_isTab && Navigator.of(context).canPop())
        GlassIconButton(icon: Icons.arrow_back_rounded, color: Colors.white, onTap: () => Navigator.pop(context))
      else
        GlassIconButton(
          icon: Icons.add_rounded,
          size: 28,
          color: Colors.white,
          onTap: () => openCreate(context, initialMode: CreateMode.reel).then((_) => _load()),
        ),
      const SizedBox(width: 4),
      Text(
        context.t('reels'),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 21,
          fontWeight: FontWeight.w800,
          shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
        ),
      ),
      const Spacer(),
      ValueListenableBuilder<bool>(
        valueListenable: globalMuted,
        builder: (_, muted, _) => GlassIconButton(
          icon: muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
          size: 22,
          color: Colors.white,
          onTap: () => globalMuted.value = !muted,
        ),
      ),
    ],
  );
}

/// To'r/profildan ochilgan reels ostidagi "Izoh qo'shish..." qatori (video ustida suzuvchi shisha)
class _CommentBar extends StatelessWidget {
  const _CommentBar({required this.post, required this.onTap});
  final Post? post;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final off = post?.commentsOff ?? false;
    return Padding(
      padding: EdgeInsets.fromLTRB(10, 8, 10, 8 + MediaQuery.paddingOf(context).bottom),
      child: GestureDetector(
        onTap: off ? null : onTap,
        child: Glass(
          radius: 24,
          strength: 1.5,
          shadow: false,
          child: Container(
            height: 48,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(context.t(off ? 'comments_off' : 'add_comment'), style: const TextStyle(color: Colors.white60, fontSize: 15)),
          ),
        ),
      ),
    );
  }
}

/// Video ostidagi ingichka ijro chizig'i
class _Progress extends StatelessWidget {
  const _Progress({required this.controller});
  final VideoPlayerController controller;
  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        height: 2,
        child: ColoredBox(
          color: Colors.white24,
          child: ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (_, v, _) {
              final d = v.duration.inMilliseconds;
              final f = d <= 0 ? 0.0 : (v.position.inMilliseconds / d).clamp(0.0, 1.0);
              return Align(
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  widthFactor: f,
                  heightFactor: 1,
                  child: const ColoredBox(color: Colors.white),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _ReelItem extends StatefulWidget {
  const _ReelItem({
    super.key,
    required this.post,
    required this.play,
    required this.onEnded,
    required this.onHide,
    this.preload = false,
    this.heroTag,
    this.bottomInset = 0,
    this.onZoom,
  });
  final Post post;

  /// ikki barmoq bilan kattalashtirish boshlandi / tugadi
  final ValueChanged<bool>? onZoom;

  /// Pastdan band joy (Reels bo'limida — suzuvchi menyu balandligi)
  final double bottomInset;
  final bool play;
  final bool preload;
  final String? heroTag;
  final VoidCallback onEnded;
  final VoidCallback onHide;
  @override
  State<_ReelItem> createState() => _ReelItemState();
}

class _ReelItemState extends State<_ReelItem> with SingleTickerProviderStateMixin {
  bool _held = false;

  /// chetini bosib turilganda — 2x tezlik
  bool _fast = false;

  // ikki barmoq bilan kattalashtirish (qo'yib yuborilganda joyiga qaytadi)
  final _pointers = <int, Offset>{};
  double _zoom = 1, _baseZoom = 1, _startDist = 1;
  Offset _pan = Offset.zero, _basePan = Offset.zero, _startFocal = Offset.zero, _origin = Offset.zero;
  double _fromZoom = 1;
  Offset _fromPan = Offset.zero;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 260))
    ..addListener(() {
      final t = Curves.easeOutCubic.transform(_back.value);
      setState(() {
        _zoom = _fromZoom + (1 - _fromZoom) * t;
        _pan = Offset.lerp(_fromPan, Offset.zero, t)!;
      });
    });
  int _burst = 0;
  int _muteFlash = 0;
  VideoPlayerController? _c;
  bool _endedFired = false;

  // ko'rish vaqti (tavsiyalar uchun serverga yuboriladi)
  final _watch = Stopwatch();

  Post get p => widget.post;

  @override
  void initState() {
    super.initState();
    if (widget.play) _watch.start();
  }

  @override
  void didUpdateWidget(_ReelItem old) {
    super.didUpdateWidget(old);
    if (widget.play && !old.play) {
      _watch.start();
      _endedFired = false;
    }
    if (!widget.play && old.play) {
      _flushWatch();
      if (_fast) _setFast(false);
    }
  }

  @override
  void dispose() {
    _back.dispose();
    _flushWatch();
    _c?.removeListener(_onTick);
    super.dispose();
  }

  void _flushWatch() {
    _watch.stop();
    final ms = _watch.elapsedMilliseconds;
    _watch.reset();
    if (ms > 600) Api.instance.post('/posts/${p.id}/view', {'ms': ms}).ignore();
  }

  void _onReady(VideoPlayerController c) {
    _c?.removeListener(_onTick);
    c.addListener(_onTick);
    setState(() => _c = c);
  }

  void _onRelease() {
    _c?.removeListener(_onTick);
    if (mounted) setState(() => _c = null);
  }

  void _onTick() {
    final c = _c;
    if (c == null || !widget.play || !reelsAutoScroll.value || _endedFired) return;
    final v = c.value;
    if (v.duration > Duration.zero && v.position >= v.duration - const Duration(milliseconds: 250)) {
      _endedFired = true;
      widget.onEnded();
    }
  }

  void _setFast(bool on) {
    setState(() => _fast = on);
    _c?.setPlaybackSpeed(on ? 2.0 : 1.0);
    if (on) HapticFeedback.lightImpact();
  }

  void _pDown(PointerDownEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length != 2) return;
    _back.stop();
    final ps = _pointers.values.toList();
    _startDist = math.max((ps[0] - ps[1]).distance, 1);
    _startFocal = (ps[0] + ps[1]) / 2;
    _baseZoom = _zoom;
    _basePan = _pan;
    if (_zoom <= 1.01) {
      final sz = context.size ?? Size.zero;
      _origin = _startFocal - Offset(sz.width / 2, sz.height / 2);
    }
    widget.onZoom?.call(true);
  }

  void _pMove(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length < 2) return;
    final ps = _pointers.values.take(2).toList();
    final focal = (ps[0] + ps[1]) / 2;
    setState(() {
      _zoom = (_baseZoom * (ps[0] - ps[1]).distance / _startDist).clamp(1.0, 5.0);
      _pan = _basePan + (focal - _startFocal);
    });
  }

  void _pUp(PointerEvent e) {
    final had = _pointers.length;
    _pointers.remove(e.pointer);
    if (had >= 2 && _pointers.length < 2) {
      _fromZoom = _zoom;
      _fromPan = _pan;
      _back.forward(from: 0);
      widget.onZoom?.call(false);
    }
  }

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

  void _more() {
    showActions(context, [
      SheetAction(context.t('interested'), Icons.check_circle_outline_rounded, () async {
        await Api.instance.post('/posts/${p.id}/interest', {'value': 1});
        if (mounted) toast(context, context.t('interested_done'));
      }),
      SheetAction(context.t('not_interested'), Icons.highlight_off_rounded, () async {
        await Api.instance.post('/posts/${p.id}/interest', {'value': -1});
        if (mounted) {
          toast(context, context.t('not_interested_done'));
          widget.onHide();
        }
      }),
      null,
      SheetAction(
        context.t('auto_scroll'),
        Icons.slideshow_rounded,
        () => reelsAutoScroll.value = !reelsAutoScroll.value,
        trailing: ValueListenableBuilder<bool>(
          valueListenable: reelsAutoScroll,
          builder: (_, on, _) => Icon(on ? Icons.toggle_on_rounded : Icons.toggle_off_outlined, size: 34),
        ),
      ),
      SheetAction(context.t('copy_link'), Icons.link_rounded, () {
        Clipboard.setData(ClipboardData(text: '${Api.instance.baseUrl}/p/${p.id}'));
        toast(context, context.t('link_copied'));
      }),
      SheetAction(context.t('save'), p.saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, _save),
      null,
      SheetAction(context.t('report'), Icons.flag_outlined, () async {
        await Api.instance.post('/report', {'type': 'post', 'id': p.id});
        if (mounted) toast(context, context.t('reported'));
      }, danger: true),
    ]);
  }

  /// O'ng ustundagi amal: 3D xrom belgi + soni (bir xil kenglikda — ustun tekis turadi)
  /// Har bir amal ostida son uchun joy doim ajratilgan: son paydo bo'lsa/yo'qolsa ustun qimirlamaydi
  Widget _action(Widget icon, String? label, VoidCallback onTap, {bool reserve = true}) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: SizedBox(
      width: 56,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            if (reserve || label != null) ...[
              const SizedBox(height: 4),
              SizedBox(
                height: 14,
                child: label == null
                    ? null
                    : Text(
                        label,
                        maxLines: 1,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          height: 1,
                          shadows: [Shadow(color: Colors.black54, offset: Offset(0, 1))],
                        ),
                      ),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = p.media.first;
    final bottom = 10.0 + widget.bottomInset;
    final c = _c;
    final zoomed = _zoom > 1.01;
    return Listener(
      onPointerDown: _pDown,
      onPointerMove: _pMove,
      onPointerUp: _pUp,
      onPointerCancel: _pUp,
      child: GestureDetector(
        // bir marta bosish — ovozni yoqish/o'chirish; ikki marta — like;
        // o'ng/chap chetini bosib turish — 2x tezlik; o'rtasini bosib turish — pauza
        onTap: () {
          globalMuted.value = !globalMuted.value;
          setState(() => _muteFlash++);
        },
        onLongPressStart: (d) {
          if (_pointers.length >= 2) return;
          final w = context.size?.width ?? 400;
          if (d.localPosition.dx > w * 0.66 || d.localPosition.dx < w * 0.22) {
            _setFast(true);
          } else {
            setState(() => _held = true);
            _c?.pause();
          }
        },
        onLongPressEnd: (_) {
          if (_fast) {
            _setFast(false);
          } else if (_held) {
            setState(() => _held = false);
            if (widget.play) _c?.play();
          }
        },
        onDoubleTap: () {
          setState(() => _burst++);
          _like(only: true);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Transform.translate(
              offset: _pan,
              child: Transform.scale(
                scale: _zoom,
                origin: _origin,
                child: mediaHero(
                  widget.heroTag,
                  p,
                  AutoVideo(
                    url: m.url,
                    thumb: m.thumb,
                    play: widget.play && !_held,
                    preload: widget.preload,
                    onReady: _onReady,
                    onRelease: _onRelease,
                    // tik video ekranni to'ldiradi, yotiq video kesilmay (kattalashmay) to'liq ko'rinadi
                    portraitCover: true,
                    aspectHint: m.w > 0 && m.h > 0 ? m.w / m.h : 0,
                  ),
                ),
              ),
            ),
            // pastki qorong'i gradient — matn o'qilishi uchun
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x55000000), Colors.transparent, Colors.transparent, Color(0x99000000)],
                    stops: [0, 0.18, 0.62, 1],
                  ),
                ),
              ),
            ),
            HeartBurst(trigger: _burst),
            _MuteFlash(trigger: _muteFlash),
            // 2x tezlik belgisi
            Positioned(
              top: MediaQuery.paddingOf(context).top + 58,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _fast ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: const Center(
                    child: MediaGlass(
                      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '2x',
                            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
                          ),
                          SizedBox(width: 4),
                          Icon(Icons.fast_forward_rounded, color: Colors.white, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // amallar ustuni — yuqoriroqda, har birining ostida soni
            Positioned(
              right: 2,
              bottom: bottom + 64,
              child: AnimatedOpacity(
                opacity: zoomed ? 0 : 1,
                duration: const Duration(milliseconds: 150),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _action(
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        transitionBuilder: (child, a) => ScaleTransition(
                          scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack),
                          child: child,
                        ),
                        child: Glyph3D(
                          p.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                          key: ValueKey(p.liked),
                          size: 30,
                          color: p.liked ? Brand.like : Colors.white,
                        ),
                      ),
                      p.likeCount == null ? null : compactNum(p.likeCount!),
                      _like,
                    ),
                    if (!p.commentsOff)
                      _action(
                        const Glyph3D(Icons.mode_comment_outlined, size: 28, color: Colors.white),
                        compactNum(p.commentCount),
                        () => showComments(context, p).then((_) => setState(() {})),
                      ),
                    if (p.user.followStatus != 'self')
                      _action(
                        Glyph3D(Icons.repeat_rounded, size: 29, color: p.reposted ? const Color(0xFF00E5B0) : Colors.white),
                        p.repostCount > 0 ? compactNum(p.repostCount) : null,
                        () => toggleRepost(context, p, onChanged: () => mounted ? setState(() {}) : null),
                      ),
                    _action(
                      const Glyph3D(Icons.near_me_outlined, size: 28, color: Colors.white),
                      compactNum(p.shareCount),
                      () => showShareSheet(context, p).then((_) => setState(() {})),
                    ),
                    _action(const Glyph3D(Icons.more_horiz_rounded, size: 26, color: Colors.white), null, _more, reserve: false),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 14,
              right: 66,
              bottom: bottom + 9,
              child: AnimatedOpacity(
                opacity: zoomed ? 0 : 1,
                duration: const Duration(milliseconds: 150),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // obuna bo'lganlarimdan kimlar repost qilgan
                    if (p.repostedBy.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: RepostedBy(post: p),
                      ),
                    Row(
                      children: [
                        PostAuthorAvatars(post: p, size: 32, onMedia: true),
                        const SizedBox(width: 8),
                        Flexible(
                          child: GestureDetector(
                            onTap: () => openAuthors(context, p),
                            child: Text(
                              postAuthors(context, p),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 14,
                                shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                              ),
                            ),
                          ),
                        ),
                        if (p.user.verified) const VerifiedBadge(),
                        const SizedBox(width: 8),
                        if (p.user.followStatus == 'none') _FollowChip(post: p, onChanged: () => setState(() {})),
                      ],
                    ),
                    if (p.caption.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      RichCaption(
                        text: p.caption,
                        maxLines: 1,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (widget.play && c != null)
              widget.bottomInset > 0
                  // Reels bo'limida — suzuvchi menyu ustida ingichka chiziq
                  ? Positioned(
                      left: 26,
                      right: 26,
                      bottom: widget.bottomInset + 2,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: _Progress(controller: c),
                      ),
                    )
                  : Positioned(left: 0, right: 0, bottom: 0, child: _Progress(controller: c)),
          ],
        ),
      ),
    );
  }
}

/// Reels'dagi "Obuna bo'lish" — shaffof shisha tugma
class _FollowChip extends StatefulWidget {
  const _FollowChip({required this.post, required this.onChanged});
  final Post post;
  final VoidCallback onChanged;
  @override
  State<_FollowChip> createState() => _FollowChipState();
}

class _FollowChipState extends State<_FollowChip> {
  bool _busy = false;
  @override
  Widget build(BuildContext context) {
    final u = widget.post.user;
    return GestureDetector(
      onTap: _busy
          ? null
          : () async {
              setState(() => _busy = true);
              try {
                final r = await Api.instance.post('/users/${u.username}/follow');
                u.followStatus = '${(r['user'] as Json?)?['followStatus'] ?? 'accepted'}';
                widget.onChanged();
              } catch (_) {
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: Colors.white.withValues(alpha: 0.85), width: 1),
          color: Colors.white.withValues(alpha: 0.08),
        ),
        child: Text(
          context.t('follow'),
          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

/// Ovoz yoqilganda/o'chirilganda markazda qisqa ko'rinadigan belgi
class _MuteFlash extends StatefulWidget {
  const _MuteFlash({required this.trigger});
  final int trigger;
  @override
  State<_MuteFlash> createState() => _MuteFlashState();
}

class _MuteFlashState extends State<_MuteFlash> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
  @override
  void didUpdateWidget(_MuteFlash old) {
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
      child: Center(
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, _) {
            final t = _c.value;
            if (t == 0 || t == 1) return const SizedBox.shrink();
            final o = t < 0.15 ? t / 0.15 : (t > 0.7 ? (1 - t) / 0.3 : 1.0);
            return Opacity(
              opacity: o.clamp(0.0, 1.0),
              child: MediaGlass(
                circle: true,
                padding: const EdgeInsets.all(16),
                child: Icon(globalMuted.value ? Icons.volume_off_rounded : Icons.volume_up_rounded, size: 30),
              ),
            );
          },
        ),
      ),
    );
  }
}
