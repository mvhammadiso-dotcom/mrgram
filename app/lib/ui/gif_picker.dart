import 'dart:async';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import 'common.dart';
import 'kalit.dart';
import 'glass.dart';

/// mrgram'ning o'z GIF kutubxonasi: tashqi xizmat (Giphy/Tenor) kerak emas, hamma joyda ishlaydi.
/// GIF'larni foydalanuvchilar qo'shadi; "hammaga ko'rinsin" deganlari qidiruv va "Mashhur"da chiqadi.

/// Qurilmadan qo'shiladigan GIF hajmi chegarasi
const kMaxGifMb = 20;

/// GIF-videolar doim ovozsiz
final _gifMuted = ValueNotifier<bool>(true);

bool isGifVideo(String url) {
  final u = url.toLowerCase().split('?').first;
  return u.endsWith('.mp4') || u.endsWith('.webm');
}

/// GIF (animatsiyali rasm) yoki ovozsiz aylanib turadigan qisqa video
class GifView extends StatelessWidget {
  const GifView({super.key, required this.url, this.play = true});
  final String url;
  final bool play;
  @override
  Widget build(BuildContext context) {
    if (isGifVideo(url)) return AutoVideo(url: url, play: play, loop: true, muted: _gifMuted);
    return NetImage(url, fit: BoxFit.cover);
  }
}

/// Kichik "GIF" belgisi
class GifBadge extends StatelessWidget {
  const GifBadge({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
    child: const Text(
      'GIF',
      style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5),
    ),
  );
}

/// Chatdagi GIF'ni o'zimning "So'nggi"ga saqlash
Future<void> saveGif(BuildContext context, String url, Json? meta) async {
  try {
    await Api.instance.post('/gifs', {'url': url, 'w': meta?['w'] ?? 0, 'h': meta?['h'] ?? 0});
    if (context.mounted) toast(context, context.t('gif_saved'));
  } catch (e) {
    if (context.mounted) toast(context, context.err(e));
  }
}

/// GIF tanlash oynasi. Natija: {url, w, h} yoki null (bekor qilindi).
Future<Json?> pickGif(BuildContext context) => showGlassSheet<Json>(context, (ctx) => const _GifSheet(), full: true, plain: true);

class _GifSheet extends StatefulWidget {
  const _GifSheet();
  @override
  State<_GifSheet> createState() => _GifSheetState();
}

