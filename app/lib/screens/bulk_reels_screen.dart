import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';

import '../core/live_activity.dart';
import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../ui/common.dart';
import '../ui/gallery.dart';
import '../ui/glass.dart';

enum _St { idle, uploading, done, error }

/// Bitta qator: video va uning tagidagi yozuvi
class _Row {
  AssetEntity? asset; // telefon galereyasidan
  XFile? file; // web'da tizim oynasidan
  final caption = TextEditingController();
  _St st = _St.idle;
  String? error;
  bool get hasVideo => asset != null || file != null;
}

/// Köp reels yuklaş: istalgancha video tanlanadi, har biriga yozuv kiritiladi,
/// hammasi bir bosishda reels bölib profilga joylanadi (ketma-ket, bittadan).
class BulkReelsScreen extends StatefulWidget {
  const BulkReelsScreen({super.key});
  @override
  State<BulkReelsScreen> createState() => _BulkReelsScreenState();
}

class _BulkReelsScreenState extends State<BulkReelsScreen> {
  final _rows = <_Row>[_Row()];
  bool _busy = false;
  int _doneNow = 0;
  int _totalNow = 0;

  @override
  void dispose() {
    for (final r in _rows) {
      r.caption.dispose();
    }
    super.dispose();
  }

  int get _ready => _rows.where((r) => r.hasVideo && r.st != _St.done).length;

