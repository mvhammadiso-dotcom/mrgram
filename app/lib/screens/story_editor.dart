import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/live_activity.dart';
import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/gallery.dart';
import '../ui/glass.dart';
import '../ui/picked_video.dart';
import '../ui/story_layers.dart';
import 'photo_editor.dart';
import 'search_people_screen.dart';

enum _Mode { none, text, draw }

/// Story muharriri: matn, chizish, @mention, havola, so'rovnoma, savol.
/// Qatlamlar media ustida alohida saqlanadi — rasm/video sifati buzilmaydi.
class StoryComposeScreen extends StatefulWidget {
  const StoryComposeScreen({super.key, required this.media});
  final Picked media;
  @override
  State<StoryComposeScreen> createState() => _StoryComposeScreenState();
}

class _StoryComposeScreenState extends State<StoryComposeScreen> {
  late Picked _picked = widget.media;
  final _layers = <StoryLayer>[];

  /// hamkor mualliflar: tasdiqlashsa story ularda ham chiqadi
  List<User> _collabs = const [];
  _Mode _mode = _Mode.none;
  bool _busy = false;

  /// o'ngdagi asboblar ustunida yozuvlar ochiqmi
  bool _toolsOpen = false;
  Size _canvas = Size.zero;

  // ---- matn ----
  final _text = TextEditingController();
  final _textFocus = FocusNode();
  StoryLayer? _editing;

  /// matnda "@ni..." yozilayotganda — mos odamlar (bosilsa nik to'ldiriladi va belgilanadi)
  List<User> _suggest = const [];
  int _suggestReq = 0;
  String _textColor = '#FFFFFF';
  int _textBg = 0, _textFont = 0, _textAlign = 0;

  // ---- chizish ----
  Color _brush = Colors.white;
  double _brushW = 0.012;
  bool _neon = false;
  StoryLayer? _stroke;
  int _strokeTick = 0;

  // ---- sudrash ----
  StoryLayer? _drag;
  bool _overTrash = false;
  double _startS = 1, _startR = 0;

