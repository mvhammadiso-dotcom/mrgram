import 'dart:async';
import 'dart:io' show File;
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:record/record.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/media_cache.dart';
import '../core/permissions.dart';
import 'chat_theme.dart';
import 'gallery.dart';
import 'glass.dart';

// =====================================================================
// Galereyaga saqlash (faqat doimiy rasm/video)
// =====================================================================

Future<void> saveToGallery(BuildContext context, String url, {required bool video}) async {
  final full = Api.instance.media(url);
  if (kIsWeb) {
    await launchUrl(Uri.parse(full), webOnlyWindowName: '_blank');
    return;
  }
  try {
    final perm = await PhotoManager.requestPermissionExtend();
    if (!perm.hasAccess) throw Exception('perm');
    final r = await http.get(Uri.parse(full));
    if (r.statusCode != 200) throw Exception('http');
    final name = 'mrgram_${DateTime.now().millisecondsSinceEpoch}';
    if (video) {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/$name.mp4');
      await f.writeAsBytes(r.bodyBytes);
      await PhotoManager.editor.saveVideo(f, title: '$name.mp4');
      unawaited(f.delete().catchError((_) => f));
    } else {
      await PhotoManager.editor.saveImage(r.bodyBytes, filename: '$name.jpg');
    }
    if (context.mounted) toast(context, context.t('saved_to_gallery'));
  } catch (_) {
    if (context.mounted) toast(context, context.t('error'));
  }
}

// =====================================================================
// Kamera: bir marta bosish — rasm, bosib turish — video. So'ng ko'rish rejimi tanlanadi.
// =====================================================================

/// Chatga yuboriladigan rasm/video va ko'rish rejimi (0 — doimiy, 1/2/5 — shuncha marta)
class ChatCapture {
  ChatCapture(this.media, this.viewLimit, {this.localPath});
  final Picked media;
  final int viewLimit;

  /// oldindan ko'rish uchun (webda blob manzil)
  final String? localPath;
}

Future<ChatCapture?> openChatCamera(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push<ChatCapture>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ChatCameraScreen()));
}

/// Galereyadan tanlangan rasm/video uchun ham — yuborishdan oldin ko'rish rejimi tanlanadi
Future<ChatCapture?> pickChatMedia(BuildContext context) async {
  final x = await ImagePicker().pickMedia();
  if (x == null || !context.mounted) return null;
  final p = await pickedFromXFile(x);
  if (!context.mounted) return null;
  return Navigator.of(context, rootNavigator: true).push<ChatCapture>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => ChatMediaPreview(media: p, localPath: x.path),
    ),
  );
}

class ChatCameraScreen extends StatefulWidget {
  const ChatCameraScreen({super.key});
  @override
  State<ChatCameraScreen> createState() => _ChatCameraScreenState();
}