class _GifSheetState extends State<_GifSheet> {
  final _q = TextEditingController();
  final _scroll = ScrollController();
  String _tab = 'recent';
  List<Json>? _gifs;
  bool _more = false;
  bool _loadingMore = false;
  bool _adding = false;
  Timer? _debounce;
  int _req = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_more && !_loadingMore && _scroll.position.extentAfter < 400) _load(more: true);
    });
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final id = ++_req;
    if (more) {
      _loadingMore = true;
    } else {
      setState(() => _gifs = null);
    }
    try {
      final term = _q.text.trim();
      final r = await Api.instance.get('/gifs', {if (term.isNotEmpty) 'q': term else 'tab': _tab, if (more) 'offset': _gifs?.length ?? 0});
      if (!mounted || id != _req) return;
      final list = (r['gifs'] as List).cast<Json>();
      setState(() {
        _gifs = more ? [...?_gifs, ...list] : list;
        _more = r['hasMore'] == true;
      });
    } catch (e) {
      if (!mounted || id != _req) return;
      setState(() => _gifs ??= []);
      toast(context, context.err(e));
    } finally {
      _loadingMore = false;
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _load);
  }

  void _setTab(String t) {
    if (_tab == t && _q.text.isEmpty) return;
    HapticFeedback.selectionClick();
    _q.clear();
    setState(() => _tab = t);
    _load();
  }

  void _pick(Json g) {
    HapticFeedback.selectionClick();
    Navigator.pop(context, {'url': g['url'], 'w': g['w'], 'h': g['h']});
  }

  void _options(Json g) {
    HapticFeedback.mediumImpact();
    final id = g['id'];
    final mine = g['mine'] == true;
    final pub = g['public'] == true;
    showActions(context, [
      if (_tab == 'recent' && _q.text.isEmpty)
        SheetAction(context.t('gif_remove_recent'), Icons.history_toggle_off_rounded, () async {
          await Api.instance.delete('/gifs/$id/recent');
          _load();
        }),
      if (mine)
        SheetAction(context.t(pub ? 'gif_make_private' : 'gif_make_public'), pub ? Icons.lock_outline_rounded : Icons.public_rounded, () async {
          await Api.instance.post('/gifs', {'url': g['url'], 'public': !pub});
          _load();
        }),
      if (mine)
        SheetAction(context.t('gif_delete'), Icons.delete_outline_rounded, () async {
          await Api.instance.delete('/gifs/$id');
          _load();
        }, danger: true),
      if (!mine)
        SheetAction(context.t('report'), Icons.flag_outlined, () async {
          await Api.instance.post('/report', {'type': 'gif', 'id': id, 'reason': 'gif'});
          if (mounted) toast(context, context.t('reported'));
        }, danger: true),
    ]);
  }

  /// Qurilmadan GIF qo'shish: fayl tanlanadi, teg va ko'rinishi so'raladi, so'ng yuklanadi
  Future<void> _add() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['gif', 'webp', 'mp4']);
    if (f == null || !mounted) return;
    final size = await f.length() ?? 0;
    if (size > kMaxGifMb * 1024 * 1024) {
      if (mounted) toast(context, context.t('gif_too_big', {'n': '$kMaxGifMb'}));
      return;
    }
    final ext = f.name.contains('.') ? f.name.split('.').last.toLowerCase() : '';
    if (!['gif', 'webp', 'mp4'].contains(ext)) {
      if (mounted) toast(context, context.t('gif_bad_type'));
      return;
    }
    final bytes = await f.xFile.readAsBytes();
    var w = 0, h = 0;
    if (ext != 'mp4') {
      try {
        final codec = await ui.instantiateImageCodec(bytes);
        final fr = await codec.getNextFrame();
        w = fr.image.width;
        h = fr.image.height;
        fr.image.dispose();
        codec.dispose();
      } catch (_) {
        if (mounted) toast(context, context.t('gif_bad_type'));
        return;
      }
    }
    if (!mounted) return;
    final res = await showGlassSheet<_AddResult>(context, (ctx) => _AddSheet(bytes: bytes, video: ext == 'mp4', name: f.name), plain: true);
    if (res == null || !mounted) return;
    setState(() => _adding = true);
    try {
      final mime = switch (ext) {
        'mp4' => 'video/mp4',
        'webp' => 'image/webp',
        _ => 'image/gif',
      };
      final up = await Api.instance.upload(bytes, mime);
      final url = up['url'] as String;
      if (ext == 'mp4') (w, h) = await _videoSize(url);
      final r = await Api.instance.post('/gifs', {'url': url, 'w': w, 'h': h, 'tags': res.tags, 'public': res.public});
      if (!mounted) return;
      final g = r['gif'] as Json;
      if (res.send) {
        _pick(g);
        return;
      }
      toast(context, context.t('gif_saved'));
      _q.clear();
      setState(() => _tab = 'recent');
      _load();
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  /// Videoning eni/bo'yi (chatda to'g'ri shaklda ko'rinishi uchun). Aniqlanmasa — 0.
  Future<(int, int)> _videoSize(String url) async {
    final c = VideoPlayerController.networkUrl(Uri.parse(Api.instance.media(url)));
    try {
      await c.initialize().timeout(const Duration(seconds: 12));
      return (c.value.size.width.round(), c.value.size.height.round());
    } catch (_) {
      return (0, 0);
    } finally {
      c.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _gifs;
    final searching = _q.text.trim().isNotEmpty;
    Widget body;
    if (list == null) {
      body = const Loader();
    } else if (list.isEmpty) {
      body = SingleChildScrollView(
        child: EmptyState(
          icon: Icons.gif_box_outlined,
          title: context.t(searching ? 'no_results' : (_tab == 'recent' ? 'gif_empty_recent' : 'gif_empty_popular')),
          subtitle: context.t('gif_empty_hint'),
          action: GlassButton(label: context.t('gif_add'), icon: Icons.add_rounded, expand: false, onTap: _add),
        ),
      );
    } else {
      body = GridView.builder(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 16),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 4, crossAxisSpacing: 4),
        itemCount: list.length,
        itemBuilder: (_, i) {
          final g = list[i];
          final url = '${g['url']}';
          return GestureDetector(
            onTap: () => _pick(g),
            onLongPress: () => _options(g),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // ro'yxatda videolar ijro etilmaydi (telefon qotmasligi uchun) — faqat birinchi kadri
                  GifView(url: url, play: false),
                  if (isGifVideo(url)) const Positioned(right: 5, bottom: 5, child: Icon(Icons.play_circle_fill_rounded, size: 18, color: Colors.white70)),
                ],
              ),
            ),
          );
        },
      );
    }
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.78,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: GlassField(
                    controller: _q,
                    hint: context.t('gif_search'),
                    prefix: Icon(Icons.search_rounded, color: context.fgMuted, size: 20),
                    onChanged: _onSearch,
                    textInputAction: TextInputAction.search,
                  ),
                ),
                const SizedBox(width: 8),
                _adding
                    ? const SizedBox(
                        width: 44,
                        height: 44,
                        child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2.2)),
                      )
                    : GlassIconButton(icon: Icons.add_rounded, onTap: _add),
              ],
            ),
          ),
          if (!searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Row(
                children: [
                  for (final (key, label) in [('recent', 'gifs_recent'), ('popular', 'popular')]) ...[
                    GestureDetector(
                      onTap: () => _setTab(key),
                      child: _tab == key
                          ? GlassPill(
                              radius: 14,
                              shadow: false,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                              child: Text(
                                context.t(label),
                                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: context.onPill),
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                              child: Text(
                                context.t(label),
                                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: context.fgMuted),
                              ),
                            ),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class _AddResult {
  const _AddResult(this.tags, this.public, this.send);
  final String tags;
  final bool public;
  final bool send;
}

/// Yangi GIF: ko'rinishi, teglar va "hammaga ko'rinsin" tanlovi
class _AddSheet extends StatefulWidget {
  const _AddSheet({required this.bytes, required this.video, required this.name});
  final Uint8List bytes;
  final bool video;
  final String name;
  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  final _tags = TextEditingController();
  bool _public = true;

  @override
  void dispose() {
    _tags.dispose();
    super.dispose();
  }

  void _done(bool send) => Navigator.pop(context, _AddResult(_tags.text.trim(), _public, send));

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.t('gif_add'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.fg),
          ),
          const SizedBox(height: 12),
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: widget.video
                  ? Container(
                      width: 200,
                      height: 140,
                      color: context.isDark ? Colors.white10 : Colors.black12,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.movie_outlined, size: 36, color: context.fg),
                          const SizedBox(height: 6),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Text(
                              widget.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: context.fgMuted),
                            ),
                          ),
                        ],
                      ),
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240, maxHeight: 200),
                      child: Image.memory(widget.bytes, fit: BoxFit.contain, gaplessPlayback: true),
                    ),
            ),
          ),
          const SizedBox(height: 14),
          GlassField(
            controller: _tags,
            hint: context.t('gif_tags_hint'),
            prefix: Icon(Icons.tag_rounded, color: context.fgMuted, size: 20),
            maxLength: 200,
          ),
          const SizedBox(height: 8),
          Glass(
            radius: 14,
            shadow: false,
            strength: 0.9,
            padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.t('gif_public'),
                        style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
                      ),
                      Text(context.t(_public ? 'gif_public_on' : 'gif_public_off'), style: TextStyle(fontSize: 12, color: context.fgMuted)),
                    ],
                  ),
                ),
                ShishaKalit(value: _public, onChanged: (v) => setState(() => _public = v)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          GlassButton(label: context.t('send'), icon: Icons.send_rounded, onTap: () => _done(true)),
          const SizedBox(height: 8),
          GlassButton(label: context.t('gif_save_only'), primary: false, onTap: () => _done(false)),
        ],
      ),
    );
  }
}
