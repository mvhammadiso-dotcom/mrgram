import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import 'common.dart';
import 'gif_picker.dart';
import 'glass.dart';

/// 24 soatlik zametkalar: avatar ustidagi fikr pufagi, chatlar tepasidagi qator,
/// zametka yozish oynasi (rang, emoji, GIF, joylashuv, kim ko'radi) va javob oynasi.

Color? noteColor(String hex) => hex.length == 7 ? Color(int.parse('FF${hex.substring(1)}', radix: 16)) : null;

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// Pufak ranglari (sahifalarga bo'lingan): mrgram aurora + monoxrom + yorqin
const kNotePalettes = <List<Color>>[
  [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF), Color(0xFFFF3B6B), Color(0xFFFF8A00), Color(0xFFFFD60A), Color(0xFF34C759)],
  [Color(0xFFFFFFFF), Color(0xFFE5E5EA), Color(0xFFAEAEB2), Color(0xFF636366), Color(0xFF3A3A3C), Color(0xFF1C1C1E), Color(0xFF000000), Color(0xFF7A5C3E)],
  [Color(0xFFB8FFF0), Color(0xFFB3ECFF), Color(0xFFC7D2FF), Color(0xFFE2CCFF), Color(0xFFFFCCD8), Color(0xFFFFDDB8), Color(0xFFFFF4B0), Color(0xFFCDF5D5)],
];

const kNoteEmojis = [
  '😀', '😂', '🥹', '😍', '🥰', '😎', '🤔', '😴', '😭', '😡', '🤯', '🥳', //
  '❤️', '🔥', '✨', '💯', '👀', '🙏', '👍', '👏', '💪', '🎉', '🎶', '🎧', //
  '☕', '🍕', '⚽', '🏀', '🎮', '📚', '💻', '✈️', '🌙', '☀️', '🌧️', '❄️', //
  '🌸', '🌊', '🏔️', '🚗', '🏠', '💼', '🎬', '📷', '🛌', '🏃', '🤝', '💭',
];

/// Fikr pufagi: rangli (yoki shisha) to'rtburchak + pastda ikkita kichik doiracha
class NoteBubble extends StatelessWidget {
  const NoteBubble({
    super.key,
    this.note,
    this.text,
    this.color = '',
    this.emoji = '',
    this.maxWidth = 96,
    this.fontSize = 11.5,
    this.maxLines = 2,
    this.child,
  });
  final Note? note;

  /// [note] bo'lmasa (masalan, "Zametka…" bo'sh pufagi yoki muharrir)
  final String? text;
  final String color;
  final String emoji;
  final double maxWidth;
  final double fontSize;
  final int maxLines;

  /// matn o'rniga (muharrirda — yozish maydoni)
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final bgc = noteColor(note?.color ?? color);
    final fg = bgc == null ? context.fg : (bgc.computeLuminance() > 0.55 ? Colors.black : Colors.white);
    final e = note?.emoji ?? emoji;
    final t = note?.text ?? text ?? '';
    final placeholder = note == null && (text == null || text!.isEmpty) && child == null;
    final body = Padding(
      padding: EdgeInsets.symmetric(horizontal: fontSize * 0.8, vertical: fontSize * 0.55),
      child:
          child ??
          Text.rich(
            TextSpan(
              children: [
                if (e.isNotEmpty)
                  TextSpan(
                    text: '$e ',
                    style: TextStyle(fontSize: fontSize * 1.15),
                  ),
                TextSpan(text: t.isEmpty ? context.t('note_add') : t),
              ],
            ),
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: placeholder ? context.fgMuted : fg,
              fontSize: fontSize,
              height: 1.2,
              fontWeight: placeholder ? FontWeight.w500 : FontWeight.w600,
            ),
          ),
    );
    final r = BorderRadius.circular(fontSize * 1.4);
    Widget box = bgc == null
        ? Glass(radius: fontSize * 1.4, shadow: true, strength: 1.3, child: body)
        : DecoratedBox(
            decoration: BoxDecoration(
              color: bgc,
              borderRadius: r,
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.18), blurRadius: 10, offset: const Offset(0, 3))],
            ),
            child: body,
          );
    box = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth, minWidth: fontSize * 3),
      child: box,
    );
    final dot = bgc ?? (context.isDark ? const Color(0xFF2C2C2E) : Colors.white);
    final d1 = fontSize * 0.62, d2 = fontSize * 0.36;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        box,
        Transform.translate(
          offset: Offset(-fontSize * 1.2, -d1 * 0.25),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _Dot(size: d1, color: dot),
              Transform.translate(
                offset: Offset(-d1 * 0.7, d2 * 0.1),
                child: _Dot(size: d2, color: dot),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot({required this.size, required this.color});
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: color,
      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.12), offset: Offset(0, 1))],
    ),
  );
}