class _ChatCameraScreenState extends State<ChatCameraScreen> with WidgetsBindingObserver {
  static const _maxSec = 60;
  List<CameraDescription> _cams = [];
  int _camIndex = 0;
  CameraController? _cam;
  bool _failed = false;
  bool _busy = false;
  bool _recording = false;
  bool _flash = false;
  DateTime? _recStart;
  Timer? _timer;
  double _progress = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _cam?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // "inactive" ruxsat oynasi chiqqanda ham bo'ladi — kamera faqat ilova fonga ketganda yopiladi
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _bg = true;
      final c = _cam;
      _cam = null;
      c?.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed) {
      _bg = false;
      if (_cam == null && !_denied) _open();
    }
  }

  /// Kamera bir vaqtda faqat bir marta ochiladi (ruxsat oynalaridan qaytganda ham)
  Future<void>? _opening;
  bool _bg = false;
  bool _denied = false;

  Future<void> _open() {
    if (_cam != null) return Future.value();
    return _opening ??= _openCamera().whenComplete(() => _opening = null);
  }

  Future<void> _openCamera() async {
    if (!await Permissions.request(AppPermission.camera, openSettingsIfDenied: true)) {
      if (mounted) {
        setState(() {
          _denied = true;
          _failed = true;
        });
      }
      return;
    }
    // mikrofon ruxsati kamera ochilishidan oldin so'raladi: aks holda oyna chiqib, ochilish buziladi
    final audio = await Permissions.request(AppPermission.microphone);
    if (!mounted) return;
    for (var attempt = 0; attempt < 2; attempt++) {
      CameraController? c;
      try {
        if (_cams.isEmpty) _cams = await availableCameras();
        if (_cams.isEmpty) break;
        c = CameraController(_cams[_camIndex % _cams.length], ResolutionPreset.high, enableAudio: audio);
        await c.initialize();
        if (!mounted || _bg) {
          await c.dispose();
          return;
        }
        setState(() {
          _cam = c;
          _failed = false;
          _denied = false;
        });
        return;
      } on CameraException catch (e) {
        await c?.dispose();
        if (e.code == 'CameraAccessDenied' || e.code == 'CameraAccessDeniedWithoutPrompt') {
          if (mounted) {
            setState(() {
              _denied = true;
              _failed = true;
            });
          }
          return;
        }
      } catch (_) {
        await c?.dispose();
      }
      // kamera hali bo'shamagan bo'lishi mumkin — biroz kutib qayta urinish
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
    }
    if (mounted) setState(() => _failed = true);
  }

  Future<void> _retry() async {
    setState(() {
      _failed = false;
      _denied = false;
    });
    await _open();
  }

  Future<void> _flip() async {
    if (_cams.length < 2 || _recording || _busy) return;
    _camIndex++;
    final c = _cam;
    setState(() => _cam = null);
    await c?.dispose();
    await _open();
  }

  Future<void> _photo() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || _busy || _recording) return;
    setState(() => _busy = true);
    try {
      try {
        await c.setFlashMode(_flash ? FlashMode.always : FlashMode.off);
      } catch (_) {}
      final x = await c.takePicture();
      HapticFeedback.lightImpact();
      await _preview(x);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startVideo() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || _busy || _recording) return;
    try {
      try {
        await c.setFlashMode(_flash ? FlashMode.torch : FlashMode.off);
      } catch (_) {}
      await c.startVideoRecording();
      HapticFeedback.mediumImpact();
      setState(() {
        _recording = true;
        _recStart = DateTime.now();
        _progress = 0;
      });
      _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        final s = DateTime.now().difference(_recStart!).inMilliseconds / 1000;
        if (s >= _maxSec) {
          _stopVideo();
        } else if (mounted) {
          setState(() => _progress = s / _maxSec);
        }
      });
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _stopVideo() async {
    _timer?.cancel();
    _timer = null;
    final c = _cam;
    if (c == null || !_recording) return;
    final secs = DateTime.now().difference(_recStart ?? DateTime.now()).inSeconds;
    setState(() {
      _recording = false;
      _busy = true;
    });
    try {
      final x = await c.stopVideoRecording();
      try {
        await c.setFlashMode(FlashMode.off);
      } catch (_) {}
      await _preview(x, video: true, secs: secs);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _preview(XFile x, {bool video = false, int secs = 0}) async {
    final p = await pickedFromXFile(x);
    final media = video ? Picked(bytes: p.bytes, mime: p.mime.startsWith('video/') ? p.mime : 'video/mp4', isVideo: true, durationSec: secs, path: p.path) : p;
    if (!mounted) return;
    final r = await Navigator.of(context).push<ChatCapture>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ChatMediaPreview(media: media, localPath: x.path),
      ),
    );
    if (r != null && mounted) Navigator.of(context).pop(r);
  }

  Future<void> _gallery() async {
    if (_recording || _busy) return;
    final r = await pickChatMedia(context);
    if (r != null && mounted) Navigator.of(context).pop(r);
  }

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (c != null && c.value.isInitialized)
            LayoutBuilder(
              builder: (context, box) {
                // ekranni to'liq qoplaydi (cover), cho'zilmaydi
                final portrait = 1 / c.value.aspectRatio;
                final screen = box.maxWidth / box.maxHeight;
                final scale = screen > portrait ? screen / portrait : portrait / screen;
                return ClipRect(
                  child: Transform.scale(
                    scale: scale,
                    child: Center(child: CameraPreview(c)),
                  ),
                );
              },
            )
          else if (_failed)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      context.t('camera_unavailable'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 16),
                    GestureDetector(
                      onTap: _retry,
                      child: Glass(
                        radius: 20,
                        blur: 12,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        child: Text(
                          context.t('retry'),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            const Center(child: CircularProgressIndicator(color: Colors.white54, strokeWidth: 2)),
          // yuqori: yopish, chiroq
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Row(
                  children: [
                    _round(Icons.close_rounded, () => Navigator.pop(context)),
                    const Spacer(),
                    if (_recording)
                      Glass(
                        radius: 16,
                        blur: 12,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.circle, color: Color(0xFFFF3B30), size: 10),
                            const SizedBox(width: 6),
                            Text(
                              _fmtSec((_progress * _maxSec).floor()),
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
                            ),
                          ],
                        ),
                      ),
                    const Spacer(),
                    _round(_flash ? Icons.flash_on_rounded : Icons.flash_off_rounded, () => setState(() => _flash = !_flash)),
                  ],
                ),
              ),
            ),
          ),
          // pastki: galereya, tugma, kamerani almashtirish
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_recording)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Text(
                          context.t('tap_photo_hold_video'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            shadows: [Shadow(color: Colors.black54, offset: Offset(0, 1))],
                          ),
                        ),
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _round(Icons.photo_library_rounded, _gallery),
                        GestureDetector(
                          onTap: _photo,
                          onLongPressStart: (_) => _startVideo(),
                          onLongPressEnd: (_) => _stopVideo(),
                          onLongPressCancel: _stopVideo,
                          child: SizedBox(
                            width: 86,
                            height: 86,
                            child: CustomPaint(
                              painter: _ShutterPainter(progress: _progress, recording: _recording),
                              child: Center(
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  width: _recording ? 34 : 66,
                                  height: _recording ? 34 : 66,
                                  decoration: BoxDecoration(
                                    color: _recording ? const Color(0xFFFF3B30) : Colors.white,
                                    borderRadius: BorderRadius.circular(_recording ? 9 : 33),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        _round(Icons.flip_camera_android_rounded, _flip),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_busy)
            const ColoredBox(
              color: Color(0x33000000),
              child: Center(child: CircularProgressIndicator(color: Colors.white)),
            ),
        ],
      ),
    );
  }

  Widget _round(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Glass(
      radius: 24,
      blur: 12,
      child: SizedBox(width: 48, height: 48, child: Icon(icon, color: Colors.white, size: 24)),
    ),
  );
}

