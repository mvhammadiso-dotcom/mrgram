import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import 'common.dart';
import 'glass.dart';

/// Lentadagi rasm bosilganda: butun ekranda kattalashib ochiladi.
/// Ikki barmoq bilan yaqinlashtirish, ikki marta bosib kattalashtirish,
/// pastga surib yopish. Bir nechta rasm bo'lsa — yon tomonga suriladi.
Future<int?> openMediaViewer(BuildContext context, Post post, {int initial = 0, String? heroTag}) {
  return Navigator.of(context, rootNavigator: true).push<int>(
    PageRouteBuilder<int>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => MediaViewer(post: post, initial: initial, heroTag: heroTag),
      transitionsBuilder: (_, a, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: child,
      ),
    ),
  );
}

class MediaViewer extends StatefulWidget {
  const MediaViewer({super.key, required this.post, this.initial = 0, this.heroTag});
  final Post post;
  final int initial;
  final String? heroTag;
  @override
  State<MediaViewer> createState() => _MediaViewerState();
}

class _MediaViewerState extends State<MediaViewer> with SingleTickerProviderStateMixin {
  late final PageController _pages = PageController(initialPage: widget.initial);
  late int _page = widget.initial;
  final _zoom = <int, TransformationController>{};
  bool _zoomed = false;
  bool _chrome = true;
  double _drag = 0;
  Offset _tapAt = Offset.zero;
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 200))
    ..addListener(() => setState(() => _drag = _dragFrom * (1 - Curves.easeOut.transform(_back.value))));
  double _dragFrom = 0;

  List<MediaItem> get _media => widget.post.media;

  TransformationController _ctrl(int i) => _zoom.putIfAbsent(i, () {
    final c = TransformationController();
    c.addListener(() {
      if (i != _page) return;
      final z = c.value.getMaxScaleOnAxis() > 1.01;
      if (z != _zoomed) setState(() => _zoomed = z);
    });
    return c;
  });

  @override
  void dispose() {
    for (final c in _zoom.values) {
      c.dispose();
    }
    _pages.dispose();
    _back.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop(_page);

  void _toggleZoom(int i) {
    final c = _ctrl(i);
    if (c.value.getMaxScaleOnAxis() > 1.01) {
      c.value = Matrix4.identity();
    } else {
      const s = 2.5;
      final p = _tapAt;
      c.value = Matrix4.identity()
        ..translateByDouble(-p.dx * (s - 1), -p.dy * (s - 1), 0, 1)
        ..scaleByDouble(s, s, 1, 1);
    }
  }

  double _ratio(MediaItem m) => (m.w > 0 && m.h > 0) ? m.w / m.h : m.aspect;

  Widget _item(int i) {
    final m = _media[i];
    Widget box = AspectRatio(
      aspectRatio: _ratio(m),
      child: m.isVideo ? AutoVideo(url: m.url, thumb: m.thumb, play: i == _page, cover: false, aspectHint: _ratio(m)) : NetImage(m.url, fit: BoxFit.cover),
    );
    if (widget.heroTag != null && i == widget.initial) box = Hero(tag: widget.heroTag!, child: box);
    final content = Center(child: box);
    if (m.isVideo) {
      return GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => globalMuted.value = !globalMuted.value, child: content);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _chrome = !_chrome),
      onDoubleTapDown: (d) => _tapAt = d.localPosition,
      onDoubleTap: () => _toggleZoom(i),
      child: InteractiveViewer(
        transformationController: _ctrl(i),
        minScale: 1,
        maxScale: 5,
        panEnabled: _zoomed,
        child: SizedBox.expand(child: content),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    final fade = (1 - (_drag.abs() / (h * 0.5))).clamp(0.0, 1.0);
    final pad = MediaQuery.paddingOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: Colors.black.withValues(alpha: fade)),
            ),
            Positioned.fill(
              child: GestureDetector(
                // pastga (yoki yuqoriga) surib yopish — faqat kattalashtirilmagan holatda
                onVerticalDragStart: _zoomed ? null : (_) => _back.stop(),
                onVerticalDragUpdate: _zoomed ? null : (d) => setState(() => _drag += d.delta.dy),
                onVerticalDragEnd: _zoomed
                    ? null
                    : (d) {
                        final v = d.velocity.pixelsPerSecond.dy;
                        if (_drag.abs() > 110 || v.abs() > 800) {
                          _close();
                        } else {
                          _dragFrom = _drag;
                          _back.forward(from: 0);
                        }
                      },
                child: Transform.translate(
                  offset: Offset(0, _drag),
                  child: PageView.builder(
                    controller: _pages,
                    physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
                    itemCount: _media.length,
                    onPageChanged: (i) => setState(() {
                      _page = i;
                      _zoomed = false;
                    }),
                    itemBuilder: (_, i) => _item(i),
                  ),
                ),
              ),
            ),
            // yuqori panel: yopish va sahifa raqami
            AnimatedOpacity(
              opacity: _chrome && _drag == 0 ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: Padding(
                padding: EdgeInsets.fromLTRB(12, pad.top + 8, 12, 0),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: _close,
                      child: const MediaGlass(
                        circle: true,
                        padding: EdgeInsets.all(8),
                        child: Icon(Icons.close_rounded, size: 22, color: Colors.white),
                      ),
                    ),
                    const Spacer(),
                    if (_media.length > 1)
                      MediaGlass(
                        radius: 14,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        child: Text(
                          '${_page + 1}/${_media.length}',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (_media.length > 1)
              Positioned(
                left: 0,
                right: 0,
                bottom: pad.bottom + 18,
                child: AnimatedOpacity(
                  opacity: _chrome && _drag == 0 ? 1 : 0,
                  duration: const Duration(milliseconds: 160),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < _media.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          width: i == _page ? 14 : 6,
                          height: 6,
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(3), color: i == _page ? Colors.white : Colors.white38),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
