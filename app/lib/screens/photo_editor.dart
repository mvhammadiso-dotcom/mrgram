import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../ui/gallery.dart';
import '../ui/glass.dart';

/// Rasm muharriri: kesish (nisbat, burish), filtrlar va sozlashlar.
/// Natija — yangi JPEG ([Picked]); hech narsa o'zgarmasa asl fayl qaytadi.
Future<Picked?> editPhoto(BuildContext context, Picked media) =>
    Navigator.of(context, rootNavigator: true).push<Picked>(MaterialPageRoute(builder: (_) => PhotoEditorScreen(media: media)));

// ---------------- rang matritsalari (4x5, ColorFilter.matrix) ----------------

const _identity = <double>[1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0];

/// a ∘ b: avval b, keyin a qo'llanadi
List<double> _mul(List<double> a, List<double> b) {
  final out = List<double>.filled(20, 0);
  for (var r = 0; r < 4; r++) {
    for (var c = 0; c < 5; c++) {
      var v = c == 4 ? a[r * 5 + 4] : 0.0;
      for (var k = 0; k < 4; k++) {
        v += a[r * 5 + k] * b[k * 5 + c];
      }
      out[r * 5 + c] = v;
    }
  }
  return out;
}

List<double> _chain(List<List<double>> ms) => ms.fold(_identity, (acc, m) => _mul(m, acc));

List<double> _lerp(List<double> a, List<double> b, double t) => [for (var i = 0; i < 20; i++) a[i] + (b[i] - a[i]) * t];

List<double> _brightness(double v) => [1, 0, 0, 0, v * 70, 0, 1, 0, 0, v * 70, 0, 0, 1, 0, v * 70, 0, 0, 0, 1, 0];

List<double> _contrast(double v) {
  final k = 1 + v * 0.6;
  final t = 128 * (1 - k);
  return [k, 0, 0, 0, t, 0, k, 0, 0, t, 0, 0, k, 0, t, 0, 0, 0, 1, 0];
}

List<double> _saturation(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final i = 1 - s;
  return [lr * i + s, lg * i, lb * i, 0, 0, lr * i, lg * i + s, lb * i, 0, 0, lr * i, lg * i, lb * i + s, 0, 0, 0, 0, 0, 1, 0];
}

List<double> _warmth(double v) => [1, 0, 0, 0, v * 28, 0, 1, 0, 0, v * 6, 0, 0, 1, 0, -v * 28, 0, 0, 0, 1, 0];

/// Soyalarni ko'tarish (xira, "plyonka" ko'rinishi)
List<double> _fade(double v) {
  final k = 1 - v * 0.25;
  return [k, 0, 0, 0, v * 50, 0, k, 0, 0, v * 50, 0, 0, k, 0, v * 50, 0, 0, 0, 1, 0];
}

List<double> _tint(double r, double g, double b) => [1, 0, 0, 0, r, 0, 1, 0, 0, g, 0, 0, 1, 0, b, 0, 0, 0, 1, 0];

const _sepia = <double>[0.393, 0.769, 0.189, 0, 0, 0.349, 0.686, 0.168, 0, 0, 0.272, 0.534, 0.131, 0, 0, 0, 0, 0, 1, 0];

class _Filter {
  const _Filter(this.key, this.build);
  final String key;
  final List<double> Function() build;
}

final _filters = <_Filter>[
  _Filter('f_original', () => _identity),
  _Filter('f_vivid', () => _chain([_saturation(1.35), _contrast(0.15)])),
  _Filter('f_warm', () => _chain([_warmth(0.55), _saturation(1.1), _brightness(0.03)])),
  _Filter('f_cool', () => _chain([_warmth(-0.5), _tint(0, 4, 8), _saturation(0.95)])),
  _Filter('f_aurora', () => _chain([_tint(-6, 6, 16), _saturation(1.2), _contrast(0.1)])),
  _Filter('f_cinema', () => _chain([_contrast(0.3), _saturation(0.8), _tint(8, 0, -4), _fade(0.15)])),
  _Filter('f_soft', () => _chain([_fade(0.35), _saturation(0.85), _brightness(0.06), _contrast(-0.1)])),
  _Filter('f_retro', () => _chain([_lerp(_identity, _sepia, 0.55), _fade(0.25), _contrast(-0.05)])),
  _Filter('f_mono', () => _saturation(0)),
  _Filter('f_noir', () => _chain([_saturation(0), _contrast(0.55), _brightness(-0.04)])),
];

