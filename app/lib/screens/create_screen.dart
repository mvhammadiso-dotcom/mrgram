import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'search_people_screen.dart';

enum CreateMode { post, story, reel }

Future<void> openCreate(BuildContext context, {CreateMode initialMode = CreateMode.post}) {
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => CreateScreen(initialMode: initialMode)),
  );
}

class _Picked {
  _Picked(this.bytes, this.mime, this.isVideo);
  final Uint8List bytes;
  final String mime;
  final bool isVideo;
  int w = 0;
  int h = 0;
}

class CreateScreen extends StatefulWidget {
  const CreateScreen({super.key, this.initialMode = CreateMode.post});
  final CreateMode initialMode;
  @override
  State<CreateScreen> createState() => _CreateScreenState();
}

class _CreateScreenState extends State<CreateScreen> {
  late CreateMode _mode = widget.initialMode;
  final List<_Picked> _media = [];
  final _caption = TextEditingController();
  final _location = TextEditingController();
  List<User> _tagged = [];
  bool _hideLikes = false;
  bool _commentsOff = false;
  bool _closeFriends = false;
  bool _busy = false;
  double _progress = 0;
  int _page = 0;

  int get _maxItems => _mode == CreateMode.post ? 10 : 1;

  Future<_Picked> _read(XFile x) async {
    final bytes = await x.readAsBytes();
    final mime = x.mimeType ?? mimeFromName(x.name);
    final video = mime.startsWith('video/');
    final p = _Picked(bytes, mime, video);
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

  Future<void> _pick(ImageSource source, {bool video = false}) async {
    final picker = ImagePicker();
    final files = <XFile>[];
    try {
      if (source == ImageSource.camera) {
        final x = video || _mode == CreateMode.reel
            ? await picker.pickVideo(source: source, maxDuration: const Duration(seconds: 90))
            : await picker.pickImage(source: source, maxWidth: 2160, imageQuality: 88);
        if (x != null) files.add(x);
      } else if (_mode == CreateMode.reel || video) {
        final x = await picker.pickVideo(source: source, maxDuration: const Duration(minutes: 3));
        if (x != null) files.add(x);
      } else if (_mode == CreateMode.post) {
        files.addAll(await picker.pickMultipleMedia(maxWidth: 2160, imageQuality: 88, limit: _maxItems - _media.length));
      } else {
        final x = await picker.pickMedia(maxWidth: 2160, imageQuality: 88);
        if (x != null) files.add(x);
      }
    } catch (e) {
      if (mounted) toast(context, context.err(e));
      return;
    }
    if (files.isEmpty) return;
    final picked = await Future.wait(files.map(_read));
    if (!mounted) return;
    setState(() {
      if (_maxItems == 1) _media.clear();
      _media.addAll(picked.take(_maxItems - _media.length));
    });
  }

  Future<void> _share() async {
    if (_media.isEmpty) return;
    if (_mode == CreateMode.reel && !_media.first.isVideo) {
      toast(context, context.t('e_reel_needs_video'));
      return;
    }
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      final uploaded = <Map<String, dynamic>>[];
      for (var i = 0; i < _media.length; i++) {
        final m = _media[i];
        final r = await Api.instance.upload(m.bytes, m.mime);
        uploaded.add({'url': r['url'], 'kind': r['kind'], 'w': m.w, 'h': m.h});
        if (mounted) setState(() => _progress = (i + 1) / (_media.length + 1));
      }
      if (_mode == CreateMode.story) {
        await Api.instance.post('/stories', {
          'url': uploaded.first['url'],
          'kind': uploaded.first['kind'],
          'caption': _caption.text.trim(),
          'closeFriends': _closeFriends,
        });
      } else {
        await Api.instance.post('/posts', {
          'type': _mode == CreateMode.reel ? 'reel' : 'post',
          'media': uploaded,
          'caption': _caption.text.trim(),
          'location': _location.text.trim(),
          'tagged': _tagged.map((u) => u.username).toList(),
          'likesHidden': _hideLikes,
          'commentsOff': _commentsOff,
        });
      }
      if (!mounted) return;
      AppScope.read(context).bumpFeed();
      Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _modeSwitch() {
    final modes = [
      (CreateMode.post, context.t('post'), Icons.grid_on_rounded),
      (CreateMode.story, context.t('story'), Icons.auto_awesome_rounded),
      (CreateMode.reel, context.t('reels'), Icons.smart_display_outlined),
    ];
    return Glass(
      radius: 24,
      padding: const EdgeInsets.all(4),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (final m in modes)
          GestureDetector(
            onTap: _busy
                ? null
                : () => setState(() {
                      _mode = m.$1;
                      if (_media.length > _maxItems) _media.removeRange(_maxItems, _media.length);
                      _page = 0;
                    }),
            child: SelectPill(
              selected: _mode == m.$1,
              radius: 20,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(children: [
                Icon(m.$3, size: 16, color: context.pillFg(_mode == m.$1)),
                const SizedBox(width: 6),
                Text(m.$2, style: TextStyle(fontWeight: FontWeight.w600, color: context.pillFg(_mode == m.$1))),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _preview() {
    final aspect = _mode == CreateMode.post
        ? (_media.first.w > 0 ? (_media.first.w / _media.first.h).clamp(0.8, 1.91) : 1.0)
        : 9 / 16;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * (_mode == CreateMode.post ? 0.5 : 0.55)),
        child: AspectRatio(
          aspectRatio: aspect.toDouble(),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Stack(fit: StackFit.expand, children: [
              PageView.builder(
                itemCount: _media.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, i) {
                  final m = _media[i];
                  if (m.isVideo) {
                    return Container(
                      color: Colors.black,
                      child: const Center(child: Icon(Icons.play_circle_fill_rounded, color: Colors.white, size: 64)),
                    );
                  }
                  return Image.memory(m.bytes, fit: BoxFit.cover);
                },
              ),
              if (_media.length > 1)
                Positioned(
                  top: 10,
                  right: 10,
                  child: Glass(
                    radius: 14,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text('${_page + 1}/${_media.length}',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
                ),
              Positioned(
                top: 10,
                left: 10,
                child: GestureDetector(
                  onTap: () => setState(() {
                    _media.removeAt(_page.clamp(0, _media.length - 1));
                    _page = 0;
                  }),
                  child: const Glass(radius: 18, padding: EdgeInsets.all(6), child: Icon(Icons.close_rounded, color: Colors.white, size: 20)),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _pickers() {
    return Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
      GlassButton(
        label: context.t('gallery'),
        icon: Icons.photo_library_outlined,
        expand: false,
        primary: _media.isEmpty,
        onTap: () => _pick(ImageSource.gallery),
      ),
      GlassButton(label: context.t('camera'), icon: Icons.photo_camera_outlined, expand: false, primary: false,
          onTap: () => _pick(ImageSource.camera)),
      if (_mode != CreateMode.reel)
        GlassButton(label: context.t('video'), icon: Icons.videocam_outlined, expand: false, primary: false,
            onTap: () => _pick(ImageSource.camera, video: true)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (_mode) {
      CreateMode.post => context.t('new_post'),
      CreateMode.story => context.t('new_story'),
      CreateMode.reel => context.t('new_reel'),
    };
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        title: title,
        leading: GlassIconButton(icon: Icons.close_rounded, onTap: _busy ? null : () => Navigator.pop(context)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: GlassButton(
              label: context.t('share'),
              expand: false,
              height: 36,
              loading: _busy,
              onTap: _media.isEmpty ? null : _share,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context), 14, 40),
        children: [
          Center(child: _modeSwitch()),
          const SizedBox(height: 14),
          if (_busy) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: _progress == 0 ? null : _progress, minHeight: 4),
            ),
            const SizedBox(height: 6),
            Center(child: Text(context.t('posting'), style: TextStyle(color: context.fgMuted))),
            const SizedBox(height: 10),
          ],
          if (_media.isEmpty)
            Glass(
              radius: 30,
              padding: const EdgeInsets.symmetric(vertical: 50, horizontal: 20),
              child: Column(children: [
                Icon(
                  _mode == CreateMode.reel ? Icons.smart_display_outlined : Icons.add_photo_alternate_outlined,
                  size: 64,
                  color: context.fg,
                ),
                const SizedBox(height: 12),
                Text(context.t('select_media'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: context.fg)),
                const SizedBox(height: 18),
                _pickers(),
              ]),
            )
          else ...[
            _preview(),
            if (_mode == CreateMode.post && _media.length < _maxItems)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Center(
                  child: TextButton.icon(
                    onPressed: () => _pick(ImageSource.gallery),
                    icon: const Icon(Icons.add_rounded),
                    label: Text(context.t('add_more')),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            GlassField(controller: _caption, hint: context.t('caption_hint'), maxLines: 6, maxLength: _mode == CreateMode.story ? 300 : 2200),
            const SizedBox(height: 12),
            Glass(
              radius: 24,
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                if (_mode != CreateMode.story) ...[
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
                ] else
                  SwitchListTile(
                    secondary: const Icon(Icons.stars_rounded, color: Color(0xFF10B981)),
                    title: Text(context.t('close_friends_only'), style: TextStyle(color: context.fg)),
                    value: _closeFriends,
                    onChanged: (v) => setState(() => _closeFriends = v),
                  ),
              ]),
            ),
          ],
        ],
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
      final r = await Api.instance.patch('/posts/${widget.post.id}', {
        'caption': _caption.text.trim(),
        'location': _location.text.trim(),
      });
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
      appBar: GlassTopBar(title: context.t('edit_info'), actions: [
        Padding(
          padding: const EdgeInsets.only(right: 6),
          child: GlassButton(label: context.t('done'), expand: false, height: 36, loading: _busy, onTap: _save),
        ),
      ]),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context), 14, 40),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: AspectRatio(aspectRatio: m.aspect, child: m.isVideo ? VideoThumb(url: m.url) : NetImage(m.url)),
          ),
          const SizedBox(height: 12),
          GlassField(controller: _location, hint: context.t('location'), prefix: Icon(Icons.place_outlined, color: context.fgMuted)),
          const SizedBox(height: 10),
          GlassField(controller: _caption, hint: context.t('caption_hint'), maxLines: 8, maxLength: 2200),
        ],
      ),
    );
  }
}