/// Zametkadagi GIF avatar o'rnida turadi
class NoteAvatar extends StatelessWidget {
  const NoteAvatar({super.key, required this.user, this.gif = '', this.size = 64});
  final User user;
  final String gif;
  final double size;
  @override
  Widget build(BuildContext context) {
    if (gif.isEmpty) return Avatar(user: user, size: size, ring: 'none');
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: GifView(url: gif),
      ),
    );
  }
}

/// Chatlar tepasidagi qator: mening zametkam (birinchi), do'stlar zametkalari, so'ng onlayn bo'lganlar
class NotesRow extends StatelessWidget {
  const NotesRow({super.key, required this.mine, required this.notes, required this.online, required this.onChanged, required this.onOpenUser});
  final Note? mine;
  final List<Note> notes;

  /// zametkasi yo'q, hozir onlayn odamlar
  final List<User> online;
  final VoidCallback onChanged;
  final ValueChanged<User> onOpenUser;

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me!;
    final withNote = {for (final n in notes) n.user.id};
    return SizedBox(
      height: 142,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          _NoteTile(
            user: me,
            note: mine,
            label: context.t('your_note'),
            plus: mine == null,
            onTap: () async {
              if (mine == null) {
                if (await openNoteEditor(context) != null) onChanged();
              } else {
                await showNoteSheet(context, mine!, onChanged: onChanged);
              }
            },
          ),
          for (final n in notes)
            _NoteTile(
              user: n.user,
              note: n,
              onTap: () => showNoteSheet(context, n, onChanged: onChanged),
            ),
          for (final u in online)
            if (!withNote.contains(u.id)) _NoteTile(user: u, online: true, onTap: () => onOpenUser(u)),
        ],
      ),
    );
  }
}

class _NoteTile extends StatelessWidget {
  const _NoteTile({required this.user, this.note, this.label, this.plus = false, this.online = false, required this.onTap});
  final User user;
  final Note? note;
  final String? label;
  final bool plus;
  final bool online;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const av = 66.0, top = 50.0;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 88,
        child: Column(
          children: [
            SizedBox(
              height: top + av + 4,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  Positioned(
                    top: top,
                    child: NoteAvatar(user: user, gif: note?.gifUrl ?? '', size: av),
                  ),
                  if (online)
                    Positioned(
                      top: top + av - 16,
                      right: 14,
                      child: Container(
                        width: 15,
                        height: 15,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Brand.online,
                          border: Border.all(color: context.bg, width: 2.5),
                        ),
                      ),
                    ),
                  if (plus)
                    Positioned(
                      top: top + av - 22,
                      right: 10,
                      child: Container(
                        width: 24,
                        height: 24,
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(shape: BoxShape.circle, color: context.bg),
                        child: GlassPill(circle: true, shadow: false, child: Icon(Icons.add_rounded, size: 15, color: context.onPill)),
                      ),
                    ),
                  if (note != null || plus)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: av - 2,
                      child: Center(
                        child: NoteBubble(note: note, text: note == null ? '' : null),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            NameBadge(
              label ?? user.username,
              verified: label == null && user.verified,
              badgeSize: 11,
              style: TextStyle(fontSize: 12, color: label != null ? context.fgMuted : context.fg),
            ),
          ],
        ),
      ),
    );
  }
}

/// Zametkani ko'rish: katta pufak, javob yozish (chatga boradi) va yurakcha; o'zimniki bo'lsa — yangi / o'chirish
Future<void> showNoteSheet(BuildContext context, Note note, {VoidCallback? onChanged}) {
  return showGlassSheet(context, (ctx) => _NoteSheet(note: note, onChanged: onChanged));
}

class _NoteSheet extends StatefulWidget {
  const _NoteSheet({required this.note, this.onChanged});
  final Note note;
  final VoidCallback? onChanged;
  @override
  State<_NoteSheet> createState() => _NoteSheetState();
}

class _NoteSheetState extends State<_NoteSheet> {
  final _reply = TextEditingController();
  bool _sending = false;