String _fmtSec(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

class _ShutterPainter extends CustomPainter {
  _ShutterPainter({required this.progress, required this.recording});
  final double progress;
  final bool recording;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 3;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..color = Colors.white.withValues(alpha: 0.85),
    );
    if (recording && progress > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round
          ..shader = const SweepGradient(colors: [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF), Color(0xFF00E5B0)])
              .createShader(Rect.fromCircle(center: c, radius: r)),
      );
    }
  }

  @override
  bool shouldRepaint(_ShutterPainter o) => o.progress != progress || o.recording != recording;
}

/// Yuborishdan oldin: rasm/video o'z shaklida va ko'rish rejimi (1, 2, 5 marta yoki doimiy)
class ChatMediaPreview extends StatefulWidget {
  const ChatMediaPreview({super.key, required this.media, this.localPath});
  final Picked media;
  final String? localPath;
  @override
  State<ChatMediaPreview> createState() => _ChatMediaPreviewState();
}

class _ChatMediaPreviewState extends State<ChatMediaPreview> {
  int _limit = 0; // doimiy — standart
  VideoPlayerController? _v;

  @override
  void initState() {
    super.initState();
    final path = widget.localPath ?? widget.media.path;
    if (widget.media.isVideo && path != null && path.isNotEmpty) {
      final c = kIsWeb ? VideoPlayerController.networkUrl(Uri.parse(path)) : VideoPlayerController.file(File(path));
      _v = c;
      c
          .initialize()
          .then((_) {
            if (!mounted) return;
            c
              ..setLooping(true)
              ..play();
            setState(() {});
          })
          .catchError((_) {});
    }
  }