  // ---------- video tanlaş ----------
  Future<void> _pickFor(_Row row) async {
    if (DeviceGallery.supported) {
      final a = await showGlassSheet<AssetEntity>(
        context,
        (ctx) => SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.75,
          child: GalleryGrid(type: RequestType.video, columns: 3, toolbarActions: const [], onTap: (a) => Navigator.pop(ctx, a)),
        ),
        full: true,
      );
      if (a != null && mounted) {
        setState(() {
          row
            ..asset = a
            ..file = null
            ..st = _St.idle;
        });
      }
      return;
    }
    final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (x != null && mounted) {
      setState(() {
        row
          ..file = x
          ..asset = null
          ..st = _St.idle;
      });
    }
  }

  /// Bir neçta videoni birdaniga tanlaş — har biri alohida qator bölib qöşiladi
  Future<void> _pickMany() async {
    final empty = _rows.where((r) => !r.hasVideo).toList();
    void fill(List<void Function(_Row)> setters) {
      setState(() {
        for (final set in setters) {
          final r = empty.isNotEmpty ? empty.removeAt(0) : _Row();
          if (!_rows.contains(r)) _rows.add(r);
          set(r);
        }
      });
    }

    if (DeviceGallery.supported) {
      final list = await showGlassSheet<List<AssetEntity>>(context, (ctx) => const _MultiVideoPicker(), full: true);
      if (list != null && list.isNotEmpty && mounted) fill([for (final a in list) (r) => r.asset = a]);
      return;
    }
    final files = await ImagePicker().pickMultiVideo();
    if (files.isNotEmpty && mounted) fill([for (final x in files) (r) => r.file = x]);
  }

  Future<void> _addRow() async {
    final r = _Row();
    setState(() => _rows.add(r));
    await _pickFor(r);
  }

  void _remove(_Row r) {
    setState(() => _rows.remove(r));
    r.caption.dispose();
    if (_rows.isEmpty) setState(() => _rows.add(_Row()));
  }

  // ---------- joylaş ----------
  Future<Picked?> _read(_Row r) async {
    if (r.asset != null) return DeviceGallery.read(r.asset!);
    final x = r.file!;
    final p = await pickedFromXFile(x);
    final v = Picked(bytes: p.bytes, mime: p.mime.startsWith('video/') ? p.mime : 'video/mp4', isVideo: true, path: p.path);
    // web: o'lchamini video pleyerdan olamiz (tik yoki yotiq ekanini bilish uchun)
    if (kIsWeb) {
      final c = VideoPlayerController.networkUrl(Uri.parse(x.path));
      try {
        await c.initialize().timeout(const Duration(seconds: 15));
        v
          ..w = c.value.size.width.round()
          ..h = c.value.size.height.round()
          ..durationSec = c.value.duration.inSeconds;
      } catch (_) {
      } finally {
        await c.dispose();
      }
    }
    return v;
  }

  Future<void> _publishAll() async {
    final todo = _rows.where((r) => r.hasVideo && r.st != _St.done).toList();
    if (todo.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _doneNow = 0;
      _totalNow = todo.length;
    });
    var ok = 0;
    final liveTitle = context.t('live_reel_title');
    final liveText = context.t('live_uploading');
    final liveDone = context.t('live_done');
    LiveActivity.progress(liveTitle, liveText, total: todo.length, chip: '0/${todo.length}');
    for (final r in todo) {
      if (!mounted) {
        LiveActivity.cancel();
        return;
      }
      setState(() {
        r
          ..st = _St.uploading
          ..error = null;
      });
      try {
        final m = await _read(r);
        if (m == null) throw ApiException(0, 'file_unavailable');
        final up = await Api.instance.upload(m.bytes, m.mime);
        String? thumb;
        if (m.thumb != null) thumb = (await Api.instance.upload(m.thumb!, 'image/jpeg'))['url'] as String?;
        await Api.instance.post('/posts', {
          'type': 'reel',
          'media': [
            {'url': up['url'], 'kind': up['kind'], 'w': m.w, 'h': m.h, 'thumb': ?thumb},
          ],
          'caption': r.caption.text.trim(),
        });
        ok++;
        r.st = _St.done;
      } catch (e) {
        r
          ..st = _St.error
          ..error = mounted ? context.err(e) : '$e';
      }
      if (mounted) setState(() => _doneNow++);
      LiveActivity.progress(liveTitle, liveText, done: _doneNow, total: todo.length, chip: '$_doneNow/${todo.length}');
    }
    if (ok > 0) {
      LiveActivity.done(liveDone, '$ok reels');
    } else {
      LiveActivity.cancel();
    }
    if (!mounted) return;
    if (ok > 0) AppScope.read(context).bumpFeed();
    toast(context, context.t('bulk_done', {'n': '$ok'}));
    setState(() {
      _busy = false;
      // joylanganlar ro'yxatdan olinadi, xato bo'lganlar qayta urinish uçun qoladi
      final done = _rows.where((r) => r.st == _St.done).toList();
      for (final r in done) {
        _rows.remove(r);
        r.caption.dispose();
      }
      if (_rows.isEmpty) _rows.add(_Row());
    });
  }

  // ---------- ko'rinish ----------
  Widget _thumb(_Row r) {
    final fg = context.fg;
    Widget child;
    if (r.asset != null) {
      child = AssetThumb(asset: r.asset!, size: 240);
    } else if (r.file != null) {
      child = Container(
        color: Colors.black,
        padding: const EdgeInsets.all(6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.movie_outlined, color: Colors.white, size: 28),
            const SizedBox(height: 6),
            Text(
              r.file!.name,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 10.5),
            ),
          ],
        ),
      );
    } else {
      child = Container(
        color: fg.withValues(alpha: 0.06),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.video_library_outlined, color: fg, size: 26),
            const SizedBox(height: 6),
            Text(
              context.t('pick_video'),
              textAlign: TextAlign.center,
              style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      );
    }
    return GestureDetector(
      onTap: _busy ? null : () => _pickFor(r),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 84,
          height: 140,
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              if (r.st == _St.uploading)
                const ColoredBox(
                  color: Color(0x88000000),
                  child: Center(
                    child: SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white)),
                  ),
                ),
              if (r.st == _St.done)
                const ColoredBox(
                  color: Color(0x88000000),
                  child: Center(child: Icon(Icons.check_circle_rounded, color: Color(0xFF00E5B0), size: 32)),
                ),
              if (r.st == _St.error)
                const ColoredBox(
                  color: Color(0x88000000),
                  child: Center(child: Icon(Icons.error_outline_rounded, color: Color(0xFFFF3B6B), size: 30)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(int i, _Row r) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Glass(
        radius: 20,
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _thumb(r),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '#${i + 1}',
                        style: TextStyle(color: context.fgMuted, fontWeight: FontWeight.w700, fontSize: 12.5),
                      ),
                      const Spacer(),
                      if (!_busy)
                        GestureDetector(
                          onTap: () => _remove(r),
                          child: Icon(Icons.close_rounded, size: 20, color: context.fgMuted),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  GlassField(controller: r.caption, hint: context.t('caption_hint'), maxLines: 4, maxLength: 2200),
                  if (r.st == _St.error && r.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(r.error!, style: const TextStyle(color: Color(0xFFFF3B6B), fontSize: 12)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback? onTap) => Expanded(
    child: GestureDetector(
      onTap: onTap,
      child: Glass(
        radius: 18,
        padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 20, color: context.fg),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final n = _ready;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) toast(context, context.t('bulk_wait'));
      },
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassTopBar(title: context.t('bulk_reels')),
        body: ListView(
          physics: const BouncingScrollPhysics(),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: EdgeInsets.fromLTRB(14, topInset(context) + 8, 14, 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Text(context.t('bulk_reels_hint'), style: TextStyle(color: context.fgMuted, fontSize: 13)),
            ),
            for (var i = 0; i < _rows.length; i++) _row(i, _rows[i]),
            const SizedBox(height: 4),
            Row(
              children: [
                _action(Icons.add_rounded, context.t('add_more'), _busy ? null : _addRow),
                const SizedBox(width: 10),
                _action(Icons.collections_outlined, context.t('pick_many_videos'), _busy ? null : _pickMany),
              ],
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
                  Text(
                    context.t('bulk_progress', {'i': '${(_doneNow + 1).clamp(1, _totalNow)}', 'n': '$_totalNow'}),
                    style: TextStyle(color: context.fgMuted, fontSize: 12.5),
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(value: _totalNow == 0 ? null : _doneNow / _totalNow, minHeight: 4),
                  ),
                  const SizedBox(height: 8),
                ],
                GlassButton(
                  label: context.t('publish_all', {'n': '$n'}),
                  icon: Icons.movie_creation_outlined,
                  loading: _busy,
                  onTap: n == 0 ? null : _publishAll,
                  height: 52,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Galereyadan bir neçta videoni belgilab tanlaş (cheklovsiz)
class _MultiVideoPicker extends StatefulWidget {
  const _MultiVideoPicker();
  @override
  State<_MultiVideoPicker> createState() => _MultiVideoPickerState();
}

class _MultiVideoPickerState extends State<_MultiVideoPicker> {
  final _sel = <AssetEntity>[];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Column(
        children: [
          Expanded(
            child: GalleryGrid(
              type: RequestType.video,
              columns: 3,
              multi: true,
              selected: _sel.map((a) => a.id).toList(),
              toolbarActions: const [],
              padding: const EdgeInsets.only(bottom: 8),
              onTap: (a) => setState(() {
                final i = _sel.indexWhere((x) => x.id == a.id);
                i >= 0 ? _sel.removeAt(i) : _sel.add(a);
              }),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: GlassButton(
                label: context.t('add_selected', {'n': '${_sel.length}'}),
                onTap: _sel.isEmpty ? null : () => Navigator.pop(context, List<AssetEntity>.of(_sel)),
                height: 50,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
