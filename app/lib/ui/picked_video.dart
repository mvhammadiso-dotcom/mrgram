import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

import 'gallery.dart';

/// Tanlangan (hali yuklanmagan) videoni joyida aylanib ijro etadi.
/// Tayyor bo'lguncha muqova ko'rinadi; ijro bo'lmasa — muqova qoladi.
class PickedVideo extends StatefulWidget {
  const PickedVideo({super.key, required this.media, this.fit = BoxFit.contain, this.blurBackground = false, this.muted = false});
  final Picked media;
  final BoxFit fit;

  /// atrofni muqovaning xira nusxasi bilan to'ldirish (story muharriri)
  final bool blurBackground;
  final bool muted;

  @override
  State<PickedVideo> createState() => _PickedVideoState();
}

class _PickedVideoState extends State<PickedVideo> {
  VideoPlayerController? _c;
  File? _tmp;
  bool _ready = false, _failed = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(PickedVideo old) {
    super.didUpdateWidget(old);
    if (old.muted != widget.muted) _c?.setVolume(widget.muted || kIsWeb ? 0 : 1);
  }

  Future<void> _init() async {
    final m = widget.media;
    VideoPlayerController? c;
    try {
      if (kIsWeb) {
        // web'da fayl yo'li yo'q: kichik videolar data-URI orqali
        if (m.bytes.length > (48 << 20)) throw StateError('big');
        c = VideoPlayerController.networkUrl(Uri.dataFromBytes(m.bytes, mimeType: m.mime.startsWith('video/') ? m.mime : 'video/mp4'));
      } else {
        var path = m.path;
        if (path == null || path.isEmpty || !File(path).existsSync()) {
          final dir = await getTemporaryDirectory();
          final ext = m.mime.contains('quicktime') ? 'mov' : (m.mime.contains('webm') ? 'webm' : 'mp4');
          final f = File('${dir.path}/mrgram_preview_${DateTime.now().microsecondsSinceEpoch}.$ext');
          await f.writeAsBytes(m.bytes, flush: true);
          _tmp = f;
          path = f.path;
        }
        c = VideoPlayerController.file(File(path));
      }
      if (!mounted) {
        await c.dispose();
        _cleanup();
        return;
      }
      _c = c;
      await c.initialize();
      if (!mounted || _c != c) return;
      await c.setLooping(true);
      await c.setVolume(widget.muted || kIsWeb ? 0 : 1);
      await c.play();
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      // ijro qilib bo'lmasa — muqova qoladi
      if (mounted) setState(() => _failed = true);
    }
  }

  void _cleanup() {
    final f = _tmp;
    _tmp = null;
    if (f != null) f.delete().catchError((_) => f);
  }

  @override
  void dispose() {
    _c?.dispose();
    _c = null;
    _cleanup();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final thumb = widget.media.thumb;
    final c = _c;
    final ready = _ready && c != null && c.value.isInitialized && c.value.size.width > 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (thumb != null) ...[
          if (widget.blurBackground) ...[
            Image.memory(thumb, cacheWidth: 24, fit: BoxFit.cover, filterQuality: FilterQuality.medium, gaplessPlayback: true),
            const ColoredBox(color: Color(0x47000000)),
          ],
          if (!ready) Image.memory(thumb, fit: widget.fit, gaplessPlayback: true),
        ] else
          const ColoredBox(color: Color(0xFF111111)),
        if (ready)
          ClipRect(
            child: FittedBox(
              fit: widget.fit,
              child: SizedBox(width: c.value.size.width, height: c.value.size.height, child: VideoPlayer(c)),
            ),
          )
        else if (_failed)
          const Center(child: Icon(Icons.play_circle_outline_rounded, color: Colors.white70, size: 64))
        else
          const Center(
            child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white70)),
          ),
      ],
    );
  }
}