  @override
  void dispose() {
    _v?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.media;
    final v = _v;
    Widget body;
    if (!m.isVideo) {
      body = Image.memory(m.bytes, fit: BoxFit.contain);
    } else if (v != null && v.value.isInitialized) {
      body = AspectRatio(aspectRatio: v.value.aspectRatio, child: VideoPlayer(v));
    } else {
      body = const Icon(Icons.videocam_rounded, color: Colors.white38, size: 64);
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: body),
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Glass(
                    radius: 24,
                    blur: 12,
                    child: const SizedBox(width: 48, height: 48, child: Icon(Icons.close_rounded, color: Colors.white)),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      context.t('vm_$_limit'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        shadows: [Shadow(color: Colors.black87, offset: Offset(0, 1))],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Glass(
                            radius: 26,
                            blur: 16,
                            padding: const EdgeInsets.all(4),
                            child: Row(
                              children: [
                                for (final n in const [1, 2, 5, 0])
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () {
                                        HapticFeedback.selectionClick();
                                        setState(() => _limit = n);
                                      },
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 180),
                                        height: 42,
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(21),
                                          color: _limit == n ? Colors.white : Colors.transparent,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (n > 0) ViewOnceIcon(count: n, size: 18, color: _limit == n ? Colors.black : Colors.white),
                                            if (n == 0) Icon(Icons.all_inclusive_rounded, size: 18, color: _limit == n ? Colors.black : Colors.white),
                                            const SizedBox(width: 4),
                                            Flexible(
                                              child: Text(
                                                n == 0 ? context.t('view_keep') : context.t('view_n', {'n': '$n'}),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(color: _limit == n ? Colors.black : Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        GestureDetector(
                          onTap: () => Navigator.pop(context, ChatCapture(widget.media, _limit, localPath: widget.localPath)),
                          child: Container(
                            width: 54,
                            height: 54,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF)],
                              ),
                            ),
                            child: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 28),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Bir marta ko'rish" belgisi: uzuq doira ichida raqam
class ViewOnceIcon extends StatelessWidget {
  const ViewOnceIcon({super.key, required this.count, this.size = 20, this.color});
  final int count;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final c = color ?? context.fg;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _DashedRing(c),
        child: Center(
          child: Text(
            '$count',
            style: TextStyle(color: c, fontSize: size * 0.55, fontWeight: FontWeight.w800, height: 1),
          ),
        ),
      ),
    );
  }
}

class _DashedRing extends CustomPainter {
  _DashedRing(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.09
      ..strokeCap = StrokeCap.round
      ..color = color;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - p.strokeWidth);
    const n = 8;
    for (var i = 0; i < n; i++) {
      canvas.drawArc(rect, i * 2 * math.pi / n, 2 * math.pi / n * 0.62, false, p);
    }
  }

  @override
  bool shouldRepaint(_DashedRing o) => o.color != color;
}

// =====================================================================
// Ovozli xabar: yozish
// =====================================================================

class VoiceResult {
  VoiceResult(this.bytes, this.mime, this.durMs, this.wave);
  final Uint8List bytes;
  final String mime;
  final int durMs;
  final List<int> wave;
}

/// Mikrofondan yozish: ovoz balandligi ustunlari (to'lqin) bilan
class VoiceRecorder {
  final AudioRecorder _rec = AudioRecorder();
  StreamSubscription<Amplitude>? _amp;
  final levels = ValueNotifier<List<double>>(const []);
  final elapsed = ValueNotifier<Duration>(Duration.zero);
  DateTime? _start;
  Timer? _tick;
  String _mime = 'audio/mp4';
  bool get active => _start != null;

  Future<bool> start() async {
    if (active) return true;
    if (!await Permissions.request(AppPermission.microphone, openSettingsIfDenied: true)) return false;
    if (!await _rec.hasPermission()) return false;
    String path = '';
    RecordConfig config;
    if (kIsWeb) {
      final opus = await _rec.isEncoderSupported(AudioEncoder.opus);
      config = RecordConfig(encoder: opus ? AudioEncoder.opus : AudioEncoder.wav, numChannels: 1);
      _mime = opus ? 'audio/webm' : 'audio/wav';
    } else {
      final dir = await getTemporaryDirectory();
      path = '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
      config = const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 44100, numChannels: 1);
      _mime = 'audio/mp4';
    }
    await _rec.start(config, path: path);
    _start = DateTime.now();
    levels.value = const [];
    elapsed.value = Duration.zero;
    _amp = _rec.onAmplitudeChanged(const Duration(milliseconds: 90)).listen((a) {
      final v = ((a.current + 50) / 50).clamp(0.04, 1.0);
      final l = [...levels.value, v];
      levels.value = l.length > 400 ? l.sublist(l.length - 400) : l;
    });
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final s = _start;
      if (s != null) elapsed.value = DateTime.now().difference(s);
    });
    HapticFeedback.mediumImpact();
    return true;
  }

  Future<VoiceResult?> stop() async {
    final s = _start;
    if (s == null) return null;
    final dur = DateTime.now().difference(s).inMilliseconds;
    _cleanup();
    final path = await _rec.stop();
    if (path == null || dur < 600) return null; // juda qisqa — tasodifiy bosish
    final bytes = await XFile(path).readAsBytes();
    if (!kIsWeb) unawaited(File(path).delete().then((_) {}, onError: (_) {}));
    return VoiceResult(bytes, _mime, dur, _downsample(levels.value, 40));
  }

  Future<void> cancel() async {
    if (_start == null) return;
    _cleanup();
    await _rec.cancel();
  }

  void _cleanup() {
    _start = null;
    _tick?.cancel();
    _amp?.cancel();
    _amp = null;
  }

  Future<void> dispose() async {
    await cancel();
    await _rec.dispose();
  }

  static List<int> _downsample(List<double> v, int n) {
    if (v.isEmpty) return List.filled(n, 8);
    return List.generate(n, (i) {
      final a = (i * v.length / n).floor(), b = math.max(a + 1, ((i + 1) * v.length / n).floor());
      var m = 0.0;
      for (var k = a; k < b && k < v.length; k++) {
        m = math.max(m, v[k]);
      }
      return (m * 100).round().clamp(4, 100);
    });
  }
}