  Note get n => widget.note;
  bool get _mine => n.user.id == AppScope.read(context).me?.id;

  @override
  void dispose() {
    _reply.dispose();
    super.dispose();
  }

  Future<void> _like() async {
    HapticFeedback.selectionClick();
    setState(() => n.liked = !n.liked);
    try {
      if (n.liked) {
        await Api.instance.post('/notes/${n.user.id}/like');
      } else {
        await Api.instance.delete('/notes/${n.user.id}/like');
      }
    } catch (e) {
      if (mounted) setState(() => n.liked = !n.liked);
    }
  }

  Future<void> _send() async {
    final t = _reply.text.trim();
    if (t.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await Api.instance.post('/notes/${n.user.id}/reply', {'text': t});
      if (!mounted) return;
      Navigator.pop(context);
      toast(context, context.t('note_sent'));
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        toast(context, context.err(e));
      }
    }
  }

  Future<void> _delete() async {
    try {
      await Api.instance.delete('/notes');
      if (!mounted) return;
      Navigator.pop(context);
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _new() async {
    final nav = Navigator.of(context);
    final ctx = nav.context;
    nav.pop();
    if (await openNoteEditor(ctx, from: n) != null) widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + mq.viewInsets.bottom * 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 6),
            NoteBubble(note: n, maxWidth: 260, fontSize: 16, maxLines: 4),
            const SizedBox(height: 2),
            GestureDetector(
              onTap: _mine ? null : () => openProfile(context, n.user.username),
              child: NoteAvatar(user: n.user, gif: n.gifUrl, size: 96),
            ),
            const SizedBox(height: 10),
            NameBadge(
              _mine ? context.t('your_note') : n.user.displayName,
              verified: !_mine && n.user.verified,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.fg),
            ),
            const SizedBox(height: 2),
            Text(
              [timeAgo(context, n.createdAt), if (n.location.isNotEmpty) '📍 ${n.location}'].join(' · '),
              style: TextStyle(fontSize: 12.5, color: context.fgMuted),
            ),
            const SizedBox(height: 16),
            if (_mine) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.favorite_rounded, size: 16, color: Brand.like),
                  const SizedBox(width: 4),
                  Text(
                    '${n.likeCount}',
                    style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(width: 14),
                  Icon(n.audience == 'close' ? Icons.stars_rounded : Icons.people_alt_rounded, size: 16, color: context.fgMuted),
                  const SizedBox(width: 4),
                  Text(context.t(n.audience == 'close' ? 'note_close' : 'note_mutual'), style: TextStyle(color: context.fgMuted, fontSize: 13)),
                ],
              ),
              const SizedBox(height: 16),
              GlassButton(label: context.t('note_new'), onTap: _new),
              const SizedBox(height: 8),
              GlassButton(label: context.t('note_delete'), primary: false, onTap: _delete),
            ] else
              Row(
                children: [
                  Expanded(
                    child: GlassField(
                      controller: _reply,
                      hint: context.t('note_reply_hint', {'u': n.user.username}),
                      onSubmitted: (_) => _send(),
                      textInputAction: TextInputAction.send,
                    ),
                  ),
                  const SizedBox(width: 8),
                  GlassIconButton(icon: n.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: n.liked ? Brand.like : null, onTap: _like),
                  const SizedBox(width: 4),
                  GlassIconButton(icon: _sending ? Icons.hourglass_top_rounded : Icons.send_rounded, onTap: _send),
                ],
              ),
            SizedBox(height: mq.viewInsets.bottom > 0 ? 4 : 0),
          ],
        ),
      ),
    );
  }
}

/// Zametka yozish oynasi. Natija — yangi zametka (bekor qilinsa null).
Future<Note?> openNoteEditor(BuildContext context, {Note? from}) => pushFull<Note>(context, NoteEditorScreen(from: from));

