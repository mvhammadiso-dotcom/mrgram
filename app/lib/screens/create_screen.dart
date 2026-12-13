import 'dart:async';
import 'dart:io' show File;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/permissions.dart';
import '../ui/common.dart';
import '../ui/gallery.dart';
import '../ui/glass.dart';
import 'drafts_screen.dart';
import 'search_people_screen.dart';

enum CreateMode { post, story, reel }

/// Yagona yaratish oynasi: pastda Post / Story / Reels rejimlari, kamera va ilova ichidagi galereya
Future<void> openCreate(BuildContext context, {CreateMode initialMode = CreateMode.post}) {
  return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => CaptureScreen(initialMode: initialMode)));
}

const _maxPostItems = 10;
const _maxReelRecordSec = 90;
const _maxReelGallerySec = 180;
const _maxStoryVideoSec = 60;

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key, this.initialMode = CreateMode.post});
  final CreateMode initialMode;
  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> with WidgetsBindingObserver {
  late CreateMode _mode = widget.initialMode;

  // ---- kamera ----
  List<CameraDescription> _cams = [];
  CameraController? _cam;
  int _camIndex = 0;
  bool _camDenied = false;
  bool _camFailed = false;
  bool _flash = false;
  bool _recording = false;
  DateTime? _recStart;
  Timer? _recTimer;
  double _recProgress = 0;

  /// Post rejimida kamera ochiqmi (aks holda galereya ko'rinadi)
  bool _postCamera = false;

  // ---- galereya (post) ----
  final List<AssetEntity> _selected = [];
  AssetEntity? _preview;
  bool _multi = false;
  bool _busy = false;

  bool get _cameraVisible => _mode != CreateMode.post || _postCamera || !DeviceGallery.supported;
  bool get _wantCamera => _mode != CreateMode.post || _postCamera;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (_wantCamera) _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recTimer?.cancel();
    _cam?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _cam;
    // "inactive" — ruxsat oynasi chiqqanda ham bo'ladi: kamera faqat ilova fonga ketganda yopiladi
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      if (c != null) {
        _cam = null;
        c.dispose();
        if (mounted) setState(() {});
      }
    } else if (state == AppLifecycleState.resumed && _wantCamera && _cam == null && !_camDenied) {
      _initCamera();
    }
  }

  /// Kamera bir vaqtda faqat bir marta ochiladi (ruxsat oynalari, tez bosishlar paytida ham)
  Future<void>? _camInit;
  bool _noCamera = false;

  Future<void> _initCamera() {
    if (_cam != null) return Future.value();
    return _camInit ??= _openCamera().whenComplete(() => _camInit = null);
  }

  Future<void> _openCamera() async {
    final ok = await Permissions.camera();
    if (!mounted) return;
    if (!ok) {
      setState(() => _camDenied = true);
      return;
    }
    // mikrofon ruxsati oldindan: aks holda kamera ochilayotganda oyna chiqib, ochilish buziladi
    // (post rejimida kamera faqat surat oladi — mikrofon kerak emas)
    final audio = _mode != CreateMode.post && await Permissions.request(AppPermission.microphone);
    if (!mounted) return;
    for (var attempt = 0; attempt < 2; attempt++) {
      CameraController? c;
      try {
        if (_cams.isEmpty) _cams = await availableCameras();
        if (_cams.isEmpty) {
          setState(() {
            _noCamera = true;
            _camFailed = true;
          });
          return;
        }
        _camIndex = _camIndex.clamp(0, _cams.length - 1);
        // kamera qo'llagan eng yuqori sifat (4K bo'lsa — 4K)
        c = CameraController(_cams[_camIndex], ResolutionPreset.max, enableAudio: audio);
        await c.initialize();
        if (!mounted || !_wantCamera) {
          await c.dispose();
          return;
        }
        setState(() {
          _cam = c;
          _camDenied = false;
          _camFailed = false;
          _noCamera = false;
        });
        return;
      } on CameraException catch (e) {
        await c?.dispose();
        if (e.code == 'CameraAccessDenied' || e.code == 'CameraAccessDeniedWithoutPrompt') {
          if (mounted) setState(() => _camDenied = true);
          return;
        }
      } catch (_) {
        await c?.dispose();
      }
      // kamera hali bo'shamagan bo'lishi mumkin — biroz kutib qayta urinish
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (!mounted) return;
    }
    if (mounted) setState(() => _camFailed = true);
  }

  Future<void> _releaseCamera() async {
    final c = _cam;
    _cam = null;
    await c?.dispose();
  }

  Future<void> _flip() async {
    if (_cams.length < 2 || _recording) return;
    _camIndex = (_camIndex + 1) % _cams.length;
    await _releaseCamera();
    if (mounted) setState(() {});
    await _initCamera();
  }

  Future<void> _setMode(CreateMode m) async {
    if (m == _mode || _busy || _recording) return;
    HapticFeedback.selectionClick();
    setState(() {
      _mode = m;
      _postCamera = false;
    });
    if (_wantCamera) {
      await _initCamera();
    } else {
      await _releaseCamera();
      if (mounted) setState(() {});
    }
  }

  // ---------- suratga olish ----------
  Future<void> _takePhoto() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture || _busy) return;
    setState(() => _busy = true);
    try {
      try {
        await c.setFlashMode(_flash ? FlashMode.always : FlashMode.off);
      } catch (_) {}
      final x = await c.takePicture();
      final p = await pickedFromXFile(x);
      if (!mounted) return;
      if (_mode == CreateMode.reel) return;
      await _proceed([p]);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startRecording() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || _recording || _busy) return;
    try {
      try {
        await c.setFlashMode(_flash ? FlashMode.torch : FlashMode.off);
      } catch (_) {}
      await c.startVideoRecording();
      HapticFeedback.mediumImpact();
      final max = _mode == CreateMode.reel ? _maxReelRecordSec : _maxStoryVideoSec;
      setState(() {
        _recording = true;
        _recStart = DateTime.now();
        _recProgress = 0;
      });
      _recTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        final s = DateTime.now().difference(_recStart!).inMilliseconds / 1000;
        if (s >= max) {
          _stopRecording();
        } else if (mounted) {
          setState(() => _recProgress = s / max);
        }
      });
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _stopRecording() async {
    final c = _cam;
    _recTimer?.cancel();
    _recTimer = null;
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
      final p = await pickedFromXFile(x);
      final v = Picked(
        bytes: p.bytes,
        mime: p.mime.startsWith('video/') ? p.mime : 'video/mp4',
        isVideo: true,
        durationSec: secs,
        path: p.path,
        w: 720,
        h: 1280,
      );
      v.thumb = await _thumbForRecorded(x);
      if (mounted) await _proceed([v]);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Yozilgan videoni galereyaga saqlab, undan muqova olish (faqat telefonda)
  Future<Uint8List?> _thumbForRecorded(XFile x) async {
    if (kIsWeb) return null;
    try {
      final a = await PhotoManager.editor.saveVideo(File(x.path), title: 'mrgram_${DateTime.now().millisecondsSinceEpoch}.mp4');
      return await a.thumbnailDataWithSize(const ThumbnailSize(540, 960), format: ThumbnailFormat.jpeg, quality: 80);
    } catch (_) {
      return null;
    }
  }

  // ---------- galereya ----------
  void _onAssetTap(AssetEntity a) {
    if (_mode != CreateMode.post) return;
    setState(() {
      if (_multi) {
        final i = _selected.indexWhere((x) => x.id == a.id);
        if (i >= 0) {
          if (_preview?.id == a.id) {
            _selected.removeAt(i);
            _preview = _selected.isEmpty ? null : _selected.last;
          } else {
            _preview = a;
          }
        } else if (_selected.length < _maxPostItems) {
          _selected.add(a);
          _preview = a;
        }
      } else {
        _selected
          ..clear()
          ..add(a);
        _preview = a;
      }
    });
  }

  Future<void> _postNext() async {
    if (_selected.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final picked = <Picked>[];
      for (final a in _selected) {
        final p = await DeviceGallery.read(a);
        if (p != null) picked.add(p);
      }
      if (picked.isNotEmpty && mounted) await _proceed(picked);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Story/Reels: pastdagi galereya tugmasi — ilova ichidagi galereya oynasi
  Future<void> _openGallerySheet() async {
    if (!DeviceGallery.supported) {
      final list = await pickWithSystem(multiple: _mode == CreateMode.post, videoOnly: _mode == CreateMode.reel, limit: _maxPostItems);
      if (list.isNotEmpty && mounted) await _proceed(list);
      return;
    }
    final a = await showGlassSheet<AssetEntity>(
      context,
      (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.75,
        child: GalleryGrid(
          type: _mode == CreateMode.reel ? RequestType.video : RequestType.common,
          columns: 3,
          toolbarActions: const [],
          onTap: (a) => Navigator.pop(ctx, a),
        ),
      ),
      full: true,
    );
    if (a == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final p = await DeviceGallery.read(a);
      if (p != null && mounted) await _proceed([p]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSystem() async {
    final list = await pickWithSystem(multiple: _mode == CreateMode.post, videoOnly: _mode == CreateMode.reel, limit: _maxPostItems);
    if (list.isNotEmpty && mounted) await _proceed(list);
  }

  /// Keyingi qadam: post/reels — tafsilotlar, story — story oynasi
  Future<void> _proceed(List<Picked> media) async {
    if (_mode == CreateMode.reel) {
      final v = media.first;
      if (!v.isVideo) {
        toast(context, context.t('e_reel_needs_video'));
        return;
      }
      if (v.durationSec > _maxReelGallerySec) {
        toast(context, context.t('video_too_long', {'n': '$_maxReelGallerySec'}));
        return;
      }
    }
    if (_mode == CreateMode.story && media.first.isVideo && media.first.durationSec > _maxStoryVideoSec) {
      toast(context, context.t('video_too_long', {'n': '$_maxStoryVideoSec'}));
      return;
    }
    final page = _mode == CreateMode.story ? StoryComposeScreen(media: media.first) : PostDetailsScreen(media: media, reel: _mode == CreateMode.reel);
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => page));
    if (done == true && mounted) Navigator.pop(context);
  }

  // ---------- ko'rinish ----------
  @override
  Widget build(BuildContext context) {
    final camera = _cameraVisible;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: camera ? SystemUiOverlayStyle.light : (context.isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark),
      child: Scaffold(
        backgroundColor: camera ? Colors.black : context.bg,
        body: Stack(
          children: [
            Positioned.fill(child: camera ? _cameraView() : _postGallery()),
            Positioned(left: 0, right: 0, bottom: 0, child: SafeArea(top: false, child: _modeBar(camera))),
            if (_busy)
              const Positioned.fill(
                child: ColoredBox(color: Colors.black38, child: Loader()),
              ),
          ],
        ),
      ),
    );
  }

  Widget _modeBar(bool onCamera) {
    final modes = [(CreateMode.post, context.t('post')), (CreateMode.story, context.t('story')), (CreateMode.reel, context.t('reels'))];
    final bar = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final m in modes)
          GestureDetector(
            onTap: () => _setMode(m.$1),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: SelectPill(
                selected: _mode == m.$1,
                radius: 18,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text(
                  m.$2.toUpperCase(),
                  style: TextStyle(
                    fontSize: 13,
                    letterSpacing: 0.6,
                    fontWeight: FontWeight.w700,
                    color: _mode == m.$1 ? context.onPill : (onCamera ? Colors.white70 : context.fgMuted),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 6),
      child: Center(
        child: onCamera
            ? MediaGlass(radius: 24, padding: const EdgeInsets.all(4), child: bar)
            : Glass(radius: 24, blur: 20, strength: 1.3, padding: const EdgeInsets.all(4), child: bar),
      ),
    );
  }

  // ---- post: galereya ----
  Widget _postGallery() {
    final w = MediaQuery.of(context).size.width;
    final previewH = (MediaQuery.of(context).size.height * 0.42).clamp(200.0, w);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          SizedBox(
            height: 52,
            child: Row(
              children: [
                GlassIconButton(icon: Icons.close_rounded, onTap: () => Navigator.pop(context)),
                Expanded(
                  child: Text(
                    context.t('new_post'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: context.fg),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: GlassButton(label: context.t('next'), expand: false, height: 36, onTap: _selected.isEmpty ? null : _postNext),
                ),
              ],
            ),
          ),
          SizedBox(
            height: previewH,
            width: double.infinity,
            child: _preview == null
                ? ColoredBox(color: context.isDark ? const Color(0xFF0E0E10) : const Color(0xFFF2F2F4))
                : AssetThumb(key: ValueKey(_preview!.id), asset: _preview!, size: 1080),
          ),
          Expanded(
            child: GalleryGrid(
              type: RequestType.common,
              multi: _multi,
              selected: _selected.map((a) => a.id).toList(),
              padding: const EdgeInsets.only(bottom: 90),
              onTap: _onAssetTap,
              onLoaded: (list) {
                if (_preview == null && list.isNotEmpty) _onAssetTap(list.first);
              },
              toolbarActions: [
                _roundAction(
                  icon: Icons.filter_none_rounded,
                  active: _multi,
                  onTap: () => setState(() {
                    _multi = !_multi;
                    if (!_multi && _selected.length > 1) {
                      final keep = _preview ?? _selected.first;
                      _selected
                        ..clear()
                        ..add(keep);
                    }
                  }),
                ),
                const SizedBox(width: 8),
                _roundAction(
                  icon: Icons.photo_camera_outlined,
                  onTap: () async {
                    setState(() => _postCamera = true);
                    await _initCamera();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundAction({required IconData icon, required VoidCallback onTap, bool active = false}) => GestureDetector(
    onTap: onTap,
    child: active
        ? GlassPill(circle: true, width: 38, height: 38, shadow: false, child: Icon(icon, size: 19, color: context.onPill))
        : Glass(
            radius: 19,
            strength: 1.4,
            child: SizedBox(width: 38, height: 38, child: Icon(icon, size: 19, color: context.fg)),
          ),
  );

  // ---- kamera ----
  Widget _cameraView() {
    final c = _cam;
    Widget preview;
    if (_camDenied) {
      preview = _cameraMessage(
        context.t('perm_camera_needed'),
        action: context.t('allow'),
        onAction: () {
          setState(() => _camDenied = false);
          _initCamera();
        },
      );
    } else if (_camFailed && _noCamera) {
      preview = _cameraMessage(context.t('no_camera'), action: context.t('choose_from_device'), onAction: _pickSystem);
    } else if (_camFailed) {
      preview = _cameraMessage(
        context.t('camera_error'),
        action: context.t('retry'),
        onAction: () {
          setState(() => _camFailed = false);
          _initCamera();
        },
      );
    } else if (c == null || !c.value.isInitialized) {
      preview = const Loader();
    } else {
      preview = LayoutBuilder(
        builder: (context, box) {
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
      );
    }
    final story = _mode == CreateMode.story;
    final reel = _mode == CreateMode.reel;
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(borderRadius: BorderRadius.circular(kIsWeb ? 0 : 18), child: preview),
        // yuqori tugmalar
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
              child: Row(
                children: [
                  _camButton(_postCamera ? Icons.arrow_back_ios_new_rounded : Icons.close_rounded, () async {
                    if (_recording) return;
                    if (_postCamera) {
                      setState(() => _postCamera = false);
                      await _releaseCamera();
                      if (mounted) setState(() {});
                    } else {
                      Navigator.pop(context);
                    }
                  }),
                  const Spacer(),
                  if (reel && _recording)
                    MediaGlass(
                      radius: 14,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(color: Brand.like, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 6),
                          Text('${(_recProgress * _maxReelRecordSec).floor()}s', style: const TextStyle(fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  const Spacer(),
                  _camButton(_flash ? Icons.flash_on_rounded : Icons.flash_off_rounded, () => setState(() => _flash = !_flash)),
                ],
              ),
            ),
          ),
        ),
        // pastki boshqaruv
        Positioned(
          left: 0,
          right: 0,
          bottom: MediaQuery.of(context).padding.bottom + 66,
          child: Column(
            children: [
              if (!_recording && c != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Text(
                    reel ? context.t('tap_record_hint') : (story ? context.t('tap_hold_hint') : ''),
                    style: const TextStyle(color: Colors.white70, fontSize: 13, shadows: [Shadow(blurRadius: 8)]),
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _galleryButton(),
                  _shutter(reel: reel, story: story),
                  _camButton(Icons.flip_camera_ios_outlined, _flip, size: 52),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _cameraMessage(String text, {required String action, required VoidCallback onAction}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.no_photography_outlined, color: Colors.white, size: 48),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          Theme(
            data: buildTheme(Brightness.dark),
            child: GlassButton(label: action, expand: false, onTap: onAction),
          ),
        ],
      ),
    ),
  );

  Widget _camButton(IconData icon, VoidCallback onTap, {double size = 44}) => GestureDetector(
    onTap: onTap,
    child: MediaGlass(
      circle: true,
      padding: EdgeInsets.all(size * 0.24),
      child: Icon(icon, size: size * 0.48),
    ),
  );

  Widget _galleryButton() => GestureDetector(
    onTap: _recording ? null : _openGallerySheet,
    child: Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white, width: 2),
        color: Colors.white10,
      ),
      child: const Icon(Icons.photo_library_outlined, color: Colors.white),
    ),
  );

  Widget _shutter({required bool reel, required bool story}) {
    const size = 80.0;
    final ring = Stack(
      alignment: Alignment.center,
      children: [
        SizedBox(
          width: size,
          height: size,
          child: CircularProgressIndicator(
            value: _recording ? _recProgress : 1,
            strokeWidth: 4,
            color: _recording ? Brand.like : Colors.white,
            backgroundColor: Colors.white24,
          ),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: _recording ? 34 : 64,
          height: _recording ? 34 : 64,
          decoration: BoxDecoration(color: reel || _recording ? Brand.like : Colors.white, borderRadius: BorderRadius.circular(_recording ? 9 : 32)),
        ),
      ],
    );
    if (reel) {
      return GestureDetector(onTap: _recording ? _stopRecording : _startRecording, child: ring);
    }
    return GestureDetector(
      onTap: _takePhoto,
      onLongPressStart: story ? (_) => _startRecording() : null,
      onLongPressEnd: story ? (_) => _stopRecording() : null,
      child: ring,
    );
  }
}

// ======================= post / reels tafsilotlari =======================
class PostDetailsScreen extends StatefulWidget {
  const PostDetailsScreen({super.key, required this.media, this.reel = false});
  final List<Picked> media;
  final bool reel;
  @override
  State<PostDetailsScreen> createState() => _PostDetailsScreenState();
}

class _PostDetailsScreenState extends State<PostDetailsScreen> {
  late final List<Picked> _media = List.of(widget.media);
  final _caption = TextEditingController();
  final _location = TextEditingController();
  List<User> _tagged = [];
  bool _hideLikes = false;
  bool _commentsOff = false;
  bool _busy = false;
  double _progress = 0;

  /// rejalashtirilgan vaqt (ms); null — darhol joylanadi
  int? _publishAt;

  Future<void> _share({bool draft = false}) async {
    if (_media.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      final uploaded = <Map<String, dynamic>>[];
      final steps = _media.length + 1;
      for (var i = 0; i < _media.length; i++) {
        final m = _media[i];
        final r = await Api.instance.upload(m.bytes, m.mime);
        String? thumb;
        if (m.isVideo && m.thumb != null) {
          thumb = (await Api.instance.upload(m.thumb!, 'image/jpeg'))['url'] as String?;
        }
        uploaded.add({'url': r['url'], 'kind': r['kind'], 'w': m.w, 'h': m.h, 'thumb': ?thumb});
        if (mounted) setState(() => _progress = (i + 1) / steps);
      }
      await Api.instance.post('/posts', {
        'type': widget.reel ? 'reel' : 'post',
        'media': uploaded,
        'caption': _caption.text.trim(),
        'location': _location.text.trim(),
        'tagged': _tagged.map((u) => u.username).toList(),
        'likesHidden': _hideLikes,
        'commentsOff': _commentsOff,
        if (draft) 'draft': true else if (_publishAt != null) 'publishAt': _publishAt,
      });
      if (!mounted) return;
      if (draft) {
        toast(context, context.t('saved_to_drafts'));
      } else if (_publishAt != null) {
        toast(context, '${context.t('scheduled_for')} ${scheduleText(context, _publishAt!)}');
      } else {
        AppScope.read(context).bumpFeed();
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _thumb(Picked m) {
    final img = m.isVideo ? m.thumb : m.bytes;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (img != null) Image.memory(img, fit: BoxFit.cover) else const ColoredBox(color: Colors.black),
        if (m.isVideo)
          const Center(
            child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 44, shadows: [Shadow(blurRadius: 10)]),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: widget.reel ? context.t('new_reel') : context.t('new_post')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context), 14, 120),
        children: [
          SizedBox(
            height: widget.reel ? 300 : 220,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _media.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final m = _media[i];
                final ar = widget.reel ? 9 / 16 : m.aspect.clamp(0.5625, 1.91).toDouble();
                return ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: AspectRatio(
                    aspectRatio: ar,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        _thumb(m),
                        if (_media.length > 1)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: GestureDetector(
                              onTap: () => setState(() => _media.removeAt(i)),
                              child: const MediaGlass(circle: true, padding: EdgeInsets.all(4), child: Icon(Icons.close_rounded, size: 16)),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          GlassField(controller: _caption, hint: context.t('caption_hint'), maxLines: 6, maxLength: 2200),
          const SizedBox(height: 12),
          Glass(
            radius: 22,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(Icons.place_outlined, color: context.fg),
                  title: TextField(
                    controller: _location,
                    style: TextStyle(color: context.fg),
                    decoration: InputDecoration(hintText: context.t('location'), border: InputBorder.none, isDense: true),
                  ),
                ),
                ListTile(
                  leading: Icon(Icons.person_add_alt_outlined, color: context.fg),
                  title: Text(context.t('tag_people'), style: TextStyle(color: context.fg)),
                  subtitle: _tagged.isEmpty ? null : Text(_tagged.map((u) => '@${u.username}').join(', '), style: TextStyle(color: context.fgMuted)),
                  trailing: Icon(Icons.chevron_right_rounded, color: context.fgMuted),
                  onTap: () async {
                    final r = await push<List<User>>(context, SearchPeopleScreen(multi: true, title: context.t('tag_people'), initial: _tagged));
                    if (r != null) setState(() => _tagged = r);
                  },
                ),
                SwitchListTile(
                  secondary: Icon(Icons.favorite_border_rounded, color: context.fg),
                  title: Text(context.t('hide_likes'), style: TextStyle(color: context.fg)),
                  value: _hideLikes,
                  onChanged: (v) => setState(() => _hideLikes = v),
                ),
                SwitchListTile(
                  secondary: Icon(Icons.comments_disabled_outlined, color: context.fg),
                  title: Text(context.t('turn_off_comments'), style: TextStyle(color: context.fg)),
                  value: _commentsOff,
                  onChanged: (v) => setState(() => _commentsOff = v),
                ),
                ListTile(
                  leading: Icon(Icons.schedule_rounded, color: context.fg),
                  title: Text(context.t('schedule_post'), style: TextStyle(color: context.fg)),
                  subtitle: _publishAt == null ? null : Text(scheduleText(context, _publishAt!), style: TextStyle(color: context.fgMuted)),
                  trailing: _publishAt == null
                      ? Icon(Icons.chevron_right_rounded, color: context.fgMuted)
                      : IconButton(
                          icon: Icon(Icons.close_rounded, color: context.fgMuted),
                          onPressed: () => setState(() => _publishAt = null),
                        ),
                  onTap: () async {
                    final at = await pickScheduleTime(context, initialMs: _publishAt);
                    if (at != null) setState(() => _publishAt = at.millisecondsSinceEpoch);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: _progress == 0 ? null : _progress, minHeight: 4),
                ),
                const SizedBox(height: 8),
              ],
              GlassButton(
                label: context.t(_publishAt != null ? 'schedule' : 'share'),
                icon: _publishAt != null ? Icons.schedule_rounded : null,
                loading: _busy,
                onTap: _media.isEmpty ? null : _share,
                height: 52,
              ),
              if (!_busy)
                TextButton(
                  onPressed: _media.isEmpty ? null : () => _share(draft: true),
                  child: Text(
                    context.t('save_draft'),
                    style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ======================= story =======================
class StoryComposeScreen extends StatefulWidget {
  const StoryComposeScreen({super.key, required this.media});
  final Picked media;
  @override
  State<StoryComposeScreen> createState() => _StoryComposeScreenState();
}

class _StoryComposeScreenState extends State<StoryComposeScreen> {
  final _caption = TextEditingController();
  bool _busy = false;
  bool _editing = false;

  Future<void> _share({required bool closeFriends}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final m = widget.media;
      final r = await Api.instance.upload(m.bytes, m.mime);
      String? thumb;
      if (m.isVideo && m.thumb != null) {
        thumb = (await Api.instance.upload(m.thumb!, 'image/jpeg'))['url'] as String?;
      }
      await Api.instance.post('/stories', {'url': r['url'], 'kind': r['kind'], 'caption': _caption.text.trim(), 'closeFriends': closeFriends, 'thumb': ?thumb});
      if (!mounted) return;
      AppScope.read(context).bumpFeed();
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.media;
    final img = m.isVideo ? m.thumb : m.bytes;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: buildTheme(Brightness.dark),
        child: Scaffold(
          backgroundColor: Colors.black,
          resizeToAvoidBottomInset: true,
          body: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: img != null ? Image.memory(img, fit: BoxFit.cover) : const ColoredBox(color: Color(0xFF111111)),
              ),
              if (m.isVideo) const Center(child: Icon(Icons.play_circle_outline_rounded, color: Colors.white70, size: 72)),
              // matn
              Center(
                child: GestureDetector(
                  onTap: () => setState(() => _editing = true),
                  child: _editing
                      ? Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: MediaGlass(
                            radius: 18,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                            child: TextField(
                              controller: _caption,
                              autofocus: true,
                              maxLength: 300,
                              maxLines: 4,
                              minLines: 1,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
                              decoration: const InputDecoration(border: InputBorder.none, counterText: ''),
                              onSubmitted: (_) => setState(() => _editing = false),
                            ),
                          ),
                        )
                      : _caption.text.isEmpty
                      ? const SizedBox(width: 200, height: 200)
                      : MediaGlass(
                          radius: 18,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          child: Text(
                            _caption.text,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                          ),
                        ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () => Navigator.pop(context),
                          child: const MediaGlass(circle: true, padding: EdgeInsets.all(10), child: Icon(Icons.arrow_back_ios_new_rounded, size: 20)),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: () => setState(() => _editing = !_editing),
                          child: const MediaGlass(circle: true, padding: EdgeInsets.all(10), child: Icon(Icons.text_fields_rounded, size: 22)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: MediaQuery.of(context).padding.bottom + 14,
                child: Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _share(closeFriends: false),
                        child: GlassPill(
                          height: 50,
                          radius: 25,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Avatar(user: AppScope.of(context).me, size: 26, ring: 'none'),
                              const SizedBox(width: 8),
                              Text(
                                context.t('your_story'),
                                style: TextStyle(color: context.onPill, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _share(closeFriends: true),
                        child: Container(
                          height: 50,
                          decoration: BoxDecoration(gradient: Brand.closeFriends, borderRadius: BorderRadius.circular(25)),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.star_rounded, color: Colors.white, size: 20),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  context.t('close_friends'),
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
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
              if (_busy)
                const Positioned.fill(
                  child: ColoredBox(color: Colors.black45, child: Loader()),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Mavjud postni tahrirlash: izoh, joylashuv, sozlamalar
class EditPostScreen extends StatefulWidget {
  const EditPostScreen({super.key, required this.post});
  final Post post;
  @override
  State<EditPostScreen> createState() => _EditPostScreenState();
}

class _EditPostScreenState extends State<EditPostScreen> {
  late final _caption = TextEditingController(text: widget.post.caption);
  late final _location = TextEditingController(text: widget.post.location);
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final r = await Api.instance.patch('/posts/${widget.post.id}', {'caption': _caption.text.trim(), 'location': _location.text.trim()});
      if (mounted) Navigator.pop(context, Post.fromJson(r['post'] as Json));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.post.media.first;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        title: context.t('edit_info'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: GlassButton(label: context.t('done'), expand: false, height: 36, loading: _busy, onTap: _save),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context), 14, 40),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(
              aspectRatio: m.aspect,
              child: m.isVideo ? VideoThumb(url: m.url, thumb: m.thumb) : NetImage(m.url),
            ),
          ),
          const SizedBox(height: 12),
          GlassField(
            controller: _location,
            hint: context.t('location'),
            prefix: Icon(Icons.place_outlined, color: context.fgMuted),
          ),
          const SizedBox(height: 10),
          GlassField(controller: _caption, hint: context.t('caption_hint'), maxLines: 8, maxLength: 2200),
        ],
      ),
    );
  }
}