/// Yozish paytidagi panel: qizil nuqta, vaqt, jonli to'lqin, bekor qilish / yuborish
class VoiceRecordingBar extends StatelessWidget {
  const VoiceRecordingBar({super.key, required this.recorder, required this.locked, required this.onCancel, required this.onSend, this.dragDx = 0});
  final VoiceRecorder recorder;
  final bool locked;
  final double dragDx;
  final VoidCallback onCancel;
  final VoidCallback onSend;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          if (locked)
            IconButton(
              onPressed: onCancel,
              icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFFF3B30)),
            )
          else
            const SizedBox(width: 14),
          const _BlinkDot(),
          const SizedBox(width: 8),
          ValueListenableBuilder<Duration>(
            valueListenable: recorder.elapsed,
            builder: (_, d, _) => Text(
              _fmtSec(d.inSeconds),
              style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: locked
                ? ValueListenableBuilder<List<double>>(
                    valueListenable: recorder.levels,
                    builder: (_, l, _) => CustomPaint(size: const Size(double.infinity, 30), painter: _LiveWave(l, context.fg)),
                  )
                : Opacity(
                    opacity: (1 - (-dragDx / 110)).clamp(0.25, 1.0),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.chevron_left_rounded, color: context.fgMuted, size: 20),
                        Flexible(
                          child: Text(
                            context.t('voice_slide_cancel'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: context.fgMuted, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          if (locked)
            GestureDetector(
              onTap: onSend,
              child: Container(
                margin: const EdgeInsets.all(4),
                width: 40,
                height: 40,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [Color(0xFF00B8FF), Color(0xFF8A3DFF)]),
                ),
                child: const Icon(Icons.arrow_upward_rounded, color: Colors.white, size: 22),
              ),
            )
          else
            const SizedBox(width: 48),
        ],
      ),
    );
  }
}

class _BlinkDot extends StatefulWidget {
  const _BlinkDot();
  @override
  State<_BlinkDot> createState() => _BlinkDotState();
}