class NoteEditorScreen extends StatefulWidget {
  const NoteEditorScreen({super.key, this.from});
  final Note? from;
  @override
  State<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends State<NoteEditorScreen> {
  late final _text = TextEditingController(text: widget.from?.text ?? '');
  late String _color = widget.from?.color ?? '';
  late String _emoji = widget.from?.emoji ?? '';
  late Json? _gif = (widget.from?.gifUrl ?? '').isEmpty ? null : {'url': widget.from!.gifUrl, 'w': widget.from!.gifW, 'h': widget.from!.gifH};
  late String _location = widget.from?.location ?? '';
  late String _audience = widget.from?.audience ?? 'mutual';
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _canShare => (_text.text.trim().isNotEmpty || _gif != null) && !_saving;

  Future<void> _share() async {
    if (!_canShare) return;
    setState(() => _saving = true);
    try {
      final r = await Api.instance.post('/notes', {
        'text': _text.text.trim(),
        'color': _color,
        'emoji': _emoji,
        'gif': _gif,
        'location': _location,
        'audience': _audience,
      });
      if (!mounted) return;
      Navigator.pop(context, Note.fromJson(r['note'] as Json));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        toast(context, context.err(e));
      }
    }
  }

  Future<void> _pickColor() async {
    final c = await showGlassSheet<String>(context, (ctx) => _PaletteSheet(current: _color, text: _text.text.trim()));
    if (c != null && mounted) setState(() => _color = c);
  }