  @override
  void dispose() {
    _text.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  Future<void> _share({required bool closeFriends}) async {
    if (_busy) return;
    setState(() => _busy = true);
    final liveTitle = context.t('live_story_title');
    final liveDone = context.t('live_done');
    LiveActivity.progress(liveTitle, context.t('live_uploading'));
    try {
      final m = _picked;
      final r = await Api.instance.upload(m.bytes, m.mime);
      String? thumb;
      if (m.isVideo && m.thumb != null) {
        thumb = (await Api.instance.upload(m.thumb!, 'image/jpeg'))['url'] as String?;
      }
      await Api.instance.post('/stories', {
        'url': r['url'],
        'kind': r['kind'],
        'closeFriends': closeFriends,
        'thumb': ?thumb,
        if (_layers.isNotEmpty) 'layers': _layers.map((l) => l.toJson()).toList(),
        if (_collabs.isNotEmpty) 'collabs': _collabs.map((u) => u.username).toList(),
      });
      LiveActivity.done(liveDone, 'Story');
      if (!mounted) return;
      AppScope.read(context).bumpFeed();
      Navigator.pop(context, true);
    } catch (e) {
      LiveActivity.cancel();
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ======================= matn =======================
  void _startText([StoryLayer? l]) {
    HapticFeedback.selectionClick();
    _editing = l;
    _text.text = l?.text ?? '';
    _textColor = l?.colorHex ?? '#FFFFFF';
    _textBg = l?.bg ?? 0;
    _textFont = l?.font ?? 0;
    _textAlign = l?.align ?? 0;
    setState(() => _mode = _Mode.text);
    WidgetsBinding.instance.addPostFrameCallback((_) => _textFocus.requestFocus());
  }

  /// Kursor oldidagi so'z "@..." bo'lsa — odamlarni qidirish
  Future<void> _onTextChanged() async {
    final sel = _text.selection.baseOffset;
    final before = sel < 0 ? _text.text : _text.text.substring(0, sel.clamp(0, _text.text.length));
    final m = RegExp(r'@([A-Za-z0-9._]{1,30})$').firstMatch(before);
    final req = ++_suggestReq;
    if (m == null) {
      if (_suggest.isNotEmpty) setState(() => _suggest = const []);
      return;
    }
    try {
      final r = await Api.instance.get('/search', {'q': '@${m.group(1)}'});
      final list = ((r['users'] as List?) ?? const []).cast<Json>().map(User.fromJson).where((u) => u.followStatus != 'self').take(8).toList();
      if (mounted && req == _suggestReq) setState(() => _suggest = list);
    } catch (_) {}
  }

  void _completeMention(User u) {
    final sel = _text.selection.baseOffset < 0 ? _text.text.length : _text.selection.baseOffset;
    final before = _text.text.substring(0, sel);
    final after = _text.text.substring(sel);
    final start = before.lastIndexOf('@');
    if (start < 0) return;
    final next = '${before.substring(0, start)}@${u.username} ';
    _text.value = TextEditingValue(
      text: '$next$after',
      selection: TextSelection.collapsed(offset: next.length),
    );
    setState(() => _suggest = const []);
  }

  void _commitText() {
    _suggest = const [];
    final t = _text.text.trim();
    final l = _editing;
    if (l != null && t.isEmpty) {
      _layers.remove(l);
    } else if (t.isNotEmpty) {
      final target = l ?? (StoryLayer.text(t)..y = 0.4);
      target
        ..text = t
        ..colorHex = _textColor
        ..bg = _textBg
        ..font = _textFont
        ..align = _textAlign;
      if (l == null) _layers.add(target);
    }
    _textFocus.unfocus();
    setState(() {
      _editing = null;
      _mode = _Mode.none;
    });
  }

  // ======================= chizish =======================
  void _drawStart(Offset p) {
    final l = StoryLayer.draw(toHex(_brush), _brushW, neon: _neon)..addPoint(p.dx / _canvas.width, p.dy / _canvas.height);
    _layers.add(l);
    setState(() => _stroke = l);
  }

  void _drawMove(Offset p) {
    final l = _stroke;
    if (l == null) return;
    final pts = l.pts;
    final nx = p.dx / _canvas.width, ny = p.dy / _canvas.height;
    // juda yaqin nuqtalar tashlab yuboriladi (hajm kichik bo'lsin)
    if (pts.length >= 2) {
      final dx = nx - pts[pts.length - 2], dy = ny - pts[pts.length - 1];
      if (dx * dx + dy * dy < 0.003 * 0.003) return;
    }
    if (pts.length >= 2900) return;
    l.addPoint(nx, ny);
    setState(() => _strokeTick++);
  }

  void _undoStroke() {
    final i = _layers.lastIndexWhere((l) => l.t == 'draw');
    if (i >= 0) setState(() => _layers.removeAt(i));
  }

  // ======================= stikerlar =======================
  Future<void> _stickers() async {
    final hasPoll = _layers.any((l) => l.t == 'poll'), hasQ = _layers.any((l) => l.t == 'question');
    final pick = await showGlassSheet<String>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 16),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            alignment: WrapAlignment.center,
            children: [
              _stickerChip(ctx, 'mention', Icons.alternate_email_rounded, ctx.t('st_mention')),
              _stickerChip(ctx, 'collab', Icons.group_add_outlined, ctx.t('collaborators')),
              _stickerChip(ctx, 'link', Icons.link_rounded, ctx.t('st_link')),
              if (!hasPoll) _stickerChip(ctx, 'poll', Icons.poll_outlined, ctx.t('st_poll')),
              if (!hasQ) _stickerChip(ctx, 'question', Icons.help_outline_rounded, ctx.t('st_question')),
            ],
          ),
        ),
      ),
    );
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'mention':
        await _mention();
      case 'collab':
        await _pickCollabs();
      case 'link':
        final v = await _form([context.t('link_url'), context.t('link_label')], hints: ['https://', context.t('optional')]);
        if (v == null) return;
        var url = v[0].trim();
        if (url.isEmpty) return;
        if (!url.startsWith(RegExp(r'https?://', caseSensitive: false))) url = 'https://$url';
        if (Uri.tryParse(url)?.host.contains('.') != true) {
          if (mounted) toast(context, context.t('bad_link'));
          return;
        }
        setState(() => _layers.add(StoryLayer.link(url, v[1].trim())));
      case 'poll':
        final v = await _form(
          [context.t('poll_question'), '${context.t('option')} 1', '${context.t('option')} 2', '${context.t('option')} 3', '${context.t('option')} 4'],
          hints: [context.t('poll_question_hint'), context.t('yes'), context.t('no'), context.t('optional'), context.t('optional')],
        );
        if (v == null || !mounted) return;
        final opts = v.skip(1).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
        if (opts.length < 2) {
          opts
            ..clear()
            ..addAll([context.t('yes'), context.t('no')]);
        }
        setState(() => _layers.add(StoryLayer.poll(v[0].trim(), opts)));
      case 'question':
        final v = await _form([context.t('st_question')], initial: [context.t('ask_me')]);
        if (v == null || v[0].trim().isEmpty) return;
        setState(() => _layers.add(StoryLayer.question(v[0].trim())));
    }
  }

  Future<void> _mention() async {
    final u = await push<User>(context, const SearchPeopleScreen());
    if (u != null && mounted) setState(() => _layers.add(StoryLayer.mention(u.username)));
  }

  Future<void> _pickCollabs() async {
    final r = await push<List<User>>(context, SearchPeopleScreen(multi: true, title: context.t('invite_collab'), initial: _collabs));
    if (r != null && mounted) setState(() => _collabs = r.take(5).toList());
  }

  Widget _stickerChip(BuildContext ctx, String id, IconData icon, String label) => GestureDetector(
    onTap: () => Navigator.pop(ctx, id),
    child: Container(
      width: 150,
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
      child: Column(
        children: [
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (r) => const LinearGradient(colors: [Color(0xFF00E5B0), Color(0xFF3A63FF), Color(0xFF8A3DFF)]).createShader(r),
            child: Icon(icon, size: 28),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w800, fontSize: 13.5),
          ),
        ],
      ),
    ),
  );

  /// Bir nechta maydonli kichik forma (pastdan chiqadi)
  Future<List<String>?> _form(List<String> labels, {List<String>? hints, List<String>? initial}) {
    final ctrls = [for (var i = 0; i < labels.length; i++) TextEditingController(text: initial != null && i < initial.length ? initial[i] : '')];
    return showGlassSheet<List<String>>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < labels.length; i++) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 4),
                  child: Text(
                    labels[i],
                    style: TextStyle(color: ctx.fgMuted, fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
                GlassField(
                  controller: ctrls[i],
                  hint: hints != null && i < hints.length ? hints[i] : null,
                  autofocus: i == 0,
                  maxLength: i == 0 ? 80 : 30,
                  textInputAction: i == labels.length - 1 ? TextInputAction.done : TextInputAction.next,
                ),
              ],
              const SizedBox(height: 12),
              GlassButton(label: ctx.t('add'), onTap: () => Navigator.pop(ctx, ctrls.map((c) => c.text).toList())),
            ],
          ),
        ),
      ),
    );
  }

  // ======================= sudrash / kattalashtirish / aylantirish =======================
  bool _inTrash(Offset global) {
    final size = MediaQuery.of(context).size;
    return global.dy > size.height - 150 && (global.dx - size.width / 2).abs() < 70;
  }

  Widget _editable(StoryLayer l, Widget child) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: l.t == 'text' ? () => _startText(l) : null,
    onScaleStart: (d) {
      _startS = l.s;
      _startR = l.r;
      setState(() {
        _drag = l;
        // ustiga chiqarish
        _layers
          ..remove(l)
          ..add(l);
      });
    },
    onScaleUpdate: (d) {
      l
        ..x = l.x + d.focalPointDelta.dx / _canvas.width
        ..y = l.y + d.focalPointDelta.dy / _canvas.height;
      if (d.pointerCount > 1) {
        l
          ..s = _startS * d.scale
          ..r = _startR + d.rotation;
      }
      final over = _inTrash(d.focalPoint);
      if (over != _overTrash) HapticFeedback.selectionClick();
      setState(() => _overTrash = over);
    },
    onScaleEnd: (_) {
      setState(() {
        if (_overTrash) _layers.remove(l);
        _drag = null;
        _overTrash = false;
      });
    },
    child: child,
  );

  Widget _layerWidget(StoryLayer l) => switch (l.t) {
    'text' => StoryTextLayer(layer: l),
    'mention' => StoryMentionLayer(layer: l),
    'link' => StoryLinkLayer(layer: l),
    'poll' => StoryPollLayer(layer: l),
    'question' => StoryQuestionLayer(layer: l),
    _ => const SizedBox.shrink(),
  };

  // ======================= UI =======================
  Widget _round(IconData icon, VoidCallback onTap, {bool active = false}) => GestureDetector(
    onTap: onTap,
    child: LiquidPress(
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? Colors.white : Colors.black.withValues(alpha: 0.32),
          border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
        ),
        child: Icon(icon, size: 22, color: active ? Colors.black : Colors.white),
      ),
    ),
  );

  /// O'ngdagi asboblar ustuni: pastdagi o'q bosilsa har birining nomi chiqadi
  Widget _toolColumn() {
    final tools = <(IconData, String, VoidCallback)>[
      (Icons.text_fields_rounded, context.t('tool_text'), () => _startText()),
      (Icons.add_reaction_outlined, context.t('tool_stickers'), _stickers),
      (Icons.brush_rounded, context.t('tool_draw'), () => setState(() => _mode = _Mode.draw)),
      (Icons.alternate_email_rounded, context.t('tool_mention'), _mention),
      (Icons.group_add_outlined, context.t('collaborators'), _pickCollabs),
      if (!_picked.isVideo) (Icons.tune_rounded, context.t('tool_edit'), _editPhoto),
    ];
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 6)];
    Widget row(IconData icon, String? label, VoidCallback onTap) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerRight,
              child: label == null
                  ? const SizedBox(height: 44)
                  : Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Text(
                        label,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14.5, shadows: shadow),
                      ),
                    ),
            ),
            _round(icon, onTap),
          ],
        ),
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final t in tools) row(t.$1, _toolsOpen ? t.$2 : null, t.$3),
        GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _toolsOpen = !_toolsOpen);
          },
          child: SizedBox(
            width: 44,
            height: 30,
            child: AnimatedRotation(
              turns: _toolsOpen ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              child: const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white, size: 30, shadows: shadow),
            ),
          ),
        ),
      ],
    );
  }

  Widget _palette(Color current, ValueChanged<Color> onPick) => SizedBox(
    height: 40,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        for (final c in storyPalette)
          GestureDetector(
            onTap: () {
              HapticFeedback.selectionClick();
              onPick(c);
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              margin: const EdgeInsets.symmetric(horizontal: 4),
              width: toHex(c) == toHex(current) ? 34 : 28,
              height: toHex(c) == toHex(current) ? 34 : 28,
              decoration: BoxDecoration(
                color: c,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: toHex(c) == toHex(current) ? 3 : 2),
                boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 4)],
              ),
            ),
          ),
      ],
    ),
  );

  Future<void> _editPhoto() async {
    final r = await editPhoto(context, _picked);
    if (r != null && mounted) setState(() => _picked = r);
  }

  Widget _media() {
    final m = _picked;
    // video joyida aylanib ijro etiladi
    if (m.isVideo) return PickedVideo(key: ObjectKey(m), media: m, blurBackground: true);
    final img = m.bytes;
    // asl shakl va o'lchamda (kesilmaydi); atrofi — shu rasmning xira nusxasi
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.memory(img, cacheWidth: 24, fit: BoxFit.cover, filterQuality: FilterQuality.medium, gaplessPlayback: true),
        const ColoredBox(color: Color(0x47000000)),
        Image.memory(img, fit: BoxFit.contain, gaplessPlayback: true),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final strokes = _layers.where((l) => l.t == 'draw').toList();
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: buildTheme(Brightness.dark),
        child: PopScope(
          canPop: _mode == _Mode.none,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (_mode == _Mode.text) _commitText();
            if (_mode == _Mode.draw) setState(() => _mode = _Mode.none);
          },
          child: Scaffold(
            backgroundColor: Colors.black,
            resizeToAvoidBottomInset: false,
            body: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: StoryCanvas(
                    builder: (context, size) {
                      _canvas = size;
                      return Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fill(child: _media()),
                          Positioned.fill(
                            child: IgnorePointer(
                              child: CustomPaint(painter: StrokesPainter(strokes, repaintKey: _strokeTick)),
                            ),
                          ),
                          for (final l in _layers)
                            if (l.t != 'draw' && l != _editing)
                              PlacedLayer(
                                layer: l,
                                canvas: size,
                                child: AnimatedOpacity(
                                  duration: const Duration(milliseconds: 120),
                                  opacity: _drag == l && _overTrash ? 0.45 : 1,
                                  child: _mode == _Mode.none ? _editable(l, _layerWidget(l)) : IgnorePointer(child: _layerWidget(l)),
                                ),
                              ),
                          if (_mode == _Mode.draw)
                            Positioned.fill(
                              child: GestureDetector(
                                onPanStart: (d) => _drawStart(d.localPosition),
                                onPanUpdate: (d) => _drawMove(d.localPosition),
                                onPanEnd: (_) => setState(() => _stroke = null),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                if (_mode == _Mode.none) ..._mainControls(mq),
                if (_mode == _Mode.draw) ..._drawControls(mq),
                if (_mode == _Mode.text) _textEditor(mq),
                // o'chirish savati (sudralayotganda)
                if (_drag != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: mq.padding.bottom + 40,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutBack,
                        width: _overTrash ? 70 : 54,
                        height: _overTrash ? 70 : 54,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _overTrash ? Brand.like : Colors.black.withValues(alpha: 0.45),
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(Icons.delete_outline_rounded, color: Colors.white, size: 28),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _mainControls(MediaQueryData mq) => [
    if (_drag == null)
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Row(
              children: [
                _round(Icons.arrow_back_ios_new_rounded, () => Navigator.pop(context)),
                if (_collabs.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: GestureDetector(
                      onTap: _pickCollabs,
                      child: MediaGlass(
                        radius: 18,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.group_rounded, size: 16, color: Colors.white),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                _collabs.map((u) => u.username).join(', '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 60),
              ],
            ),
          ),
        ),
      ),
    if (_drag == null)
      Positioned(
        top: 0,
        right: 0,
        child: SafeArea(
          bottom: false,
          child: Padding(padding: const EdgeInsets.fromLTRB(0, 6, 10, 0), child: _toolColumn()),
        ),
      ),
    if (_drag == null)
      Positioned(
        left: 12,
        right: 12,
        bottom: mq.padding.bottom + 14,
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
                      if (_busy)
                        SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: context.onPill))
                      else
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
                          maxLines: 1,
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
  ];

  List<Widget> _drawControls(MediaQueryData mq) => [
    Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
          child: Row(
            children: [
              _round(Icons.undo_rounded, _undoStroke),
              const SizedBox(width: 8),
              _round(Icons.auto_awesome_rounded, () => setState(() => _neon = !_neon), active: _neon),
              const Spacer(),
              GestureDetector(
                onTap: () => setState(() => _mode = _Mode.none),
                child: GlassPill(
                  height: 40,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Center(
                    child: Text(
                      context.t('done'),
                      style: TextStyle(color: context.onPill, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    // qalinlik
    Positioned(
      left: 4,
      top: mq.size.height * 0.28,
      height: mq.size.height * 0.34,
      child: RotatedBox(
        quarterTurns: 3,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white30,
            thumbColor: Colors.white,
            overlayColor: Colors.white12,
          ),
          child: Slider(value: _brushW, min: 0.004, max: 0.045, onChanged: (v) => setState(() => _brushW = v)),
        ),
      ),
    ),
    Positioned(left: 0, right: 0, bottom: mq.padding.bottom + 16, child: _palette(_brush, (c) => setState(() => _brush = c))),
  ];

  Widget _textEditor(MediaQueryData mq) {
    final preview = StoryLayer.text(_text.text.isEmpty ? ' ' : _text.text, color: _textColor, bg: _textBg, font: _textFont)..align = _textAlign;
    final light = preview.color.computeLuminance() > 0.5;
    final fg = _textBg == 1 ? (light ? Colors.black : Colors.white) : preview.color;
    final scale = _canvas.width / storyDesignWidth;
    return Positioned.fill(
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.5),
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                  child: Row(
                    children: [
                      _round(Icons.font_download_outlined, () => setState(() => _textFont = (_textFont + 1) % 4)),
                      const SizedBox(width: 8),
                      _round(
                        _textBg == 0 ? Icons.format_color_text_rounded : Icons.format_color_fill_rounded,
                        () => setState(() => _textBg = (_textBg + 1) % 3),
                        active: _textBg != 0,
                      ),
                      const SizedBox(width: 8),
                      _round(switch (_textAlign) {
                        1 => Icons.format_align_left_rounded,
                        2 => Icons.format_align_right_rounded,
                        _ => Icons.format_align_center_rounded,
                      }, () => setState(() => _textAlign = (_textAlign + 1) % 3)),
                      const Spacer(),
                      GestureDetector(
                        onTap: _commitText,
                        child: GlassPill(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          child: Center(
                            child: Text(
                              context.t('done'),
                              style: TextStyle(color: context.onPill, fontWeight: FontWeight.w800),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Container(
                        padding: _textBg == 0 ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: _textBg == 0
                            ? null
                            : BoxDecoration(
                                color: _textBg == 1 ? preview.color : Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(10),
                              ),
                        child: IntrinsicWidth(
                          child: TextField(
                            controller: _text,
                            focusNode: _textFocus,
                            maxLength: 300,
                            maxLines: null,
                            textAlign: preview.align == 1
                                ? TextAlign.left
                                : preview.align == 2
                                ? TextAlign.right
                                : TextAlign.center,
                            cursorColor: fg,
                            style: storyFont(_textFont, color: fg, size: 28 * (scale == 0 ? 1 : scale)),
                            decoration: const InputDecoration(border: InputBorder.none, counterText: '', isDense: true, contentPadding: EdgeInsets.zero),
                            onChanged: (_) {
                              setState(() {});
                              _onTextChanged();
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                if (_suggest.isNotEmpty)
                  SizedBox(
                    height: 46,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      children: [
                        for (final u in _suggest)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onTap: () => _completeMention(u),
                              child: MediaGlass(
                                radius: 20,
                                padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Avatar(user: u, size: 28, ring: 'none'),
                                    const SizedBox(width: 6),
                                    NameBadge(
                                      u.username,
                                      verified: u.verified,
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                Padding(padding: const EdgeInsets.only(bottom: 10), child: _palette(preview.color, (c) => setState(() => _textColor = toHex(c)))),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