class _BlinkDotState extends State<_BlinkDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..repeat(reverse: true);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: Tween<double>(begin: 0.25, end: 1).animate(_c),
    child: const Icon(Icons.circle, color: Color(0xFFFF3B30), size: 11),
  );
}

class _LiveWave extends CustomPainter {
  _LiveWave(this.levels, this.color);
  final List<double> levels;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    const bar = 3.0, gap = 2.0;
    final n = (size.width / (bar + gap)).floor();
    final p = Paint()
      ..color = color.withValues(alpha: 0.8)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = bar;
    final from = math.max(0, levels.length - n);
    for (var i = 0; i < n; i++) {
      final k = from + i;
      final v = k < levels.length ? levels[k] : 0.05;
      final h = math.max(3.0, v * size.height);
      final x = i * (bar + gap) + bar / 2;
      canvas.drawLine(Offset(x, size.height / 2 - h / 2), Offset(x, size.height / 2 + h / 2), p);
    }
  }

  @override
  bool shouldRepaint(_LiveWave o) => true;
}

// =====================================================================
// Ovozli xabar: tinglash
// =====================================================================

class VoiceBubble extends StatefulWidget {
  const VoiceBubble({super.key, required this.url, required this.durMs, required this.wave, required this.mine});
  final String url;
  final int durMs;
  final List<int> wave;
  final bool mine;
  @override
  State<VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<VoiceBubble> {
  /// bir vaqtda faqat bitta ovozli xabar o'ynaydi
  static _VoiceBubbleState? _current;
  VideoPlayerController? _c;
  bool _loading = false;
  double _speed = 1;

  @override
  void dispose() {
    if (_current == this) _current = null;
    _c?.removeListener(_onTick);
    _c?.dispose();
    super.dispose();
  }

  void _onTick() {
    final c = _c;
    if (c == null || !mounted) return;
    final v = c.value;
    if (v.isInitialized && !v.isPlaying && v.position >= v.duration && v.duration > Duration.zero) {
      c.pause();
      c.seekTo(Duration.zero);
    }
    setState(() {});
  }

  Future<void> _toggle() async {
    var c = _c;
    if (c == null) {
      setState(() => _loading = true);
      // diskda bo'lsa — qayta yuklanmaydi
      c = await MediaCache.instance.controller(widget.url);
      try {
        await c.initialize();
      } catch (_) {
        await c.dispose();
        if (mounted) {
          setState(() => _loading = false);
          toast(context, context.t('error'));
        }
        return;
      }
      if (!mounted) return c.dispose();
      c.addListener(_onTick);
      await c.setVolume(1);
      _c = c;
      _loading = false;
    }
    if (c.value.isPlaying) {
      await c.pause();
    } else {
      if (_current != null && _current != this) await _current!._c?.pause();
      _current = this;
      await c.setPlaybackSpeed(_speed);
      await c.play();
    }
    if (mounted) setState(() {});
  }

  void _cycleSpeed() {
    setState(() => _speed = _speed == 1 ? 1.5 : (_speed == 1.5 ? 2 : 1));
    _c?.setPlaybackSpeed(_speed);
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final playing = c?.value.isPlaying ?? false;
    final total = c != null && c.value.duration > Duration.zero ? c.value.duration.inMilliseconds : widget.durMs;
    final pos = c?.value.position.inMilliseconds ?? 0;
    final progress = total > 0 ? (pos / total).clamp(0.0, 1.0) : 0.0;
    final fg = widget.mine ? mineFg(context) : context.fg;
    final wave = widget.wave.isEmpty ? List.filled(40, 20) : widget.wave;
    final shown = playing || pos > 0 ? pos : total;
    final child = Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: _toggle,
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(shape: BoxShape.circle, color: fg.withValues(alpha: 0.14)),
              child: _loading
                  ? Padding(
                      padding: const EdgeInsets.all(10),
                      child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                    )
                  : Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: fg, size: 26),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              final cc = _c;
              if (cc == null || !cc.value.isInitialized) return;
              final k = (d.localPosition.dx / 150).clamp(0.0, 1.0);
              cc.seekTo(Duration(milliseconds: (cc.value.duration.inMilliseconds * k).round()));
            },
            child: CustomPaint(size: const Size(150, 30), painter: _StaticWave(wave, progress, fg)),
          ),
          const SizedBox(width: 8),
          Text(
            _fmtSec((shown / 1000).round()),
            style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 12.5, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
          if (playing) ...[
            const SizedBox(width: 6),
            GestureDetector(
              onTap: _cycleSpeed,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), color: fg.withValues(alpha: 0.14)),
                child: Text(
                  '${_speed == _speed.roundToDouble() ? _speed.toInt() : _speed}x',
                  style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return widget.mine ? mineBubble(context, radius: 24, child: child) : Glass(radius: 24, shadow: false, child: child);
  }
}