  Future<void> _pickEmoji() async {
    final e = await showGlassSheet<String>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final e in kNoteEmojis)
                    GestureDetector(
                      onTap: () => Navigator.pop(ctx, e),
                      child: Padding(
                        padding: const EdgeInsets.all(7),
                        child: Text(e, style: const TextStyle(fontSize: 28)),
                      ),
                    ),
                ],
              ),
              if (_emoji.isNotEmpty) ...[
                const SizedBox(height: 8),
                GlassButton(label: context.t('clear'), primary: false, onTap: () => Navigator.pop(ctx, '')),
              ],
            ],
          ),
        ),
      ),
    );
    if (e != null && mounted) setState(() => _emoji = e);
  }

  Future<void> _pickGif() async {
    final g = await pickGif(context);
    if (g != null && mounted) setState(() => _gif = g);
  }

  Future<void> _pickLocation() async {
    final c = TextEditingController(text: _location);
    final v = await showGlassSheet<String>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.of(ctx).viewInsets.bottom * 0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlassField(controller: c, hint: context.t('note_location_hint'), autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: GlassButton(label: context.t('clear'), primary: false, onTap: () => Navigator.pop(ctx, '')),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GlassButton(label: context.t('apply'), onTap: () => Navigator.pop(ctx, c.text.trim())),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    c.dispose();
    if (v != null && mounted) setState(() => _location = v.length > 80 ? v.substring(0, 80) : v);
  }

  Future<void> _pickAudience() async {
    await showActions(context, title: context.t('note_share_with'), [
      SheetAction(
        context.t('note_mutual'),
        Icons.people_alt_rounded,
        () => setState(() => _audience = 'mutual'),
        trailing: _audience == 'mutual' ? Icon(Icons.check_rounded, color: context.fg) : null,
      ),
      SheetAction(
        context.t('note_close'),
        Icons.stars_rounded,
        () => setState(() => _audience = 'close'),
        trailing: _audience == 'close' ? Icon(Icons.check_rounded, color: context.fg) : null,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me!;
    final bgc = noteColor(_color);
    final fg = bgc == null ? context.fg : (bgc.computeLuminance() > 0.55 ? Colors.black : Colors.white);
    return Scaffold(
      backgroundColor: context.bg,
      appBar: GlassTopBar(
        title: context.t('note_new'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: GestureDetector(
              onTap: _share,
              child: Opacity(
                opacity: _canShare ? 1 : 0.45,
                child: GlassPill(
                  radius: 18,
                  shadow: false,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Text(
                    context.t('share'),
                    style: TextStyle(color: context.onPill, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
          children: [
            Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  NoteBubble(
                    color: _color,
                    maxWidth: 260,
                    fontSize: 17,
                    child: SizedBox(
                      width: 200,
                      child: TextField(
                        controller: _text,
                        autofocus: widget.from == null,
                        maxLength: 60,
                        maxLines: 3,
                        minLines: 1,
                        textAlign: TextAlign.center,
                        onChanged: (_) => setState(() {}),
                        style: TextStyle(color: fg, fontSize: 17, fontWeight: FontWeight.w600),
                        cursorColor: fg,
                        decoration: InputDecoration(
                          hintText: context.t('note_hint'),
                          hintStyle: TextStyle(color: fg.withValues(alpha: 0.5)),
                          border: InputBorder.none,
                          filled: false,
                          isDense: true,
                          counterText: '',
                        ),
                      ),
                    ),
                  ),
                  // emoji nishoni pufak burchagida
                  Positioned(
                    right: -10,
                    top: -12,
                    child: GestureDetector(
                      onTap: _pickEmoji,
                      child: Container(
                        width: 34,
                        height: 34,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: context.isDark ? const Color(0xFF2C2C2E) : Colors.white,
                          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), offset: Offset(0, 1))],
                        ),
                        child: _emoji.isEmpty
                            ? Icon(Icons.add_reaction_outlined, size: 19, color: context.fg)
                            : Text(_emoji, style: const TextStyle(fontSize: 19)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Center(
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  NoteAvatar(user: me, gif: '${_gif?['url'] ?? ''}', size: 120),
                  if (_gif != null)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: GestureDetector(
                        onTap: () => setState(() => _gif = null),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(shape: BoxShape.circle, color: context.isDark ? const Color(0xFF2C2C2E) : Colors.white),
                          child: Icon(Icons.close_rounded, size: 17, color: context.fg),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (_location.isNotEmpty) ...[
              const SizedBox(height: 8),
              Center(
                child: Text('📍 $_location', style: TextStyle(color: context.fgMuted, fontSize: 13)),
              ),
            ],
            const SizedBox(height: 22),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _tool(Icons.palette_outlined, context.t('note_bubble'), _pickColor, swatch: bgc),
                _tool(Icons.gif_box_outlined, 'GIF', _pickGif),
                _tool(Icons.place_outlined, context.t('location'), _pickLocation),
                _tool(Icons.emoji_emotions_outlined, 'Emoji', _pickEmoji),
              ],
            ),
            const SizedBox(height: 26),
            GestureDetector(
              onTap: _pickAudience,
              child: Glass(
                radius: 18,
                shadow: false,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Icon(
                      _audience == 'close' ? Icons.stars_rounded : Icons.people_alt_rounded,
                      color: _audience == 'close' ? const Color(0xFF00E5B0) : context.fg,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(context.t('note_share_with'), style: TextStyle(fontSize: 12, color: context.fgMuted)),
                          Text(
                            context.t(_audience == 'close' ? 'note_close' : 'note_mutual'),
                            style: TextStyle(fontWeight: FontWeight.w600, color: context.fg),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: context.fgMuted),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              context.t('note_24h'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: context.fgMuted),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tool(IconData icon, String label, VoidCallback onTap, {Color? swatch}) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        children: [
          SizedBox(
            width: 52,
            height: 52,
            child: Glass(
              radius: 26,
              shadow: false,
              strength: 1.3,
              child: Center(
                child: swatch != null
                    ? Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: swatch,
                          border: Border.all(color: context.hairline),
                        ),
                      )
                    : Icon(icon, color: context.fg),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(label, style: TextStyle(fontSize: 11.5, color: context.fgMuted)),
        ],
      ),
    ),
  );
}

/// Pufak rangi: sahifalab varaqlanadigan palitralar, "Qo'llash" / "Tozalash"
class _PaletteSheet extends StatefulWidget {
  const _PaletteSheet({required this.current, this.text = ''});
  final String current;
  final String text;
  @override
  State<_PaletteSheet> createState() => _PaletteSheetState();
}

class _PaletteSheetState extends State<_PaletteSheet> {
  late String _sel = widget.current;
  int _page = 0;

  @override
  Widget build(BuildContext context) {
    final bgc = noteColor(_sel);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NoteBubble(color: _sel, text: widget.text.isEmpty ? context.t('note_hint') : widget.text, maxWidth: 220, fontSize: 15),
            const SizedBox(height: 16),
            SizedBox(
              height: 112,
              child: PageView(
                onPageChanged: (i) => setState(() => _page = i),
                children: [
                  for (final page in kNotePalettes)
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 14,
                      runSpacing: 14,
                      children: [
                        for (final c in page)
                          GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() => _sel = _hex(c));
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: c,
                                border: Border.all(
                                  color: bgc != null && _hex(c) == _sel ? context.fg : context.hairline,
                                  width: bgc != null && _hex(c) == _sel ? 3 : 1,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                ],
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < kNotePalettes.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 16 : 6,
                    height: 6,
                    decoration: BoxDecoration(borderRadius: BorderRadius.circular(3), color: i == _page ? context.fg : context.fgMuted.withValues(alpha: 0.4)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: GlassButton(label: context.t('clear'), primary: false, onTap: () => Navigator.pop(context, '')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GlassButton(label: context.t('apply'), onTap: () => Navigator.pop(context, _sel)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