enum _Tab { filter, adjust, crop }

class _Adjust {
  const _Adjust(this.key, this.icon);
  final String key;
  final IconData icon;
}

const _adjusts = [
  _Adjust('brightness', Icons.wb_sunny_outlined),
  _Adjust('contrast', Icons.contrast_rounded),
  _Adjust('saturation', Icons.water_drop_outlined),
  _Adjust('warmth', Icons.thermostat_rounded),
  _Adjust('fade', Icons.blur_on_rounded),
];

/// Kesish nisbatlari: null — erkin, 0 — asl rasm nisbati
const _ratios = <(String, double?)>[
  ('ratio_free', null),
  ('ratio_original', 0),
  ('1:1', 1),
  ('4:5', 4 / 5),
  ('3:4', 3 / 4),
  ('16:9', 16 / 9),
  ('9:16', 9 / 16),
];

class PhotoEditorScreen extends StatefulWidget {
  const PhotoEditorScreen({super.key, required this.media});
  final Picked media;
  @override
  State<PhotoEditorScreen> createState() => _PhotoEditorScreenState();
}

class _PhotoEditorScreenState extends State<PhotoEditorScreen> {
  ui.Image? _preview;
  ui.Image? _thumb;
  _Tab _tab = _Tab.filter;
  int _filter = 0;
  double _intensity = 1;
  bool _showIntensity = false;
  final Map<String, double> _adj = {for (final a in _adjusts) a.key: 0};
  String _adjKey = 'brightness';
  int _turns = 0;
  Rect _crop = const Rect.fromLTWH(0, 0, 1, 1);
  int _ratio = 0;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bytes = widget.media.bytes;
    final big = await _decode(bytes, 1600);
    final small = await _decode(bytes, 220);
    if (!mounted) return;
    setState(() {
      _preview = big;
      _thumb = small;
    });
  }

  /// Uzun tomoni [maxSide] dan oshmaydigan qilib ochish
  Future<ui.Image> _decode(Uint8List bytes, int maxSide) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (w, h) {
        final s = math.min(1.0, maxSide / math.max(w, h));
        return ui.TargetImageSize(width: math.max(1, (w * s).round()), height: math.max(1, (h * s).round()));
      },
    );
    final frame = await codec.getNextFrame();
    codec.dispose();
    return frame.image;
  }

  @override
  void dispose() {
    _preview?.dispose();
    _thumb?.dispose();
    super.dispose();
  }

  List<double> get _matrix {
    final f = _lerp(_identity, _filters[_filter].build(), _intensity);
    return _chain([
      f,
      _brightness(_adj['brightness']!),
      _contrast(_adj['contrast']!),
      _saturation(1 + _adj['saturation']!),
      _warmth(_adj['warmth']!),
      _fade(math.max(0, _adj['fade']!)),
    ]);
  }

  bool get _changed => _filter != 0 || _adj.values.any((v) => v != 0) || _turns != 0 || _crop != const Rect.fromLTWH(0, 0, 1, 1);

  /// Burilgan rasmning tomonlar nisbati (eni / bo'yi)
  double get _rotAspect {
    final i = _preview;
    if (i == null) return 1;
    return _turns.isOdd ? i.height / i.width : i.width / i.height;
  }

  // ---------------- kesish ----------------

  void _setRatio(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      _ratio = i;
      _fitRatio();
    });
  }

  /// Tanlangan nisbatdagi eng katta markaziy soha
  void _fitRatio() {
    final rn = _normRatio;
    if (rn == null) return;
    double w = 1, h = 1;
    if (rn > 1) {
      h = 1 / rn;
    } else {
      w = rn;
    }
    _crop = Rect.fromLTWH((1 - w) / 2, (1 - h) / 2, w, h);
  }

  void _rotate() {
    HapticFeedback.selectionClick();
    setState(() {
      _turns = (_turns + 3) % 4; // chapga 90°
      // kesish sohasi ham rasm bilan birga buriladi
      final c = _crop;
      _crop = Rect.fromLTWH(c.top, 1 - c.right, c.height, c.width);
      if (_ratios[_ratio].$2 != null) _fitRatio();
    });
  }

  void _resetCrop() {
    setState(() {
      _turns = 0;
      _ratio = 0;
      _crop = const Rect.fromLTWH(0, 0, 1, 1);
    });
  }

  // ---------------- saqlash ----------------

  Future<void> _done() async {
    if (_saving) return;
    if (!_changed) {
      Navigator.pop(context, widget.media);
      return;
    }
    setState(() => _saving = true);
    try {
      final full = await _decode(widget.media.bytes, 3000);
      final rw = _turns.isOdd ? full.height : full.width;
      final rh = _turns.isOdd ? full.width : full.height;
      final w = math.max(1, (_crop.width * rw).round());
      final h = math.max(1, (_crop.height * rh).round());
      final rec = ui.PictureRecorder();
      _PhotoPainter(image: full, turns: _turns, region: _crop, matrix: _matrix).paint(Canvas(rec), Size(w.toDouble(), h.toDouble()));
      final out = await rec.endRecording().toImage(w, h);
      full.dispose();
      final raw = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
      out.dispose();
      if (raw == null) throw StateError('no pixels');
      final jpg = await compute(_encodeJpg, (raw.buffer.asUint8List(), w, h));
      if (!mounted) return;
      Navigator.pop(context, Picked(bytes: jpg, mime: 'image/jpeg', isVideo: false, w: w, h: h));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        toast(context, context.t('error'));
      }
    }
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Padding(
          padding: EdgeInsets.only(top: mq.padding.top, bottom: mq.padding.bottom),
          child: Column(
            children: [
              _topBar(),
              Expanded(
                child: _preview == null ? const Center(child: CircularProgressIndicator(color: Colors.white)) : _canvas(),
              ),
              const SizedBox(height: 8),
              SizedBox(height: 150, child: _panel()),
              _tabs(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() => Padding(
    padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
    child: Row(
      children: [
        _circle(Icons.close_rounded, () => Navigator.pop(context)),
        const Spacer(),
        Text(
          context.t('edit_photo'),
          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
        ),
        const Spacer(),
        GestureDetector(
          onTap: _done,
          child: LiquidPress(
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(19)),
              child: _saving
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                  : Text(
                      context.t('done'),
                      style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700),
                    ),
            ),
          ),
        ),
      ],
    ),
  );

  Widget _circle(IconData icon, VoidCallback onTap, {bool active = false}) => GestureDetector(
    onTap: onTap,
    child: LiquidPress(
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? Colors.white : Colors.white.withValues(alpha: 0.1),
          border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
        ),
        child: Icon(icon, size: 20, color: active ? Colors.black : Colors.white),
      ),
    ),
  );

  Widget _canvas() => LayoutBuilder(
    builder: (context, box) {
      final crop = _tab == _Tab.crop;
      // ko'rsatiladigan soha: kesishda butun rasm, boshqa paytda kesilgan qism
      final aspect = crop ? _rotAspect : _rotAspect * _crop.width / _crop.height;
      final maxW = box.maxWidth - 32, maxH = box.maxHeight - 16;
      var w = maxW, h = maxW / aspect;
      if (h > maxH) {
        h = maxH;
        w = maxH * aspect;
      }
      final painter = _PhotoPainter(image: _preview!, turns: _turns, region: crop ? const Rect.fromLTWH(0, 0, 1, 1) : _crop, matrix: _matrix);
      return Center(
        child: GestureDetector(
          // bosib turilsa — asl rasm (taqqoslash uchun)
          onLongPressStart: crop ? null : (_) => setState(() => _comparing = true),
          onLongPressEnd: crop ? null : (_) => setState(() => _comparing = false),
          child: SizedBox(
            width: w,
            height: h,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _comparing ? _PhotoPainter(image: _preview!, turns: _turns, region: _crop, matrix: _identity) : painter,
                  ),
                ),
                if (crop) _CropOverlay(rect: _crop, size: Size(w, h), ratio: _normRatio, onChanged: (r) => setState(() => _crop = r)),
              ],
            ),
          ),
        ),
      );
    },
  );

  bool _comparing = false;

  /// Tanlangan nisbat normal koordinatalarda (eni/bo'yi), erkin bo'lsa null; "asl" — butun rasm nisbati
  double? get _normRatio {
    final r = _ratios[_ratio].$2;
    if (r == null) return null;
    return r == 0 ? 1 : r / _rotAspect;
  }

  Widget _panel() {
    switch (_tab) {
      case _Tab.filter:
        return Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            AnimatedOpacity(
              opacity: _showIntensity && _filter != 0 ? 1 : 0,
              duration: const Duration(milliseconds: 150),
              child: IgnorePointer(
                ignoring: !(_showIntensity && _filter != 0),
                child: _slider(_intensity, 0, 1, (v) => setState(() => _intensity = v), label: '${(_intensity * 100).round()}'),
              ),
            ),
            SizedBox(
              height: 96,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                itemCount: _filters.length,
                separatorBuilder: (_, _) => const SizedBox(width: 10),
                itemBuilder: (_, i) => _filterTile(i),
              ),
            ),
          ],
        );
      case _Tab.adjust:
        final v = _adj[_adjKey]!;
        return Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _slider(v, -1, 1, (x) => setState(() => _adj[_adjKey] = (x.abs() < 0.04 ? 0 : x)), label: '${(v * 100).round()}', center: true),
            const SizedBox(height: 6),
            SizedBox(
              height: 74,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                children: [
                  for (final a in _adjusts)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: GestureDetector(
                        onTap: () => setState(() => _adjKey = a.key),
                        onDoubleTap: () => setState(() => _adj[a.key] = 0),
                        child: SizedBox(
                          width: 66,
                          child: Column(
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _adjKey == a.key ? Colors.white : Colors.white.withValues(alpha: 0.08),
                                  border: Border.all(color: _adj[a.key] != 0 ? const Color(0xFF00E5B0) : Colors.white24, width: 1.5),
                                ),
                                child: Icon(a.icon, size: 22, color: _adjKey == a.key ? Colors.black : Colors.white),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                context.t(a.key),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: _adjKey == a.key ? Colors.white : Colors.white60, fontSize: 11.5, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      case _Tab.crop:
        return Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [_circle(Icons.rotate_90_degrees_ccw_rounded, _rotate), const SizedBox(width: 14), _circle(Icons.restart_alt_rounded, _resetCrop)],
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                itemCount: _ratios.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) {
                  final sel = _ratio == i;
                  final label = _ratios[i].$1;
                  return GestureDetector(
                    onTap: () => _setRatio(i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: sel ? Colors.white : Colors.white.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(19)),
                      child: Text(
                        label.contains(':') ? label : context.t(label),
                        style: TextStyle(color: sel ? Colors.black : Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 10),
          ],
        );
    }
  }

  Widget _filterTile(int i) {
    final sel = _filter == i;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          if (sel) {
            _showIntensity = !_showIntensity;
          } else {
            _filter = i;
            _intensity = 1;
            _showIntensity = false;
          }
        });
      },
      child: SizedBox(
        width: 66,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 66,
              height: 70,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: sel ? Colors.white : Colors.transparent, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: _thumb == null
                    ? const ColoredBox(color: Color(0xFF1C1C1E))
                    : CustomPaint(
                        painter: _PhotoPainter(image: _thumb!, turns: _turns, region: _crop, matrix: _filters[i].build(), cover: true),
                      ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              context.t(_filters[i].key),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: sel ? Colors.white : Colors.white60, fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }

  Widget _slider(double v, double min, double max, ValueChanged<double> onChanged, {required String label, bool center = false}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    child: Row(
      children: [
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
              overlayColor: Colors.white24,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
            ),
            child: Slider(value: v.clamp(min, max), min: min, max: max, onChanged: onChanged),
          ),
        ),
        SizedBox(
          width: 40,
          child: Text(
            label,
            textAlign: TextAlign.right,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  Widget _tabs() => Padding(
    padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
    child: Row(
      children: [
        for (final (t, key) in [(_Tab.filter, 'filters'), (_Tab.adjust, 'adjust'), (_Tab.crop, 'crop')])
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _tab = t);
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  context.t(key),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _tab == t ? Colors.white : Colors.white54, fontWeight: _tab == t ? FontWeight.w800 : FontWeight.w600, fontSize: 14.5),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// JPEG'ga aylantirish (alohida isolate'da)
Uint8List _encodeJpg((Uint8List, int, int) a) {
  final (rgba, w, h) = a;
  final image = img.Image.fromBytes(width: w, height: h, bytes: rgba.buffer, numChannels: 4, order: img.ChannelOrder.rgba);
  return img.encodeJpg(image, quality: 92);
}

/// Rasmni burish, kesish va rang matritsasi bilan chizish. Ko'rinish ham, saqlash ham shu orqali.
class _PhotoPainter extends CustomPainter {
  _PhotoPainter({required this.image, required this.turns, required this.region, required this.matrix, this.cover = false});
  final ui.Image image;
  final int turns;

  /// burilgan rasmdagi normal (0..1) soha
  final Rect region;
  final List<double> matrix;

  /// true — soha o'lchamga "cover" bo'yicha joylanadi (kichik namunalar uchun)
  final bool cover;

  @override
  void paint(Canvas canvas, Size size) {
    final rw = (turns.isOdd ? image.height : image.width).toDouble();
    final rh = (turns.isOdd ? image.width : image.height).toDouble();
    final src = Rect.fromLTWH(region.left * rw, region.top * rh, region.width * rw, region.height * rh);
    final sx = size.width / src.width, sy = size.height / src.height;
    final s = cover ? math.max(sx, sy) : sx;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(s, cover ? s : sy);
    canvas.translate(-src.center.dx, -src.center.dy);
    // burilgan rasm (0,0)-(rw,rh) ga
    canvas.translate(rw / 2, rh / 2);
    canvas.rotate(turns * math.pi / 2);
    canvas.translate(-image.width / 2, -image.height / 2);
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()
        ..filterQuality = FilterQuality.high
        ..colorFilter = ColorFilter.matrix(matrix),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PhotoPainter old) =>
      old.image != image || old.turns != turns || old.region != region || !listEquals(old.matrix, matrix) || old.cover != cover;
}

/// Kesish ramkasi: ichidan surish, burchaklardan o'lchamini o'zgartirish
class _CropOverlay extends StatefulWidget {
  const _CropOverlay({required this.rect, required this.size, required this.ratio, required this.onChanged});
  final Rect rect;
  final Size size;
  final double? ratio;
  final ValueChanged<Rect> onChanged;
  @override
  State<_CropOverlay> createState() => _CropOverlayState();
}

class _CropOverlayState extends State<_CropOverlay> {
  // 0..3 — burchak (chap-yuqori, o'ng-yuqori, o'ng-past, chap-past), 4 — surish, null — yo'q
  int? _handle;
  Rect _start = Rect.zero;
  Offset _delta = Offset.zero;
  static const _min = 0.12;

  Offset _corner(Rect r, int i) => [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft][i];

  void _begin(Offset p) {
    final s = widget.size;
    final r = widget.rect;
    _start = r;
    _delta = Offset.zero;
    _handle = null;
    for (var i = 0; i < 4; i++) {
      final c = _corner(r, i);
      if ((Offset(c.dx * s.width, c.dy * s.height) - p).distance < 34) {
        _handle = i;
        return;
      }
    }
    if (Rect.fromLTRB(r.left * s.width, r.top * s.height, r.right * s.width, r.bottom * s.height).contains(p)) _handle = 4;
  }

  void _update(Offset d) {
    final h = _handle;
    if (h == null) return;
    final s = widget.size;
    _delta += Offset(d.dx / s.width, d.dy / s.height);
    final r0 = _start;
    Rect r;
    if (h == 4) {
      final dx = _delta.dx.clamp(-r0.left, 1 - r0.right);
      final dy = _delta.dy.clamp(-r0.top, 1 - r0.bottom);
      r = r0.shift(Offset(dx, dy));
    } else {
      final anchor = _corner(r0, (h + 2) % 4);
      final moved = _corner(r0, h) + _delta;
      final px = moved.dx.clamp(0.0, 1.0), py = moved.dy.clamp(0.0, 1.0);
      final sxDir = px >= anchor.dx ? 1 : -1;
      final syDir = py >= anchor.dy ? 1 : -1;
      // burchak langar tomonidan o'tib ketmasin
      final wantX = h == 1 || h == 2 ? 1 : -1;
      final wantY = h == 2 || h == 3 ? 1 : -1;
      var w = sxDir == wantX ? (px - anchor.dx).abs() : 0.0;
      var hh = syDir == wantY ? (py - anchor.dy).abs() : 0.0;
      w = math.max(w, _min);
      hh = math.max(hh, _min);
      final ratio = widget.ratio;
      if (ratio != null) {
        if (w / hh > ratio) {
          w = hh * ratio;
        } else {
          hh = w / ratio;
        }
      }
      // chegaradan chiqmasin
      final maxW = wantX > 0 ? 1 - anchor.dx : anchor.dx;
      final maxH = wantY > 0 ? 1 - anchor.dy : anchor.dy;
      if (w > maxW) {
        w = maxW;
        if (ratio != null) hh = w / ratio;
      }
      if (hh > maxH) {
        hh = maxH;
        if (ratio != null) w = hh * ratio;
      }
      final left = wantX > 0 ? anchor.dx : anchor.dx - w;
      final top = wantY > 0 ? anchor.dy : anchor.dy - hh;
      r = Rect.fromLTWH(left, top, w, hh);
    }
    widget.onChanged(r);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onPanStart: (d) => _begin(d.localPosition),
    onPanUpdate: (d) => _update(d.delta),
    onPanEnd: (_) => _handle = null,
    child: CustomPaint(painter: _CropPainter(widget.rect)),
  );
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.rect);
  final Rect rect;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTRB(rect.left * size.width, rect.top * size.height, rect.right * size.width, rect.bottom * size.height);
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(r);
    canvas.drawPath(outside, Paint()..color = Colors.black.withValues(alpha: 0.55));
    final line = Paint()
      ..color = Colors.white.withValues(alpha: 0.45)
      ..strokeWidth = 0.8;
    for (var i = 1; i < 3; i++) {
      final x = r.left + r.width * i / 3, y = r.top + r.height * i / 3;
      canvas.drawLine(Offset(x, r.top), Offset(x, r.bottom), line);
      canvas.drawLine(Offset(r.left, y), Offset(r.right, y), line);
    }
    canvas.drawRect(
      r,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    final corner = Paint()
      ..color = Colors.white
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const l = 18.0;
    for (final (c, dx, dy) in [(r.topLeft, 1, 1), (r.topRight, -1, 1), (r.bottomRight, -1, -1), (r.bottomLeft, 1, -1)]) {
      canvas.drawLine(c, c + Offset(l * dx, 0), corner);
      canvas.drawLine(c, c + Offset(0, l * dy), corner);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.rect != rect;
}