class _StaticWave extends CustomPainter {
  _StaticWave(this.wave, this.progress, this.color);
  final List<int> wave;
  final double progress;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final n = wave.length;
    final step = size.width / n;
    final bar = math.max(1.5, step * 0.55);
    for (var i = 0; i < n; i++) {
      final h = math.max(3.0, wave[i] / 100 * size.height);
      final x = i * step + step / 2;
      final played = (i + 0.5) / n <= progress;
      canvas.drawLine(
        Offset(x, size.height / 2 - h / 2),
        Offset(x, size.height / 2 + h / 2),
        Paint()
          ..color = color.withValues(alpha: played ? 1 : 0.38)
          ..strokeWidth = bar
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(_StaticWave o) => o.progress != progress || o.color != color || o.wave != wave;
}

// =====================================================================
// To'liq ekranda ko'rish (rasm yoki video). Yuklab olish — faqat doimiylarida.
// =====================================================================

Future<void> openChatMedia(BuildContext context, {required String url, required bool video, bool canSave = true, String? note}) {
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, _, _) => _ChatMediaViewer(url: url, video: video, canSave: canSave, note: note),
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ),
  );
}

class _ChatMediaViewer extends StatefulWidget {
  const _ChatMediaViewer({required this.url, required this.video, required this.canSave, this.note});
  final String url;
  final bool video;
  final bool canSave;
  final String? note;
  @override
  State<_ChatMediaViewer> createState() => _ChatMediaViewerState();
}

class _ChatMediaViewerState extends State<_ChatMediaViewer> {
  VideoPlayerController? _c;

  @override
  void initState() {
    super.initState();
    if (widget.video) {
      final c = VideoPlayerController.networkUrl(Uri.parse(Api.instance.media(widget.url)));
      _c = c;
      c
          .initialize()
          .then((_) {
            if (!mounted) return;
            c
              ..setLooping(true)
              ..setVolume(1)
              ..play();
            setState(() {});
          })
          .catchError((_) {});
      c.addListener(() {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    Widget body;
    if (!widget.video) {
      body = InteractiveViewer(
        maxScale: 5,
        child: Center(child: NetImage(widget.url, fit: BoxFit.contain)),
      );
    } else if (c != null && c.value.isInitialized) {
      body = GestureDetector(
        onTap: () => c.value.isPlaying ? c.pause() : c.play(),
        child: Center(
          child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
        ),
      );
    } else {
      body = const Center(child: CircularProgressIndicator(color: Colors.white54, strokeWidth: 2));
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          body,
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _btn(Icons.close_rounded, () => Navigator.pop(context)),
                  const Spacer(),
                  if (widget.note != null)
                    Glass(
                      radius: 18,
                      blur: 12,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: Text(
                        widget.note!,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ),
                  const Spacer(),
                  if (widget.canSave)
                    _btn(Icons.download_rounded, () => saveToGallery(context, widget.url, video: widget.video))
                  else
                    const SizedBox(width: 48),
                ],
              ),
            ),
          ),
          if (c != null && c.value.isInitialized)
            Positioned(
              left: 16,
              right: 16,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: VideoProgressIndicator(
                    c,
                    allowScrubbing: true,
                    colors: const VideoProgressColors(playedColor: Colors.white, bufferedColor: Colors.white24, backgroundColor: Colors.white12),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _btn(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Glass(
      radius: 24,
      blur: 12,
      child: SizedBox(width: 48, height: 48, child: Icon(icon, color: Colors.white)),
    ),
  );
}
