import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/permissions.dart';
import 'glass.dart';

/// Tanlangan media (yuklashga tayyor)
class Picked {
  Picked({required this.bytes, required this.mime, required this.isVideo, this.w = 0, this.h = 0, this.thumb, this.durationSec = 0, this.path});
  final Uint8List bytes;
  final String mime;
  final bool isVideo;
  int w;
  int h;

  /// Video muqovasi (JPEG)
  Uint8List? thumb;
  int durationSec;

  /// Qurilmadagi fayl yo'li (video oldindan ko'rish uchun), bo'lmasligi mumkin
  final String? path;

  double get aspect => (w > 0 && h > 0) ? w / h : 1;
}

/// Telefon galereyasidan o'qish (photo_manager). Web'da ishlatilmaydi.
class DeviceGallery {
  static bool get supported => !kIsWeb;

  static Future<List<AssetPathEntity>> albums(RequestType type) => PhotoManager.getAssetPathList(
    type: type,
    filterOption: FilterOptionGroup(orders: [const OrderOption(type: OrderOptionType.createDate)]),
  );

  /// Rasm va video asl holida (o'lchami, sifati, formati o'zgarmasdan) o'qiladi
  static Future<Picked?> read(AssetEntity a) async {
    if (a.type == AssetType.video) {
      final f = await a.originFile;
      if (f == null) return null;
      final bytes = await f.readAsBytes();
      final mime = (await a.mimeTypeAsync) ?? mimeFromName(f.path);
      // muqova tiniq bo'lsin (video yuklanguncha shu ko'rinadi)
      final thumb = await a.thumbnailDataWithSize(_fit(a, 1280), format: ThumbnailFormat.jpeg, quality: 90);
      return Picked(
        bytes: bytes,
        mime: mime.startsWith('video/') ? mime : 'video/mp4',
        isVideo: true,
        w: a.orientatedWidth,
        h: a.orientatedHeight,
        thumb: thumb,
        durationSec: a.duration,
        path: f.path,
      );
    }
    final mime = (await a.mimeTypeAsync) ?? '';
    if (const {'image/jpeg', 'image/png', 'image/webp', 'image/gif'}.contains(mime)) {
      final orig = await a.originBytes;
      if (orig != null) return Picked(bytes: orig, mime: mime, isVideo: false, w: a.orientatedWidth, h: a.orientatedHeight);
    }
    // HEIC kabi formatlar brauzerlarda ochilmaydi — asl o'lchamda, yuqori sifatli JPEG'ga o'giriladi
    final size = _fit(a, 16384);
    final bytes = await a.thumbnailDataWithSize(size, format: ThumbnailFormat.jpeg, quality: 95);
    if (bytes == null) return null;
    return Picked(bytes: bytes, mime: 'image/jpeg', isVideo: false, w: size.width, h: size.height);
  }

  static ThumbnailSize _fit(AssetEntity a, int max) {
    final w = a.orientatedWidth, h = a.orientatedHeight;
    if (w <= 0 || h <= 0) return ThumbnailSize.square(max);
    if (w <= max && h <= max) return ThumbnailSize(w, h);
    return w >= h ? ThumbnailSize(max, (h * max / w).round()) : ThumbnailSize((w * max / h).round(), max);
  }
}

/// Qurilmadan tanlash (web va galereya ruxsati bo'lmaganda): tizim oynasi orqali
Future<List<Picked>> pickWithSystem({required bool multiple, bool videoOnly = false, int limit = 10}) async {
  final picker = ImagePicker();
  final files = <XFile>[];
  if (videoOnly) {
    final x = await picker.pickVideo(source: ImageSource.gallery);
    if (x != null) files.add(x);
  } else if (multiple) {
    files.addAll(await picker.pickMultipleMedia(limit: limit));
  } else {
    final x = await picker.pickMedia();
    if (x != null) files.add(x);
  }
  return Future.wait(files.map(pickedFromXFile));
}

Future<Picked> pickedFromXFile(XFile x) async {
  final bytes = await x.readAsBytes();
  final mime = x.mimeType ?? mimeFromName(x.name);
  final video = mime.startsWith('video/');
  final p = Picked(bytes: bytes, mime: mime, isVideo: video, path: kIsWeb ? null : x.path);
  if (!video) {
    try {
      final img = await decodeImageFromList(bytes);
      p
        ..w = img.width
        ..h = img.height;
    } catch (_) {}
  }
  return p;
}

/// Ilova ichidagi galereya to'ri: tizim galereyasini ochmasdan rasm/videolarni ko'rsatadi
class GalleryGrid extends StatefulWidget {
  const GalleryGrid({
    super.key,
    required this.type,
    required this.onTap,
    this.selected = const [],
    this.multi = false,
    this.header,
    this.columns = 4,
    this.padding = EdgeInsets.zero,
    this.controller,
    this.toolbarActions,
    this.onLoaded,
  });
  final RequestType type;
  final void Function(AssetEntity) onTap;
  final List<String> selected;
  final bool multi;
  final Widget? header;
  final int columns;
  final EdgeInsets padding;
  final ScrollController? controller;

  /// Berilsa — to'r ustida albom tanlash va shu tugmalar qatori chiziladi
  final List<Widget>? toolbarActions;

  /// Birinchi sahifa yuklanganda (masalan, eng oxirgi rasmni oldindan tanlash uchun)
  final void Function(List<AssetEntity>)? onLoaded;

  @override
  State<GalleryGrid> createState() => GalleryGridState();
}

