import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/doc_check.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/permissions.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/wheels.dart';

/// Telefonda (Android) hujjat matnini o'qish va yuzni kuzatish qurilmaning o'zida ishlaydi
bool get _onDevice => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Boshqa odamning tasdiqlash belgisi bosilganda: nima ekanini aytadi va o'zi ham olishi mumkinligini taklif qiladi
Future<void> showVerifiedInfo(BuildContext context, User user) {
  return showGlassSheet<void>(
    context,
    (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.verified_rounded, size: 56, color: Brand.verified),
          const SizedBox(height: 10),
          Text(
            ctx.t('verified_info_title', {'u': user.username}),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ctx.fg),
          ),
          const SizedBox(height: 8),
          Text(
            ctx.t('verified_info_body'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: ctx.fgMuted, height: 1.35),
          ),
          const SizedBox(height: 18),
          GlassButton(
            label: ctx.t('get_verified'),
            icon: Icons.verified_outlined,
            onTap: () {
              Navigator.pop(ctx);
              push(context, const VerifyScreen());
            },
          ),
        ],
      ),
    ),
  );
}

/// "Tasdiqlash arizangiz yuborildi ✓" — kichik oyna
Future<void> showVerifySent(BuildContext context) => showGlassSheet<void>(
  context,
  (ctx) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 18, 22, 22),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.verified_rounded, size: 60, color: Brand.verified),
        const SizedBox(height: 10),
        Text(
          ctx.t('verify_sent_title'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ctx.fg),
        ),
        const SizedBox(height: 8),
        Text(
          ctx.t('verify_sent_body'),
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 14, color: ctx.fgMuted, height: 1.35),
        ),
        const SizedBox(height: 18),
        GlassButton(label: ctx.t('ok'), onTap: () => Navigator.pop(ctx)),
      ],
    ),
  ),
);

/// Tasdiqlash nishoni: holat, "Ariza yuborish" va "Pulga tasdiqlash (tez orada)"
class VerifyScreen extends StatefulWidget {
  const VerifyScreen({super.key});
  @override
  State<VerifyScreen> createState() => _VerifyScreenState();
}