class GalleryGridState extends State<GalleryGrid> {
  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _album;
  final List<AssetEntity> _assets = [];
  bool _loading = true;
  bool _denied = false;
  bool _more = true;
  int _page = 0;
  static const _pageSize = 80;

  List<AssetEntity> get assets => _assets;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void didUpdateWidget(GalleryGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.type != widget.type) _init();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _assets.clear();
      _page = 0;
      _more = true;
    });
    final ok = await Permissions.request(AppPermission.photos);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _denied = true;
        _loading = false;
      });
      return;
    }
    _albums = await DeviceGallery.albums(widget.type);
    _album = _albums.isEmpty ? null : _albums.first;
    _denied = false;
    await _loadMore();
  }

  Future<void> _loadMore() async {
    final a = _album;
    if (a == null) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    final list = await a.getAssetListPaged(page: _page, size: _pageSize);
    if (!mounted) return;
    final first = _page == 0;
    setState(() {
      _assets.addAll(list);
      _page++;
      _more = list.length == _pageSize;
      _loading = false;
    });
    if (first) widget.onLoaded?.call(list);
  }

  Future<void> _chooseAlbum() async {
    final picked = await showGlassSheet<AssetPathEntity>(context, (ctx) {
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 10),
        children: [
          for (final a in _albums)
            ListTile(
              title: Text(
                a.isAll ? ctx.t('recent') : a.name,
                style: TextStyle(color: ctx.fg, fontWeight: FontWeight.w600),
              ),
              trailing: a.id == _album?.id ? Icon(Icons.check_rounded, color: ctx.fg) : null,
              onTap: () => Navigator.pop(ctx, a),
            ),
        ],
      );
    });
    if (picked == null || picked.id == _album?.id) return;
    setState(() {
      _album = picked;
      _assets.clear();
      _page = 0;
      _loading = true;
    });
    await _loadMore();
  }

  /// Albom tanlash tugmasi (tashqi sarlavha uchun)
  Widget albumButton(BuildContext context) => GestureDetector(
    onTap: _albums.length > 1 ? _chooseAlbum : null,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _album == null || _album!.isAll ? context.t('recent') : _album!.name,
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: context.fg),
        ),
        if (_albums.length > 1) Icon(Icons.keyboard_arrow_down_rounded, color: context.fg),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_denied) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.photo_library_outlined, size: 48, color: context.fg),
              const SizedBox(height: 12),
              Text(
                context.t('perm_gallery_needed'),
                textAlign: TextAlign.center,
                style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              GlassButton(
                label: context.t('allow'),
                expand: false,
                onTap: () async {
                  await Permissions.request(AppPermission.photos, openSettingsIfDenied: true);
                  _init();
                },
              ),
            ],
          ),
        ),
      );
    }
    if (_loading && _assets.isEmpty) return const Loader();
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (_more && !_loading && n.metrics.pixels > n.metrics.maxScrollExtent - 600) {
          _loading = true;
          _loadMore();
        }
        return false;
      },
      child: CustomScrollView(
        controller: widget.controller,
        slivers: [
          if (widget.header != null) SliverToBoxAdapter(child: widget.header),
          if (widget.toolbarActions != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                child: Row(children: [albumButton(context), const Spacer(), ...widget.toolbarActions!]),
              ),
            ),
          SliverPadding(
            padding: widget.padding,
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: widget.columns, mainAxisSpacing: 1.5, crossAxisSpacing: 1.5),
              delegate: SliverChildBuilderDelegate((context, i) {
                final a = _assets[i];
                final sel = widget.selected.indexOf(a.id);
                return GestureDetector(
                  onTap: () => widget.onTap(a),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AssetThumb(asset: a),
                      if (a.type == AssetType.video)
                        Positioned(
                          right: 5,
                          bottom: 4,
                          child: Text(
                            _dur(a.duration),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                            ),
                          ),
                        ),
                      if (sel >= 0 && !widget.multi) Container(color: Colors.white.withValues(alpha: 0.35)),
                      if (widget.multi)
                        Positioned(
                          right: 5,
                          top: 5,
                          child: Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: sel >= 0 ? Colors.white : Colors.black26,
                              border: Border.all(color: Colors.white, width: 1.5),
                            ),
                            child: sel >= 0
                                ? Text(
                                    '${sel + 1}',
                                    style: const TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.w800),
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                );
              }, childCount: _assets.length),
            ),
          ),
        ],
      ),
    );
  }
}

String _dur(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

/// Galereyadagi bitta element muqovasi
class AssetThumb extends StatefulWidget {
  const AssetThumb({super.key, required this.asset, this.size = 300, this.fit = BoxFit.cover});
  final AssetEntity asset;
  final int size;
  final BoxFit fit;
  @override
  State<AssetThumb> createState() => _AssetThumbState();
}

class _AssetThumbState extends State<AssetThumb> {
  late Future<Uint8List?> _f = widget.asset.thumbnailDataWithSize(ThumbnailSize.square(widget.size), quality: 80);

  @override
  void didUpdateWidget(AssetThumb old) {
    super.didUpdateWidget(old);
    if (old.asset.id != widget.asset.id || old.size != widget.size) {
      _f = widget.asset.thumbnailDataWithSize(ThumbnailSize.square(widget.size), quality: 80);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: _f,
      builder: (context, s) {
        final b = s.data;
        if (b == null) return Container(color: context.isDark ? const Color(0xFF1C1C1E) : const Color(0xFFE5E5EA));
        return Image.memory(b, fit: widget.fit, gaplessPlayback: true);
      },
    );
  }
}