class _VerifyScreenState extends State<VerifyScreen> {
  Json? _state;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/verify');
      if (mounted) setState(() => _state = r);
    } catch (e) {
      if (mounted) setState(() => _state ??= {'error': context.err(e)});
    }
  }

  Future<void> _apply() async {
    final sent = await push<bool>(context, const VerifyFormScreen());
    if (sent != true || !mounted) return;
    await _load();
    if (mounted) await showVerifySent(context);
  }

  Widget _card(BuildContext context, {required IconData icon, required Color color, required String title, String? body}) => Glass(
    radius: 20,
    padding: const EdgeInsets.all(16),
    margin: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: color, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: context.fg),
              ),
              if (body != null && body.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(body, style: TextStyle(color: context.fgMuted, fontSize: 13.5, height: 1.35)),
              ],
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final st = _state;
    final req = st?['request'] as Json?;
    final verified = st?['verified'] == true || (AppScope.of(context).me?.verified ?? false);
    final pending = req?['status'] == 'pending';
    final rejected = req?['status'] == 'rejected';
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('verify_title')),
      body: st == null
          ? const Loader()
          : ListView(
              padding: EdgeInsets.fromLTRB(16, topInset(context) + 8, 16, bottomInset(context) + 16),
              children: [
                const Center(child: Icon(Icons.verified_rounded, size: 72, color: Brand.verified)),
                const SizedBox(height: 10),
                Text(
                  context.t('verify_title'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: context.fg),
                ),
                const SizedBox(height: 6),
                Text(
                  context.t('verify_intro'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: context.fgMuted, height: 1.4),
                ),
                const SizedBox(height: 20),
                if (st['error'] != null)
                  _card(context, icon: Icons.wifi_off_rounded, color: Brand.like, title: '${st['error']}')
                else if (verified)
                  _card(context, icon: Icons.verified_rounded, color: Brand.verified, title: context.t('verify_done'))
                else if (pending)
                  _card(
                    context,
                    icon: Icons.verified_rounded,
                    color: Brand.verified,
                    title: context.t('verify_sent_title'),
                    body: context.t('verify_sent_body'),
                  )
                else ...[
                  if (rejected)
                    _card(
                      context,
                      icon: Icons.cancel_outlined,
                      color: Brand.like,
                      title: context.t('verify_rejected'),
                      body: '${req?['note'] ?? ''}'.isEmpty ? context.t('verify_try_again') : '${req?['note']}',
                    ),
                  Glass(
                    radius: 20,
                    padding: const EdgeInsets.all(16),
                    margin: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          context.t('verify_apply_title'),
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.fg),
                        ),
                        const SizedBox(height: 6),
                        Text(context.t('verify_apply_body'), style: TextStyle(color: context.fgMuted, fontSize: 13.5, height: 1.35)),
                        const SizedBox(height: 10),
                        for (final (icon, key) in const [
                          (Icons.badge_outlined, 'verify_need_doc'),
                          (Icons.face_retouching_natural_outlined, 'verify_need_face'),
                          (Icons.lock_outline_rounded, 'verify_need_private'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Icon(icon, size: 19, color: context.fg),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(context.t(key), style: TextStyle(color: context.fg, fontSize: 13.5)),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 10),
                        GlassButton(label: context.t('verify_apply'), icon: Icons.send_rounded, onTap: _apply),
                      ],
                    ),
                  ),
                  Opacity(
                    opacity: 0.5,
                    child: Glass(
                      radius: 20,
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Icon(Icons.workspace_premium_outlined, color: context.fg, size: 26),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              context.t('verify_paid'),
                              style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
                            ),
                          ),
                          GlassChip(context.t('soon')),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

/// Hujjat turlari: ID karta (yangi pasport), haydovchilik guvohnomasi, pasport (eski)
const _docs = ['id_card', 'license', 'passport'];

/// Ariza: hujjat turi, ism-familiya (hujjatdagidek), tug'ilgan sana, hujjat rasmlari → tekshiruv → yuz videosi
class VerifyFormScreen extends StatefulWidget {
  const VerifyFormScreen({super.key});
  @override
  State<VerifyFormScreen> createState() => _VerifyFormScreenState();
}

class _VerifyFormScreenState extends State<VerifyFormScreen> {
  int _doc = 0;
  final _docC = FixedExtentScrollController();
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _patr = TextEditingController();
  DateTime _birth = DateTime(DateTime.now().year - 20, 1, 1);
  XFile? _front, _back;
  Uint8List? _frontPrev, _backPrev;
  DocMatch? _match;
  int _fails = 0;
  bool _busy = false;
  String? _status;
  String? _error;

  String get _docType => _docs[_doc];
  bool get _backNeeded => _docType != 'passport';

  @override
  void initState() {
    super.initState();
    if (_onDevice) _warmUp();
  }

  /// Matn va yuz modellari Google Play xizmatlari orqali birinchi ishlatilganda yuklanadi —
  /// forma to'ldirilguncha tayyor bo'lishi uchun darhol bir marta ishga tushiriladi
  Future<void> _warmUp() async {
    final img = InputImage.fromBytes(
      bytes: Uint8List(32 * 32 * 3 ~/ 2),
      metadata: InputImageMetadata(size: const Size(32, 32), rotation: InputImageRotation.rotation0deg, format: InputImageFormat.nv21, bytesPerRow: 32),
    );
    final text = TextRecognizer(script: TextRecognitionScript.latin);
    final face = FaceDetector(options: FaceDetectorOptions());
    try {
      await text.processImage(img);
    } catch (_) {}
    try {
      await face.processImage(img);
    } catch (_) {}
    await text.close();
    await face.close();
  }

  @override
  void dispose() {
    _docC.dispose();
    _first.dispose();
    _last.dispose();
    _patr.dispose();
    super.dispose();
  }

  Future<void> _pick(bool front) async {
    final src = await showGlassSheet<ImageSource>(
      context,
      (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(ctx.t('verify_photo_hint'), style: TextStyle(color: ctx.fgMuted, fontSize: 13.5)),
            const SizedBox(height: 12),
            if (!kIsWeb) ...[
              GlassButton(label: ctx.t('camera'), icon: Icons.photo_camera_outlined, onTap: () => Navigator.pop(ctx, ImageSource.camera)),
              const SizedBox(height: 8),
            ],
            GlassButton(label: ctx.t('gallery'), icon: Icons.photo_library_outlined, primary: false, onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
          ],
        ),
      ),
    );
    if (src == null) return;
    try {
      final x = await ImagePicker().pickImage(source: src, maxWidth: 2400, maxHeight: 2400, imageQuality: 92);
      if (x == null) return;
      final bytes = await x.readAsBytes();
      if (!mounted) return;
      setState(() {
        if (front) {
          _front = x;
          _frontPrev = bytes;
        } else {
          _back = x;
          _backPrev = bytes;
        }
        _match = null;
        _error = null;
      });
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  /// Hujjat rasmlaridagi matn (faqat telefonda, qurilmaning o'zida — hech qayerga yuborilmaydi)
  Future<String> _readText() async {
    final rec = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final out = StringBuffer();
      for (final x in [_front, _back]) {
        if (x == null) continue;
        final r = await rec.processImage(InputImage.fromFilePath(x.path));
        out.writeln(r.text);
      }
      return out.toString();
    } finally {
      await rec.close();
    }
  }

  Future<void> _continue({bool manual = false}) async {
    FocusScope.of(context).unfocus();
    if (_first.text.trim().isEmpty || _last.text.trim().isEmpty) return setState(() => _error = context.t('e_name_required'));
    if (_front == null || (_backNeeded && _back == null)) return setState(() => _error = context.t('e_doc_photos_required'));
    setState(() {
      _error = null;
      _busy = true;
      _status = context.t('verify_checking');
    });
    var match = _match ?? const DocMatch(name: false, surname: false, birthDate: false);
    try {
      if (_onDevice && !manual) {
        try {
          match = matchDocument(await _readText(), firstName: _first.text, lastName: _last.text, birthDate: _birth);
        } catch (_) {
          // matn o'qish moduli hali yuklanmagan (Google Play xizmatlari) yoki qurilmada yo'q —
          // birozdan keyin qayta urinish; ikki urinishdan keyin qo'lda tekshiruvga yuborish mumkin
          _fails++;
          if (mounted) setState(() => _error = context.t('verify_ocr_wait'));
          return;
        }
        if (!mounted) return;
        setState(() => _match = match);
        if (!match.all && !manual) {
          _fails++;
          setState(() => _error = context.t('verify_mismatch'));
          return;
        }
      }
      if (!mounted) return;
      setState(() => _status = null);
      final scan = await Navigator.of(context, rootNavigator: true).push<FaceScanResult>(MaterialPageRoute(builder: (_) => const FaceScanScreen()));
      if (scan == null || !mounted) return;
      await _submit(match, scan);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  Future<String> _upload(XFile x, String fallbackMime) async {
    final bytes = await x.readAsBytes();
    var mime = x.mimeType ?? mimeFromName(x.name);
    if (!mime.startsWith(fallbackMime.split('/').first)) mime = fallbackMime;
    final r = await Api.instance.upload(bytes, mime, path: '/verify/upload');
    return '${r['file']}';
  }

  Future<void> _submit(DocMatch match, FaceScanResult scan) async {
    try {
      setState(() => _status = context.t('verify_uploading', {'n': '1', 'all': '3'}));
      final front = await _upload(_front!, 'image/jpeg');
      if (!mounted) return;
      setState(() => _status = context.t('verify_uploading', {'n': '2', 'all': '3'}));
      final back = _back == null ? '' : await _upload(_back!, 'image/jpeg');
      if (!mounted) return;
      setState(() => _status = context.t('verify_uploading', {'n': '3', 'all': '3'}));
      final video = await _upload(scan.video, kIsWeb ? 'video/webm' : 'video/mp4');
      String two(int n) => n.toString().padLeft(2, '0');
      await Api.instance.post('/verify', {
        'docType': _docType,
        'firstName': _first.text.trim(),
        'lastName': _last.text.trim(),
        'patronymic': _patr.text.trim(),
        'birthDate': '${_birth.year}-${two(_birth.month)}-${two(_birth.day)}',
        'front': front,
        'back': back,
        'video': video,
        'check': {'name': match.name, 'surname': match.surname, 'birthDate': match.birthDate, 'face': scan.face, 'turns': scan.turns},
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = context.err(e));
    }
  }

  Widget _label(String s) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
    child: Text(
      s,
      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: context.fgMuted),
    ),
  );

  Widget _slot(String label, Uint8List? prev, VoidCallback onTap) => Expanded(
    child: GestureDetector(
      onTap: _busy ? null : onTap,
      child: AspectRatio(
        aspectRatio: 1.58,
        child: Glass(
          radius: 16,
          shadow: false,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: prev != null
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.memory(prev, fit: BoxFit.cover),
                      const Positioned(right: 6, top: 6, child: Icon(Icons.check_circle_rounded, color: Brand.online, size: 22)),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.add_a_photo_outlined, color: context.fg, size: 26),
                      const SizedBox(height: 6),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          label,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          style: TextStyle(color: context.fg, fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    ),
  );

  Widget _checkRow(String label, bool ok) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Icon(ok ? Icons.check_circle_rounded : Icons.cancel_rounded, size: 19, color: ok ? Brand.online : Brand.like),
        const SizedBox(width: 8),
        Text(label, style: TextStyle(color: context.fg, fontSize: 14)),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = _match;
    final docLabels = [context.t('doc_id_card'), context.t('doc_license'), context.t('doc_passport')];
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('verify_apply')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, topInset(context), 16, bottomInset(context) + 24),
        children: [
          _label(context.t('doc_type')),
          GlassWheel(
            controller: _docC,
            count: _docs.length,
            height: 120,
            fontSize: 16.5,
            label: (i) => docLabels[i],
            onChanged: (i) => setState(() {
              _doc = i;
              _match = null;
            }),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(context.t('doc_hint_$_docType'), style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
          ),
          _label(context.t('verify_names')),
          GlassField(controller: _first, hint: context.t('doc_first_name')),
          const SizedBox(height: 8),
          GlassField(controller: _last, hint: context.t('doc_last_name')),
          const SizedBox(height: 8),
          GlassField(controller: _patr, hint: context.t('doc_patronymic')),
          _label(context.t('doc_birth')),
          DateWheels(
            initial: _birth,
            onChanged: (d) => setState(() {
              _birth = d;
              _match = null;
            }),
          ),
          _label(context.t('doc_photos')),
          Row(
            children: [
              _slot(context.t(_docType == 'passport' ? 'doc_page_main' : 'doc_front'), _frontPrev, () => _pick(true)),
              const SizedBox(width: 10),
              _slot(context.t(_docType == 'passport' ? 'doc_page_second' : 'doc_back'), _backPrev, () => _pick(false)),
            ],
          ),
          if (m != null && _onDevice) ...[
            const SizedBox(height: 14),
            Glass(
              radius: 16,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _checkRow(context.t('doc_first_name_short'), m.name),
                  _checkRow(context.t('doc_last_name_short'), m.surname),
                  _checkRow(context.t('doc_birth'), m.birthDate),
                ],
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Brand.like, fontSize: 13.5),
            ),
          ],
          if (_status != null) ...[
            const SizedBox(height: 12),
            Text(
              _status!,
              textAlign: TextAlign.center,
              style: TextStyle(color: context.fgMuted, fontSize: 13.5),
            ),
          ],
          const SizedBox(height: 16),
          GlassButton(label: context.t('verify_next'), loading: _busy, onTap: _busy ? null : () => _continue()),
          // matn o'qilmasa (xira rasm, boshqa yozuv) — ikki urinishdan keyin xodimga qo'lda tekshirishga
          if (_fails >= 2 && !_busy) ...[
            const SizedBox(height: 8),
            GlassButton(label: context.t('verify_manual'), primary: false, onTap: () => _continue(manual: true)),
          ],
          const SizedBox(height: 12),
          Text(
            context.t('verify_need_private'),
            textAlign: TextAlign.center,
            style: TextStyle(color: context.fgMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Yuz videosi natijasi
class FaceScanResult {
  const FaceScanResult(this.video, {required this.face, required this.turns});
  final XFile video;

  /// Yuz doira ichida ekani va bosh burilishlari qurilmada kuzatildimi
  final bool face;
  final int turns;
}

enum _Step { prep, center, turnA, turnB, front, done }

/// Yuzni skanerlash: old kamera, doira, "o'ngga / chapga buring" buyruqlari, video yoziladi
class FaceScanScreen extends StatefulWidget {
  const FaceScanScreen({super.key});
  @override
  State<FaceScanScreen> createState() => _FaceScanScreenState();
}

class _FaceScanScreenState extends State<FaceScanScreen> {
  CameraController? _cam;
  CameraDescription? _desc;
  FaceDetector? _detector;
  String? _error;
  _Step _step = _Step.prep;
  bool _recording = false;

  /// Yuz aniqlash ishlamasa — buyruqlar vaqt bo'yicha almashadi (xodim videoni o'zi ko'radi)
  bool _timed = false;
  String? _warn;
  bool _inside = false;
  int _ok = 0, _darkEyes = 0, _frames = 0;
  double _turnSign = 0;
  bool _busy = false;
  int _lastFrame = 0;
  Timer? _limit, _watch, _timer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _limit?.cancel();
    _watch?.cancel();
    _timer?.cancel();
    final c = _cam;
    _cam = null;
    if (c != null) {
      if (c.value.isRecordingVideo) c.stopVideoRecording().catchError((_) => XFile(''));
      c.dispose();
    }
    _detector?.close();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      if (!kIsWeb && !await Permissions.request(AppPermission.camera, openSettingsIfDenied: true)) {
        if (mounted) setState(() => _error = context.t('camera_denied'));
        return;
      }
      final cams = await availableCameras();
      if (cams.isEmpty) throw StateError('no camera');
      _desc = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => cams.first);
      final c = CameraController(_desc!, ResolutionPreset.medium, enableAudio: false, imageFormatGroup: _onDevice ? ImageFormatGroup.nv21 : null);
      await c.initialize();
      if (!mounted) {
        c.dispose();
        return;
      }
      if (_onDevice) {
        _detector = FaceDetector(options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.fast, minFaceSize: 0.15));
      }
      setState(() => _cam = c);
    } catch (_) {
      if (mounted) setState(() => _error = context.t('camera_error'));
    }
  }

  Future<void> _start() async {
    final c = _cam;
    if (c == null || _recording) return;
    try {
      await c.startVideoRecording(onAvailable: _detector != null ? _onFrame : null);
    } catch (_) {
      if (mounted) setState(() => _error = context.t('camera_error'));
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _recording = true;
      _step = _Step.center;
      _ok = 0;
      _frames = 0;
      _warn = null;
    });
    if (_detector == null) {
      _timedMode();
    } else {
      // kadrlar kelmasa (ba'zi qurilmalar) — vaqt bo'yicha
      _watch = Timer(const Duration(seconds: 4), () {
        if (_frames == 0 && mounted && _step != _Step.done) _timedMode();
      });
    }
    _limit = Timer(const Duration(seconds: 45), () => _stop(failed: true));
  }

  void _timedMode() {
    _timed = true;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 3200), (_) {
      if (!mounted) return;
      switch (_step) {
        case _Step.center:
          _next(_Step.turnA);
        case _Step.turnA:
          _next(_Step.turnB);
        case _Step.turnB:
          _next(_Step.front);
        case _Step.front:
          _stop();
        default:
          break;
      }
    });
    setState(() {});
  }

  void _next(_Step s) {
    HapticFeedback.selectionClick();
    setState(() {
      _step = s;
      _ok = 0;
    });
  }

  InputImageRotation _rotation() {
    const orient = {
      DeviceOrientation.portraitUp: 0,
      DeviceOrientation.landscapeLeft: 90,
      DeviceOrientation.portraitDown: 180,
      DeviceOrientation.landscapeRight: 270,
    };
    final sensor = _desc?.sensorOrientation ?? 270;
    final dev = orient[_cam?.value.deviceOrientation] ?? 0;
    final front = _desc?.lensDirection == CameraLensDirection.front;
    final deg = front ? (sensor + dev) % 360 : (sensor - dev + 360) % 360;
    return InputImageRotationValue.fromRawValue(deg) ?? InputImageRotation.rotation270deg;
  }

  void _onFrame(CameraImage img) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_busy || _timed || _step == _Step.done || now - _lastFrame < 110 || img.planes.isEmpty) return;
    _lastFrame = now;
    _busy = true;
    _detect(img).whenComplete(() => _busy = false);
  }

  Future<void> _detect(CameraImage img) async {
    final d = _detector;
    if (d == null) return;
    final rot = _rotation();
    final plane = img.planes.first;
    final input = InputImage.fromBytes(
      bytes: plane.bytes,
      metadata: InputImageMetadata(
        size: Size(img.width.toDouble(), img.height.toDouble()),
        rotation: rot,
        format: InputImageFormat.nv21,
        bytesPerRow: plane.bytesPerRow,
      ),
    );
    final List<Face> faces;
    try {
      faces = await d.processImage(input);
    } catch (_) {
      return;
    }
    _frames++;
    if (!mounted || _step == _Step.done || _timed) return;
    final sideways = rot == InputImageRotation.rotation90deg || rot == InputImageRotation.rotation270deg;
    final w = (sideways ? img.height : img.width).toDouble();
    final h = (sideways ? img.width : img.height).toDouble();
    _evaluate(faces, w, h);
  }

  void _evaluate(List<Face> faces, double w, double h) {
    String? warn;
    var inside = false;
    double yaw = 0;
    if (faces.isEmpty) {
      warn = 'scan_no_face';
    } else {
      faces.sort((a, b) => b.boundingBox.width.compareTo(a.boundingBox.width));
      final f = faces.first;
      yaw = f.headEulerAngleY ?? 0;
      final box = f.boundingBox;
      final cx = box.center.dx / w - 0.5;
      final cy = (box.center.dy - h / 2) / w;
      final dist = math.sqrt(cx * cx + cy * cy);
      final size = box.width / w;
      inside = dist < 0.2 && size > 0.3 && size < 0.95;
      if (faces.length > 1 && faces[1].boundingBox.width > box.width * 0.5) {
        warn = 'scan_one_face';
      } else if (size <= 0.3) {
        warn = 'scan_closer';
      } else if (size >= 0.95) {
        warn = 'scan_farther';
      } else if (dist >= 0.2) {
        warn = 'scan_out';
      }
      // ikkala ko'z ham "yopiq" ko'rinsa — ko'pincha qora ko'zoynak
      final l = f.leftEyeOpenProbability, r = f.rightEyeOpenProbability;
      _darkEyes = (l != null && r != null && l < 0.15 && r < 0.15 && yaw.abs() < 15) ? _darkEyes + 1 : 0;
      if (warn == null && _darkEyes > 6) warn = 'scan_glasses';
    }
    switch (_step) {
      case _Step.center:
        _ok = inside && warn == null ? _ok + 1 : 0;
        if (_ok >= 4) return _next(_Step.turnA);
      case _Step.turnA:
        // burilayotganda yuz markazdan siljiydi — faqat yuz yo'qolsa ogohlantiriladi
        if (warn != 'scan_no_face' && warn != 'scan_one_face') warn = null;
        if (yaw.abs() > 22) {
          _turnSign = yaw.sign;
          _ok++;
        } else {
          _ok = 0;
        }
        if (_ok >= 2) return _next(_Step.turnB);
      case _Step.turnB:
        if (warn != 'scan_no_face' && warn != 'scan_one_face') warn = null;
        _ok = yaw * _turnSign < -22 ? _ok + 1 : 0;
        if (_ok >= 2) return _next(_Step.front);
      case _Step.front:
        _ok = inside && warn == null && yaw.abs() < 12 ? _ok + 1 : 0;
        if (_ok >= 3) {
          _stop();
          return;
        }
      default:
        break;
    }
    if (warn != _warn || inside != _inside) {
      setState(() {
        _warn = warn;
        _inside = inside;
      });
    }
  }

  Future<void> _stop({bool failed = false}) async {
    if (_closing) return;
    _closing = true;
    _limit?.cancel();
    _watch?.cancel();
    _timer?.cancel();
    final c = _cam;
    setState(() => _step = _Step.done);
    XFile? file;
    try {
      if (c != null && c.value.isRecordingVideo) file = await c.stopVideoRecording();
    } catch (_) {}
    if (!mounted) return;
    if (failed || file == null) {
      setState(() {
        _error = context.t(failed ? 'scan_timeout' : 'camera_error');
        _recording = false;
        _closing = false;
      });
      return;
    }
    HapticFeedback.heavyImpact();
    Navigator.pop(context, FaceScanResult(file, face: !_timed, turns: _timed ? 0 : 2));
  }

  void _retry() {
    setState(() {
      _error = null;
      _step = _Step.prep;
      _timed = false;
      _warn = null;
      _inside = false;
      _ok = 0;
      _darkEyes = 0;
    });
    if (_cam == null) _open();
  }

  String _instruction(BuildContext context) => switch (_step) {
    _Step.prep => context.t('scan_prep'),
    _Step.center => context.t('scan_center'),
    _Step.turnA => context.t('scan_right'),
    _Step.turnB => context.t('scan_left'),
    _Step.front => context.t('scan_front'),
    _Step.done => context.t('scan_done'),
  };

  double get _progress => switch (_step) {
    _Step.prep => 0,
    _Step.center => 0.08,
    _Step.turnA => 0.3,
    _Step.turnB => 0.55,
    _Step.front => 0.8,
    _Step.done => 1,
  };

  @override
  Widget build(BuildContext context) {
    final c = _cam;
    final ringColor = _error != null
        ? Brand.like
        : _step == _Step.prep
        ? Colors.white
        : (_warn != null ? Brand.like : (_inside || _timed || _step == _Step.turnA || _step == _Step.turnB ? Brand.online : Colors.white));
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final d = math.min(box.maxWidth * 0.78, box.maxHeight * 0.46);
            return Column(
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: IconButton(
                      icon: const Icon(Icons.close_rounded, color: Colors.white, size: 28),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                ),
                const Spacer(),
                SizedBox(
                  width: d + 16,
                  height: d + 16,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      ClipOval(
                        child: SizedBox(
                          width: d,
                          height: d,
                          child: c == null || !c.value.isInitialized
                              ? const ColoredBox(color: Color(0xFF111111))
                              : FittedBox(
                                  fit: BoxFit.cover,
                                  child: SizedBox(width: d, height: d * c.value.aspectRatio, child: CameraPreview(c)),
                                ),
                        ),
                      ),
                      IgnorePointer(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: _progress),
                          duration: const Duration(milliseconds: 400),
                          builder: (_, p, _) => CustomPaint(
                            size: Size.square(d + 16),
                            painter: _RingPainter(color: ringColor, progress: p),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 26),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Text(
                    _error ?? _instruction(context),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _error != null ? Brand.like : Colors.white, fontSize: 21, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  height: 44,
                  child: _error == null && _warn != null && _step != _Step.prep
                      ? Text(
                          context.t(_warn!),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Color(0xFFFFB020), fontSize: 15, fontWeight: FontWeight.w600),
                        )
                      : null,
                ),
                if (_step == _Step.prep && _error == null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32),
                    child: Column(
                      children: [
                        for (final (icon, key) in const [
                          (Icons.do_not_disturb_on_outlined, 'scan_no_hat'),
                          (Icons.visibility_outlined, 'scan_no_glasses'),
                          (Icons.wb_sunny_outlined, 'scan_light'),
                          (Icons.radio_button_unchecked_rounded, 'scan_in_circle'),
                        ])
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Icon(icon, color: Colors.white70, size: 20),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(context.t(key), style: const TextStyle(color: Colors.white, fontSize: 14.5)),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                  child: _error != null
                      ? GlassButton(label: context.t('retry'), onTap: _retry)
                      : _step == _Step.prep
                      ? GlassButton(label: context.t('scan_start'), icon: Icons.fiber_manual_record_rounded, onTap: c == null ? null : _start)
                      : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.fiber_manual_record_rounded, color: Brand.like, size: 14),
                            const SizedBox(width: 6),
                            Text(context.t('scan_recording'), style: const TextStyle(color: Colors.white70)),
                          ],
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.color, required this.progress});
  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final r = rect.deflate(4);
    canvas.drawOval(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = color.withValues(alpha: 0.35),
    );
    if (progress > 0) {
      canvas.drawArc(
        r,
        -math.pi / 2,
        2 * math.pi * progress,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round
          ..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color || old.progress != progress;
}
