import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/realtime.dart';
import '../ui/chat_attachments.dart';
import '../ui/chat_media.dart';
import '../ui/gif_picker.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'chat_details.dart';
import 'story_viewer.dart';

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.conversation});
  final Conversation conversation;
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late Conversation _conv = widget.conversation;
  final List<Message> _messages = [];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  bool _loading = true;
  bool _more = true;
  bool _sending = false;
  Message? _replyTo;

  /// Tahrirlanayotgan o'z xabari (yozish maydonida uning matni turadi)
  Message? _editing;
  final Map<int, int> _readBy = {}; // userId -> lastRead
  DateTime? _otherTyping;
  int? _typingUid;
  DateTime _lastTypingSent = DateTime(2000);
  late final StreamSubscription<RtEvent> _sub;
  Timer? _typingTimer;
  Timer? _expiryTick;

  // ---- ovozli xabar ----
  final _voice = VoiceRecorder();
  bool _recording = false;
  bool _recLocked = false;
  bool _holdActive = false;
  double _recDx = 0;
  final _micKey = GlobalKey();

  /// yozish paneli balandligi: xabarlar ro'yxati uning ostidan o'tadi (panel shaffof shisha)
  double _composerH = 84;

  int get _me => AppScope.read(context).me!.id;

  @override
  void initState() {
    super.initState();
    AppState.openChatId = _conv.id;
    _load();
    _sub = Realtime.instance.stream.listen(_onEvent);
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _loadOlder();
    });
    _input.addListener(_onTyping);
    // yo'qoladigan xabarlar: muddati o'tgani ochiq chatdan ham yo'qoladi
    _expiryTick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted && _messages.any((m) => m.expired)) setState(() => _messages.removeWhere((m) => m.expired));
    });
  }

  @override
  void dispose() {
    if (AppState.openChatId == _conv.id) AppState.openChatId = null;
    _sub.cancel();
    _typingTimer?.cancel();
    _expiryTick?.cancel();
    _voice.dispose();
    super.dispose();
  }

  void _onEvent(RtEvent e) {
    if (!mounted) return;
    final cid = (e.data['conversationId'] as num?)?.toInt() ?? ((e.data['message'] as Map?)?['conversationId'] as num?)?.toInt();
    if (cid != _conv.id) return;
    switch (e.event) {
      case 'message':
        final m = Message.fromJson(e.data['message'] as Json);
        if (e.data['conversation'] is Map && m.kind == 'system') {
          setState(() => _conv = Conversation.fromJson((e.data['conversation'] as Map).cast<String, dynamic>()));
        }
        if (_messages.any((x) => x.id == m.id)) return;
        setState(() {
          _messages.insert(0, m);
          if (m.userId != _me) _otherTyping = null;
        });
        if (m.userId != _me) _markRead();
      case 'message_update':
        final m = Message.fromJson(e.data['message'] as Json);
        final i = _messages.indexWhere((x) => x.id == m.id);
        // qaytarib olingan xabar izsiz yo'qoladi
        if (i >= 0) setState(() => m.kind == 'deleted' ? _messages.removeAt(i) : _messages[i] = m);
      case 'typing':
        setState(() {
          _otherTyping = DateTime.now();
          _typingUid = (e.data['userId'] as num?)?.toInt();
        });
        _typingTimer?.cancel();
        _typingTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _otherTyping = null);
        });
      case 'read':
        setState(() => _readBy[(e.data['userId'] as num).toInt()] = (e.data['lastRead'] as num).toInt());
    }
  }

  void _onTyping() {
    if (_input.text.isEmpty) return;
    final now = DateTime.now();
    if (now.difference(_lastTypingSent).inSeconds >= 2) {
      _lastTypingSent = now;
      Realtime.instance.send('typing', {'conversationId': _conv.id});
    }
    setState(() {});
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/dm/${_conv.id}/messages');
      final c = await Api.instance.get('/dm/${_conv.id}');
      if (!mounted) return;
      setState(() {
        _conv = Conversation.fromJson(c['conversation'] as Json);
        for (final m in _conv.members) {
          _readBy[m.id] = (((c['conversation'] as Json)['members'] as List).cast<Json>().firstWhere((x) => x['id'] == m.id)['lastRead'] as num?)?.toInt() ?? 0;
        }
        _messages
          ..clear()
          ..addAll((r['messages'] as List).cast<Json>().map(Message.fromJson).toList().reversed);
        _more = _messages.length >= 50;
        _loading = false;
      });
      _markRead();
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadOlder() async {
    if (!_more || _messages.isEmpty || _loading) return;
    _more = false;
    final r = await Api.instance.get('/dm/${_conv.id}/messages', {'before': _messages.last.id});
    final older = (r['messages'] as List).cast<Json>().map(Message.fromJson).toList().reversed.toList();
    if (mounted) {
      setState(() {
        _messages.addAll(older);
        _more = older.length >= 50;
      });
    }
  }

  /// "5 daq oldin onlayn edi"
  static String _lastSeen(BuildContext context, int ms) {
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ms));
    if (d.inMinutes < 1) return context.t('last_seen_now');
    if (d.inDays > 7) return context.t('last_seen_long');
    return context.t('last_seen_ago', {'t': timeAgo(context, ms)});
  }

  void _markRead() => Api.instance.post('/dm/${_conv.id}/read').ignore();

  Future<void> _saveEdit() async {
    final m = _editing!;
    final t = _input.text.trim();
    if (t.isEmpty) return;
    setState(() => _sending = true);
    try {
      final r = await Api.instance.patch('/dm/${_conv.id}/messages/${m.id}', {'text': t});
      final nm = Message.fromJson(r['message'] as Json);
      if (!mounted) return;
      _input.clear();
      setState(() {
        final i = _messages.indexWhere((x) => x.id == m.id);
        if (i >= 0) _messages[i] = nm;
        _editing = null;
      });
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _startEdit(Message m) {
    setState(() {
      _editing = m;
      _replyTo = null;
      _input.text = m.text;
      _input.selection = TextSelection.collapsed(offset: m.text.length);
    });
  }

  void _cancelEdit() {
    setState(() => _editing = null);
    _input.clear();
  }

  Future<void> _forward(Message m) async {
    final n = await showGlassSheet<int>(context, (ctx) => _ForwardSheet(message: m), full: true);
    if (n != null && n > 0 && mounted) toast(context, context.t('forwarded_n', {'n': '$n'}));
  }

  Future<void> _send({String kind = 'text', String? text, String? mediaUrl, Json? meta, int viewLimit = 0}) async {
    if (_editing != null && kind == 'text' && text == null) return _saveEdit();
    final t = text ?? _input.text.trim();
    if (kind == 'text' && t.isEmpty) return;
    setState(() => _sending = true);
    try {
      final r = await Api.instance.post('/dm/${_conv.id}/messages', {
        'kind': kind,
        'text': t,
        'mediaUrl': ?mediaUrl,
        'meta': ?meta,
        if (viewLimit > 0) 'viewLimit': viewLimit,
        if (_replyTo != null) 'replyTo': _replyTo!.id,
      });
      final m = Message.fromJson(r['message'] as Json);
      if (kind == 'text') _input.clear();
      setState(() {
        if (!_messages.any((x) => x.id == m.id)) _messages.insert(0, m);
        _replyTo = null;
      });
      if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// Kamera (bosish — rasm, bosib turish — video) yoki galereya: yuborishdan oldin ko'rish rejimi tanlanadi
  Future<void> _sendMedia(ImageSource source) async {
    final c = source == ImageSource.camera ? await openChatCamera(context) : await pickChatMedia(context);
    if (c == null || !mounted) return;
    setState(() => _sending = true);
    try {
      final up = await Api.instance.upload(c.media.bytes, c.media.mime);
      await _send(kind: up['kind'] == 'video' ? 'video' : 'image', text: '', mediaUrl: up['url'] as String, viewLimit: c.viewLimit);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
      if (mounted) setState(() => _sending = false);
    }
  }

  // ---------- ovozli xabar: bosib turib yozish (qo'yib yuborsa — yuboriladi) yoki bir bosib yozish ----------
  Future<void> _voiceStart({bool locked = false}) async {
    if (_recording || _sending) return;
    FocusScope.of(context).unfocus();
    final ok = await _voice.start();
    if (!mounted) return;
    if (!ok) return toast(context, context.t('mic_denied'));
    setState(() {
      _recording = true;
      _recLocked = locked;
      _recDx = 0;
    });
    // barmoq yozish boshlanguncha qo'yib yuborilgan bo'lsa
    if (!locked && !_holdActive) _voiceStop();
  }

  Future<void> _voiceStop({bool send = true}) async {
    if (!_recording) return;
    setState(() {
      _recording = false;
      _recLocked = false;
      _recDx = 0;
    });
    if (!send) {
      HapticFeedback.lightImpact();
      return _voice.cancel();
    }
    final r = await _voice.stop();
    if (r == null || !mounted) return;
    setState(() => _sending = true);
    try {
      final up = await Api.instance.upload(r.bytes, r.mime);
      await _send(kind: 'voice', text: '', mediaUrl: up['url'] as String, meta: {'dur': r.durMs, 'wave': r.wave});
    } catch (e) {
      if (mounted) {
        toast(context, context.err(e));
        setState(() => _sending = false);
      }
    }
  }

  /// Yozish panelidagi bir qatorli balandlik — barcha tugmalar shu bo'yicha tekislanadi
  static const double _barH = 46;

  Widget _barIcon(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: LiquidPress(
      grow: 0.16,
      child: SizedBox(
        width: 38,
        height: _barH,
        child: Center(child: Glyph3D(icon, size: 24)),
      ),
    ),
  );

  Widget _micButton() {
    final active = _recording && !_recLocked;
    return KeyedSubtree(
      key: _micKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _voiceStart(locked: true),
        onLongPressStart: (_) {
          _holdActive = true;
          _voiceStart();
        },
        onLongPressMoveUpdate: (d) {
          if (!_recording || _recLocked) return;
          final o = d.offsetFromOrigin;
          if (o.dx < -110) {
            _holdActive = false;
            _voiceStop(send: false);
          } else if (o.dy < -70) {
            HapticFeedback.selectionClick();
            setState(() => _recLocked = true);
          } else {
            setState(() => _recDx = math.min(0, o.dx));
          }
        },
        onLongPressEnd: (_) {
          _holdActive = false;
          if (_recording && !_recLocked) _voiceStop();
        },
        child: AnimatedScale(
          scale: active ? 1.35 : 1,
          duration: const Duration(milliseconds: 160),
          child: Container(
            width: 40,
            height: _barH,
            decoration: active
                ? const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [Color(0xFF00B8FF), Color(0xFF8A3DFF)]),
                  )
                : null,
            child: active ? const Icon(Icons.mic_rounded, color: Colors.white, size: 24) : Glyph3D(Icons.mic_none_rounded, size: 25),
          ),
        ),
      ),
    );
  }

  /// Biriktirish: galereya, fayl, joylashuv
  void _attach() {
    HapticFeedback.selectionClick();
    showGlassSheet(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (final (icon, label, run) in [
                (Icons.photo_library_rounded, 'gallery', () => _sendMedia(ImageSource.gallery)),
                (Icons.gif_rounded, 'gif', _sendGif),
                (Icons.insert_drive_file_rounded, 'file', _sendFile),
                (Icons.place_rounded, 'location', _sendLocation),
              ])
                GestureDetector(
                  onTap: () {
                    Navigator.pop(ctx);
                    run();
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 58,
                        height: 58,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF)],
                          ),
                        ),
                        child: Icon(icon, color: Colors.white, size: 26),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        ctx.t(label),
                        style: TextStyle(color: ctx.fg, fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _sendGif() async {
    final g = await pickGif(context);
    if (g == null || !mounted) return;
    await _send(kind: 'gif', text: '', mediaUrl: g['url'] as String, meta: {'w': g['w'] ?? 0, 'h': g['h'] ?? 0});
  }

  Future<void> _sendFile() async {
    try {
      setState(() => _sending = true);
      final f = await pickAndUploadFile(context);
      if (f == null) {
        if (mounted) setState(() => _sending = false);
        return;
      }
      await _send(kind: 'file', text: '', mediaUrl: f['url'] as String, meta: {'name': f['name'], 'size': f['size']});
    } catch (e) {
      if (mounted) {
        toast(context, context.err(e));
        setState(() => _sending = false);
      }
    }
  }

  Future<void> _sendLocation() async {
    setState(() => _sending = true);
    final p = await currentPosition(context);
    if (!mounted) return;
    setState(() => _sending = false);
    if (p == null) return;
    final ok = await showGlassSheet<bool>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ctx.t('send_location_q'),
                textAlign: TextAlign.center,
                style: TextStyle(color: ctx.fg, fontWeight: FontWeight.w700, fontSize: 16),
              ),
              const SizedBox(height: 4),
              Text(
                ctx.t('accuracy_m', {'n': '${p.accuracy.round()}'}),
                textAlign: TextAlign.center,
                style: TextStyle(color: ctx.fgMuted, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Center(
                child: LocationBubble(lat: p.latitude, lng: p.longitude, width: 300),
              ),
              const SizedBox(height: 14),
              GlassButton(label: ctx.t('send'), icon: Icons.send_rounded, onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        ),
      ),
    );
    if (ok == true && mounted) await _send(kind: 'location', text: '', meta: {'lat': p.latitude, 'lng': p.longitude});
  }

  Future<void> _react(Message m, String emoji) async {
    final mine = m.reactions.where((r) => r['userId'] == _me).toList();
    final remove = mine.isNotEmpty && mine.first['emoji'] == emoji;
    try {
      final r = await Api.instance.post('/dm/${_conv.id}/messages/${m.id}/react', {'emoji': remove ? '' : emoji});
      final nm = Message.fromJson(r['message'] as Json);
      final i = _messages.indexWhere((x) => x.id == m.id);
      if (i >= 0 && mounted) setState(() => _messages[i] = nm);
    } catch (_) {}
  }

  void _messageMenu(Message m) {
    if (m.kind == 'deleted' || m.kind == 'system') return;
    HapticFeedback.mediumImpact();
    showGlassSheet(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final e in ['❤️', '😂', '😮', '😢', '😡', '👍'])
                    GestureDetector(
                      onTap: () {
                        Navigator.pop(ctx);
                        _react(m, e);
                      },
                      child: Text(e, style: const TextStyle(fontSize: 32)),
                    ),
                ],
              ),
            ),
            ListTile(
              leading: Icon(Icons.reply_rounded, color: ctx.fg),
              title: Text(ctx.t('reply'), style: TextStyle(color: ctx.fg)),
              onTap: () {
                Navigator.pop(ctx);
                setState(() => _replyTo = m);
              },
            ),
            if (m.kind == 'gif' || (m.kind == 'image' && m.mediaUrl.toLowerCase().endsWith('.gif')))
              ListTile(
                leading: Icon(Icons.gif_box_outlined, color: ctx.fg),
                title: Text(ctx.t('save_gif'), style: TextStyle(color: ctx.fg)),
                onTap: () {
                  Navigator.pop(ctx);
                  saveGif(context, m.mediaUrl, m.meta);
                },
              ),
            if (['text', 'image', 'video', 'voice', 'post', 'file', 'location', 'gif'].contains(m.kind))
              ListTile(
                leading: Icon(Icons.shortcut_rounded, color: ctx.fg),
                title: Text(ctx.t('forward'), style: TextStyle(color: ctx.fg)),
                onTap: () {
                  Navigator.pop(ctx);
                  _forward(m);
                },
              ),
            if (m.userId == _me && m.kind == 'text')
              ListTile(
                leading: Icon(Icons.edit_outlined, color: ctx.fg),
                title: Text(ctx.t('edit'), style: TextStyle(color: ctx.fg)),
                onTap: () {
                  Navigator.pop(ctx);
                  _startEdit(m);
                },
              ),
            if (m.text.isNotEmpty)
              ListTile(
                leading: Icon(Icons.copy_rounded, color: ctx.fg),
                title: Text(ctx.t('copy'), style: TextStyle(color: ctx.fg)),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: m.text));
                  Navigator.pop(ctx);
                },
              ),
            if (m.userId == _me)
              ListTile(
                leading: const Icon(Icons.undo_rounded, color: Brand.like),
                title: Text(ctx.t('unsend'), style: const TextStyle(color: Brand.like)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await Api.instance.delete('/dm/${_conv.id}/messages/${m.id}');
                  if (mounted) setState(() => _messages.removeWhere((x) => x.id == m.id));
                },
              ),
          ],
        ),
      ),
    );
  }

  void _openDetails() {
    FocusScope.of(context).unfocus();
    push(context, ChatDetailsScreen(conversation: _conv, onChanged: (c) => mounted ? setState(() => _conv = c) : null));
  }

  User? _member(int id) => _conv.members.where((u) => u.id == id).firstOrNull;

  /// Xabar so'rovi: qabul qilmaguncha javob yozib bo'lmaydi
  Future<void> _acceptRequest() async {
    try {
      final r = await Api.instance.post('/dm/${_conv.id}/accept');
      if (mounted) setState(() => _conv = Conversation.fromJson(r['conversation'] as Json));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _deleteRequest() async {
    final ok = await confirmDialog(context, context.t('delete_request_q'), context.t('delete'), context.t('cancel'));
    if (!ok) return;
    await Api.instance.delete('/dm/${_conv.id}').catchError((_) => <String, dynamic>{});
    if (mounted) Navigator.pop(context);
  }

  Future<void> _blockRequest(User u) async {
    final ok = await confirmDialog(context, context.t('block_q', {'u': u.username}), context.t('block'), context.t('cancel'));
    if (!ok) return;
    await Api.instance.post('/users/${u.username}/block').catchError((_) => <String, dynamic>{});
    await Api.instance.delete('/dm/${_conv.id}').catchError((_) => <String, dynamic>{});
    if (mounted) Navigator.pop(context);
  }

  Widget _requestBar(User? other) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
        child: Glass(
          radius: 26,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.t('request_title', {'u': other?.username ?? _conv.displayTitle}),
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: context.fg),
              ),
              const SizedBox(height: 4),
              Text(
                context.t('request_hint'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: context.fgMuted),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  if (other != null) ...[
                    Expanded(
                      child: GlassButton(label: context.t('block'), primary: false, danger: true, height: 38, onTap: () => _blockRequest(other)),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: GlassButton(label: context.t('delete'), primary: false, height: 38, onTap: _deleteRequest),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GlassButton(label: context.t('accept'), height: 38, onTap: _acceptRequest),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me!;
    final other = !_conv.isGroup && _conv.members.isNotEmpty ? _conv.members.first : null;
    // "Ko'rildi" belgisi qo'yiladigan oxirgi o'z xabarim
    final othersRead = _conv.members.isEmpty ? 0 : _conv.members.map((u) => _readBy[u.id] ?? 0).reduce((a, b) => a < b ? a : b);
    final lastMine = _messages.where((m) => m.userId == me.id).firstOrNull;
    // yo'qoladigan xabarlar: muddati o'tganlari darhol yashiriladi
    final msgs = _messages.any((m) => m.expiresAt > 0) ? _messages.where((m) => !m.expired).toList() : _messages;
    return ChatThemeScope(
      theme: _conv.theme,
      child: Scaffold(
        // yuqorida umumiy fon yo'q: orqaga, suhbatdosh nomi va info — alohida suzuvchi shisha bo'laklar,
        // xabarlar ularning ostidan ko'rinib o'tadi
        extendBodyBehindAppBar: true,
        appBar: GlassTopBar(
          titlePadding: EdgeInsets.fromLTRB(other != null ? 4 : 12, 0, 16, 0),
          titleWidget: GestureDetector(
            onTap: _openDetails,
            behavior: HitTestBehavior.opaque,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (other != null) Avatar(user: other, size: 36) else Icon(Icons.group_rounded, color: context.fg),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      NameBadge(
                        _conv.displayTitle,
                        verified: _conv.titleVerified,
                        style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
                      ),
                      if (_otherTyping != null)
                        Text(
                          context.t('typing'),
                          style: TextStyle(fontSize: 12, color: context.fgMuted, fontStyle: FontStyle.italic),
                        )
                      else if (other?.online ?? false)
                        Text(context.t('online'), style: TextStyle(fontSize: 12, color: context.fgMuted))
                      else if (other?.lastSeen != null)
                        Text(_lastSeen(context, other!.lastSeen!), style: TextStyle(fontSize: 12, color: context.fgMuted))
                      else if (other != null)
                        Text(other.username, style: TextStyle(fontSize: 12, color: context.fgMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // "i": shaxsiy chatda — akkaunt haqida (qachon ochilgan), guruhda — chat tafsilotlari
          actions: [GlassIconButton(icon: Icons.info_outline_rounded, onTap: () => other != null ? showAccountAbout(context, other) : _openDetails())],
        ),
        body: Stack(
          children: [
            Positioned.fill(
              child: _loading
                  ? const Loader()
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: EdgeInsets.fromLTRB(10, topInset(context) + 8, 10, _composerH + 6),
                      // suhbatdosh yozayotganda — eng pastda uch nuqtali "yozmoqda" pufakchasi
                      itemCount: msgs.length + 1 + (_otherTyping != null ? 1 : 0),
                      itemBuilder: (_, j) {
                        final off = _otherTyping != null ? 1 : 0;
                        if (off == 1 && j == 0) return _TypingBubble(user: _member(_typingUid ?? -1) ?? other);
                        final i = j - off;
                        if (i == msgs.length) {
                          return other == null ? const SizedBox(height: 20) : _ChatHeader(user: other);
                        }
                        final m = msgs[i];
                        final prev = i + 1 < msgs.length ? msgs[i + 1] : null;
                        final showTime = prev == null || m.createdAt - prev.createdAt > 30 * 60 * 1000;
                        final mine = m.userId == me.id;
                        return Column(
                          children: [
                            if (showTime)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                child: Text(_fmtTime(m.createdAt), style: TextStyle(fontSize: 12, color: context.fgMuted)),
                              ),
                            if (m.kind == 'system')
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                child: Text(
                                  _systemText(m),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(fontSize: 12, color: context.fgMuted),
                                ),
                              )
                            else
                              _Bubble(
                                m: m,
                                mine: mine,
                                sender: _conv.isGroup && !mine && (prev == null || prev.userId != m.userId) ? _member(m.userId) : null,
                                onLongPress: () => _messageMenu(m),
                                onDoubleTap: () => _react(m, '❤️'),
                                onSwipeReply: () => setState(() => _replyTo = m),
                                onShareLocation: _sendLocation,
                              ),
                            if (lastMine != null && m.id == lastMine.id && i == 0 && othersRead >= m.id)
                              Align(
                                alignment: Alignment.centerRight,
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 6, top: 2),
                                  child: Text(context.t('seen'), style: TextStyle(fontSize: 11, color: context.fgMuted)),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
            ),
            // ---- yozish paneli: xabarlar ustida suzadi (orqasi shaffof liquid glass, qora fon yo'q) ----
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _SizeReporter(
                onSize: (s) {
                  if ((s.height - _composerH).abs() > 0.5) setState(() => _composerH = s.height);
                },
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_conv.pending)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 2, 24, 4),
                        child: Text(
                          context.t('pending_hint', {'u': other?.username ?? ''}),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: context.fgMuted),
                        ),
                      ),
                    if (_conv.request) _requestBar(other) else _composer(context),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _systemText(Message m) => systemMessageText(context, m, _conv.members);

  Widget _composer(BuildContext context) {
    final empty = _input.text.trim().isEmpty;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_editing != null)
              Glass(
                radius: 16,
                blur: 16,
                grouped: true,
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                child: Row(
                  children: [
                    Icon(Icons.edit_outlined, size: 18, color: context.fg),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.t('editing_message'),
                            style: TextStyle(color: context.fg, fontSize: 12.5, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            _editing!.text,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: context.fgMuted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.close_rounded, size: 18, color: context.fgMuted),
                      onPressed: _cancelEdit,
                    ),
                  ],
                ),
              ),
            if (_replyTo != null)
              Glass(
                radius: 16,
                blur: 16,
                grouped: true,
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                child: Row(
                  children: [
                    Icon(Icons.reply_rounded, size: 18, color: context.fg),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        kindLabel(context, _replyTo!.kind, _replyTo!.text, _replyTo!.meta),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: context.fg),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(Icons.close_rounded, size: 18, color: context.fgMuted),
                      onPressed: () => setState(() => _replyTo = null),
                    ),
                  ],
                ),
              ),
            // bosib turib yozilayotganda: yuqoriga surilsa — qulflanadi (qo'l bo'shaydi)
            if (_recording && !_recLocked)
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.only(right: 6, bottom: 6),
                  child: Glass(
                    radius: 18,
                    blur: 14,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock_outline_rounded, size: 18, color: context.fg),
                        Icon(Icons.keyboard_arrow_up_rounded, size: 18, color: context.fgMuted),
                      ],
                    ),
                  ),
                ),
              ),
            Glass(
              radius: 28,
              blur: 22,
              grouped: true,
              strength: 1.1,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (_recording)
                    Expanded(
                      child: VoiceRecordingBar(
                        recorder: _voice,
                        locked: _recLocked,
                        dragDx: _recDx,
                        onCancel: () => _voiceStop(send: false),
                        onSend: _voiceStop,
                      ),
                    )
                  else ...[
                    GestureDetector(
                      onTap: () => _sendMedia(ImageSource.camera),
                      child: SizedBox(
                        width: 46,
                        height: _barH,
                        child: Center(
                          child: SizedBox(
                            width: 38,
                            height: 38,
                            child: GlassPill(circle: true, shadow: false, child: Icon(Icons.photo_camera_rounded, color: context.onPill, size: 20)),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        minLines: 1,
                        maxLines: 5,
                        // qator balandligi qat'iy (20 px) va ustidan/ostidan teng 13 px — matn ham, "Xabar yozing" ham
                        // har qanday shriftda tugmalar bilan bir chiziqda, aniq o'rtada turadi
                        style: TextStyle(color: context.fg, fontSize: 15.5, height: 1.3),
                        strutStyle: const StrutStyle(fontSize: 15.5, height: 1.3, forceStrutHeight: true),
                        textCapitalization: TextCapitalization.sentences,
                        decoration: InputDecoration(
                          hintText: context.t('type_message'),
                          hintMaxLines: 1,
                          hintStyle: TextStyle(color: context.fgMuted, fontSize: 15.5, height: 1.3, overflow: TextOverflow.ellipsis),
                          border: InputBorder.none,
                          filled: false,
                          contentPadding: const EdgeInsets.fromLTRB(6, (_barH - 15.5 * 1.3) / 2, 6, (_barH - 15.5 * 1.3) / 2),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                  if (_recording)
                    (_recLocked ? const SizedBox.shrink() : _micButton())
                  else if (_sending)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else if (empty && _editing == null) ...[
                    // GIF — faqat "+" ichida
                    _barIcon(Icons.add_circle_outline_rounded, _attach),
                    _barIcon(Icons.photo_outlined, () => _sendMedia(ImageSource.gallery)),
                    _micButton(),
                  ] else if (_editing != null)
                    IconButton(
                      onPressed: _saveEdit,
                      icon: Icon(Icons.check_circle_rounded, color: context.fg, size: 30),
                    )
                  else
                    TextButton(
                      onPressed: () => _send(),
                      child: Text(context.t('send'), style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _fmtTime(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final hm = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    if (d.year == now.year && d.month == now.month && d.day == now.day) return hm;
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year} $hm';
  }
}

/// "Yozmoqda..." — suhbatdosh avatari va sakrab turuvchi uch nuqta
class _TypingBubble extends StatefulWidget {
  const _TypingBubble({this.user});
  final User? user;
  @override
  State<_TypingBubble> createState() => _TypingBubbleState();
}

class _TypingBubbleState extends State<_TypingBubble> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (widget.user != null) ...[Avatar(user: widget.user!, size: 26, ring: 'none'), const SizedBox(width: 6)],
          Semantics(
            label: context.t('typing'),
            child: Glass(
              radius: 20,
              shadow: false,
              child: SizedBox(
                width: 58,
                height: 36,
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) => Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var k = 0; k < 3; k++)
                        Builder(
                          builder: (context) {
                            // har nuqta biroz kechikib sakraydi
                            final t = ((_c.value - k * 0.16) % 1.0);
                            final up = t < 0.4 ? Curves.easeInOut.transform(1 - (t - 0.2).abs() / 0.2) : 0.0;
                            return Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.symmetric(horizontal: 2.5),
                              transform: Matrix4.translationValues(0, -4 * up, 0),
                              decoration: BoxDecoration(
                                color: context.fg.withValues(alpha: 0.35 + 0.5 * up),
                                shape: BoxShape.circle,
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Xabarni uzatish: chatlar ro'yxatidan bir nechtasini tanlash
class _ForwardSheet extends StatefulWidget {
  const _ForwardSheet({required this.message});
  final Message message;
  @override
  State<_ForwardSheet> createState() => _ForwardSheetState();
}

class _ForwardSheetState extends State<_ForwardSheet> {
  List<Conversation>? _convs;
  final Set<int> _picked = {};
  final _q = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Api.instance
        .get('/dm')
        .then((r) {
          if (mounted) setState(() => _convs = (r['conversations'] as List).cast<Json>().map(Conversation.fromJson).toList());
        })
        .catchError((_) {
          if (mounted) setState(() => _convs = []);
        });
  }

  Future<void> _send() async {
    if (_picked.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await Api.instance.post('/dm/forward', {'messageId': widget.message.id, 'conversationIds': _picked.toList()});
      if (mounted) Navigator.pop(context, (r['count'] as num?)?.toInt() ?? _picked.length);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, context.err(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final term = _q.text.trim().toLowerCase();
    final list = (_convs ?? [])
        .where((c) => term.isEmpty || c.displayTitle.toLowerCase().contains(term) || c.members.any((u) => u.username.contains(term)))
        .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text(
            context.t('forward_to'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.fg),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: GlassField(
            controller: _q,
            radius: 22,
            hint: context.t('search'),
            prefix: Icon(Icons.search_rounded, color: context.fgMuted),
            onChanged: (_) => setState(() {}),
          ),
        ),
        Flexible(
          child: _convs == null
              ? const Padding(padding: EdgeInsets.all(30), child: Loader())
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final c = list[i];
                    final on = _picked.contains(c.id);
                    return ListTile(
                      onTap: () => setState(() => on ? _picked.remove(c.id) : _picked.add(c.id)),
                      leading: c.isGroup || c.members.isEmpty
                          ? CircleAvatar(
                              radius: 22,
                              backgroundColor: context.fgMuted.withValues(alpha: 0.2),
                              child: Icon(Icons.group_rounded, color: context.fg),
                            )
                          : Avatar(user: c.members.first, size: 44, ring: 'none'),
                      title: NameBadge(
                        c.displayTitle,
                        verified: c.titleVerified,
                        style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
                      ),
                      trailing: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 150),
                        child: Icon(
                          on ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                          key: ValueKey(on),
                          color: on ? context.fg : context.fgMuted,
                        ),
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: GlassButton(
              label: _picked.isEmpty ? context.t('send') : '${context.t('send')} · ${_picked.length}',
              loading: _busy,
              onTap: _picked.isEmpty ? null : _send,
            ),
          ),
        ),
      ],
    );
  }
}

class _ChatHeader extends StatelessWidget {
  const _ChatHeader({required this.user});
  final User user;
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Avatar(user: user, size: 76),
          const SizedBox(height: 10),
          NameBadge(
            user.displayName,
            verified: user.verified,
            badgeSize: 17,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: context.fg),
          ),
          Text('${user.username} · mrgram', style: TextStyle(color: context.fgMuted)),
          const SizedBox(height: 12),
          GlassButton(label: context.t('profile'), primary: false, expand: false, height: 36, onTap: () => openProfile(context, user.username)),
        ],
      ),
    );
  }
}

class _Bubble extends StatefulWidget {
  const _Bubble({
    required this.m,
    required this.mine,
    required this.onLongPress,
    required this.onDoubleTap,
    required this.onSwipeReply,
    this.sender,
    this.onShareLocation,
  });
  final Message m;
  final bool mine;

  /// "Joylashuvni so'radi" kartasidagi tugma
  final VoidCallback? onShareLocation;
  final User? sender;
  final VoidCallback onLongPress;
  final VoidCallback onDoubleTap;
  final VoidCallback onSwipeReply;
  @override
  State<_Bubble> createState() => _BubbleState();
}

class _BubbleState extends State<_Bubble> {
  double _dx = 0;

  /// Story javobidagi rasm bosilsa — o'sha story ochiladi (24 soat o'tgan bo'lsa — faqat egasiga, arxivdan)
  Future<void> _openStory(BuildContext context, int? id) async {
    if (id == null) return toast(context, context.t('story_unavailable'));
    try {
      final r = await Api.instance.get('/stories/$id');
      if (!context.mounted) return;
      final group = StoryGroup(user: User.fromJson(r['user'] as Json), stories: [Story.fromJson(r['story'] as Json)]);
      await openStories(context, [group], 0);
    } catch (_) {
      if (context.mounted) toast(context, context.t('story_unavailable'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.m;
    final mine = widget.mine;
    final maxW = MediaQuery.of(context).size.width * 0.72;
    Widget content;
    switch (m.kind) {
      case 'image' || 'video' when m.viewLimit > 0:
        content = _limitedBubble(context, m, mine);
      case 'image':
        content = GestureDetector(
          onTap: () => openChatMedia(context, url: m.mediaUrl, video: false),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxW, maxHeight: 320),
              child: NetImage(m.mediaUrl, fit: BoxFit.cover),
            ),
          ),
        );
      case 'video':
        // chatdagi barcha videolar bir xil: tik, uzunchoq to'rtburchak
        content = GestureDetector(
          onTap: () => openChatMedia(context, url: m.mediaUrl, video: true),
          child: _tall(
            context,
            Stack(
              fit: StackFit.expand,
              children: [
                VideoThumb(url: m.mediaUrl),
                _playIcon(48),
              ],
            ),
          ),
        );
      case 'voice':
        content = VoiceBubble(
          url: m.mediaUrl,
          durMs: (m.meta?['dur'] as num?)?.toInt() ?? 0,
          wave: [for (final w in (m.meta?['wave'] as List?) ?? const []) (w as num).toInt()],
          mine: mine,
        );
      case 'note_reply':
        content = Column(
          crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(context.t(mine ? 'note_you_replied' : 'note_replied'), style: TextStyle(fontSize: 12, color: context.fgMuted)),
            const SizedBox(height: 4),
            _noteChip(context, m.meta),
            const SizedBox(height: 4),
            if (m.text.isNotEmpty) _textBubble(context, m.text, mine, maxW),
          ],
        );
      case 'story_mention':
        content = _cardColumn(context, mine, mine ? context.t('you_mentioned_story') : context.t('mentioned_you_story'), [
          GestureDetector(onTap: () => _openStory(context, m.storyId), child: _tall(context, _previewMedia(m.mediaUrl), small: true)),
          if (!mine) ...[
            const SizedBox(height: 8),
            _cardButton(context, context.t('add_to_your_story'), Icons.add_circle_outline_rounded, primary: true, onTap: () => _addMentionToStory(context, m)),
          ],
        ]);
      case 'collab_invite' || 'story_collab':
        final story = m.kind == 'story_collab';
        final p = m.post;
        final status = _status ?? m.collabStatus ?? 'pending';
        content = _cardColumn(context, mine, context.t(mine ? 'collab_you_invited' : (story ? 'collab_story_invite' : 'collab_post_invite')), [
          GestureDetector(
            onTap: () => story ? _openStory(context, m.storyId) : (p == null ? null : openPost(context, p)),
            child: _tall(
              context,
              story
                  ? _previewMedia(m.mediaUrl)
                  : p == null || p.media.isEmpty
                  ? ColoredBox(color: context.isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F4))
                  : p.media.first.isVideo
                  ? Stack(
                      fit: StackFit.expand,
                      children: [
                        VideoThumb(url: p.media.first.url, thumb: p.media.first.thumb),
                        _playIcon(40),
                      ],
                    )
                  : NetImage(p.media.first.url),
              small: true,
            ),
          ),
          const SizedBox(height: 8),
          if (!mine && status == 'pending')
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _cardButton(context, context.t('decline'), Icons.close_rounded, onTap: () => _collab(context, m, false)),
                const SizedBox(width: 8),
                _cardButton(context, context.t('accept'), Icons.check_rounded, primary: true, onTap: () => _collab(context, m, true)),
              ],
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  switch (status) {
                    'accepted' => Icons.check_circle_rounded,
                    'declined' => Icons.cancel_rounded,
                    _ => Icons.schedule_rounded,
                  },
                  size: 16,
                  color: status == 'accepted' ? const Color(0xFF00E5B0) : context.fgMuted,
                ),
                const SizedBox(width: 5),
                Text(
                  context.t('collab_$status'),
                  style: TextStyle(fontSize: 13, color: context.fgMuted, fontWeight: FontWeight.w600),
                ),
              ],
            ),
        ]);
      case 'gif':
        final gw = (m.meta?['w'] as num?)?.toDouble() ?? 0, gh = (m.meta?['h'] as num?)?.toDouble() ?? 0;
        final ar = (gw > 0 && gh > 0 ? gw / gh : 1.0).clamp(0.6, 1.8);
        final bw = maxW * 0.78;
        content = ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: SizedBox(
            width: bw,
            height: bw / ar,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GifView(url: m.mediaUrl),
                const Positioned(left: 8, bottom: 8, child: GifBadge()),
              ],
            ),
          ),
        );
      case 'file':
        content = FileBubble(
          url: m.mediaUrl,
          name: '${m.meta?['name'] ?? context.t('file')}',
          size: (m.meta?['size'] as num?)?.toInt() ?? 0,
          mine: mine,
          maxWidth: maxW - 40,
        );
      case 'location_request':
        content = Glass(
          radius: 20,
          shadow: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.near_me_rounded, size: 20, color: Brand.verified),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        context.t(mine ? 'loc_req_mine' : 'loc_req_theirs'),
                        style: TextStyle(fontWeight: FontWeight.w600, color: context.fg),
                      ),
                    ),
                  ],
                ),
                if (!mine && widget.onShareLocation != null) ...[
                  const SizedBox(height: 10),
                  _cardButton(context, context.t('share_location'), Icons.place_rounded, primary: true, onTap: widget.onShareLocation!),
                ],
              ],
            ),
          ),
        );
      case 'location':
        final lat = (m.meta?['lat'] as num?)?.toDouble(), lng = (m.meta?['lng'] as num?)?.toDouble();
        content = lat == null || lng == null
            ? Text(context.t('location'), style: TextStyle(color: context.fgMuted))
            : LocationBubble(lat: lat, lng: lng, label: '${m.meta?['label'] ?? ''}', width: maxW * 0.86);
      case 'like':
        content = const Text('❤️', style: TextStyle(fontSize: 44));
      case 'post':
        final p = m.post;
        if (p == null || p.media.isEmpty) {
          content = Glass(
            radius: 20,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(context.t('error'), style: TextStyle(color: context.fgMuted)),
            ),
          );
          break;
        }
        final first = p.media.first;
        final video = first.isVideo;
        // reel — tik ko'rinishda, rasm — o'z formatida (juda uzun bo'lib ketmasdan)
        final ar = video ? 9 / 16 : first.aspect.clamp(0.8, 1.91);
        content = GestureDetector(
          onTap: () => openPost(context, p),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Container(
              width: video ? _tallW(context) : maxW * 0.85,
              color: context.isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AspectRatio(
                    aspectRatio: ar.toDouble(),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        video ? VideoThumb(url: first.url, thumb: first.thumb) : NetImage(first.url),
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(10, 9, 10, 18),
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x8C000000), Color(0x00000000)]),
                            ),
                            child: Row(
                              children: [
                                Avatar(user: p.user, size: 26, ring: 'none'),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: NameBadge(
                                    p.user.username,
                                    verified: p.user.verified,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                      shadows: [Shadow(color: Colors.black54, offset: Offset(0, 1))],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (video)
                          const Center(
                            child: Icon(
                              Icons.play_arrow_rounded,
                              size: 56,
                              color: Colors.white,
                              shadows: [Shadow(color: Colors.black54, offset: Offset(0, 1))],
                            ),
                          ),
                        if (video)
                          const Positioned(
                            left: 10,
                            bottom: 10,
                            child: Icon(
                              Icons.slow_motion_video_rounded,
                              size: 22,
                              color: Colors.white,
                              shadows: [Shadow(color: Colors.black54, offset: Offset(0, 1))],
                            ),
                          ),
                        if (p.media.length > 1)
                          const Positioned(
                            top: 10,
                            right: 10,
                            child: Icon(
                              Icons.collections_rounded,
                              size: 18,
                              color: Colors.white,
                              shadows: [Shadow(color: Colors.black54, offset: Offset(0, 1))],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (p.caption.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                      child: RichCaption(text: p.caption, username: p.user.username, verified: p.user.verified, maxLines: 2),
                    ),
                ],
              ),
            ),
          ),
        );
      case 'story_reply':
        content = Column(
          crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(context.t('replied_story'), style: TextStyle(fontSize: 12, color: context.fgMuted)),
            const SizedBox(height: 4),
            if (m.mediaUrl.isNotEmpty)
              GestureDetector(
                onTap: () => _openStory(context, m.storyId),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  // video story'ning eski javoblarida rasm o'rniga video manzili saqlangan — birinchi kadri ko'rsatiladi
                  child: SizedBox(
                    width: 120,
                    height: 200,
                    child: RegExp(r'\.(mp4|mov|m4v|webm|3gp)$', caseSensitive: false).hasMatch(m.mediaUrl)
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              VideoThumb(url: m.mediaUrl),
                              const Center(
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  size: 40,
                                  color: Colors.white,
                                  shadows: [Shadow(color: Colors.black54, offset: Offset(0, 1))],
                                ),
                              ),
                            ],
                          )
                        : NetImage(m.mediaUrl),
                  ),
                ),
              ),
            const SizedBox(height: 4),
            _textBubble(context, m.text, mine, maxW),
          ],
        );
      case 'deleted':
        content = Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: context.fgMuted.withValues(alpha: 0.4)),
          ),
          child: Text(
            context.t('msg_deleted'),
            style: TextStyle(color: context.fgMuted, fontStyle: FontStyle.italic),
          ),
        );
      default:
        content = _textBubble(context, m.text, mine, maxW);
    }

    final reply = m.reply;
    final reactions = <String, int>{};
    for (final r in m.reactions) {
      reactions['${r['emoji']}'] = (reactions['${r['emoji']}'] ?? 0) + 1;
    }

    return GestureDetector(
      onLongPress: widget.onLongPress,
      onDoubleTap: widget.onDoubleTap,
      onHorizontalDragUpdate: (d) => setState(() => _dx = (_dx + d.delta.dx).clamp(0, 70)),
      onHorizontalDragEnd: (_) {
        if (_dx > 50) widget.onSwipeReply();
        setState(() => _dx = 0);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        transform: Matrix4.translationValues(_dx, 0, 0),
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: Column(
                crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                children: [
                  if (widget.sender != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 12, bottom: 2, top: 6),
                      child: NameBadge(
                        widget.sender!.username,
                        verified: widget.sender!.verified,
                        style: TextStyle(fontSize: 12, color: context.fgMuted),
                      ),
                    ),
                  if (reply != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 2),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      constraints: BoxConstraints(maxWidth: maxW),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: context.isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05),
                      ),
                      child: Text(
                        reply['deleted'] == true ? context.t('msg_deleted') : kindLabel(context, '${reply['kind'] ?? ''}', '${reply['text'] ?? ''}', null),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: context.fgMuted),
                      ),
                    ),
                  if (m.forwarded)
                    Padding(
                      padding: const EdgeInsets.only(left: 6, right: 6, bottom: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.shortcut_rounded, size: 13, color: context.fgMuted),
                          const SizedBox(width: 3),
                          Text(
                            context.t('forwarded'),
                            style: TextStyle(fontSize: 11.5, color: context.fgMuted, fontStyle: FontStyle.italic),
                          ),
                        ],
                      ),
                    ),
                  content,
                  if (m.edited)
                    Padding(
                      padding: const EdgeInsets.only(left: 8, right: 8, top: 1),
                      child: Text(context.t('edited'), style: TextStyle(fontSize: 11, color: context.fgMuted)),
                    ),
                  if (reactions.isNotEmpty)
                    Transform.translate(
                      offset: const Offset(0, -6),
                      child: Glass(
                        radius: 12,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        child: Text(reactions.entries.map((e) => e.value > 1 ? '${e.key}${e.value}' : e.key).join(' '), style: const TextStyle(fontSize: 13)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// hamkorlik taklifiga javob (server kartani yangilaguncha shu holat ko'rsatiladi)
  String? _status;
  bool _busy = false;

  static double _tallW(BuildContext context) => MediaQuery.of(context).size.width * 0.52;

  /// chatdagi video/story uchun bir xil o'lcham: 9:16 tik to'rtburchak
  Widget _tall(BuildContext context, Widget child, {bool small = false}) {
    final w = _tallW(context) * (small ? 0.78 : 1);
    return ClipRRect(
      borderRadius: BorderRadius.circular(small ? 16 : 20),
      child: SizedBox(width: w, height: w * 16 / 9, child: child),
    );
  }

  static Widget _playIcon(double size) => Center(
    child: Icon(
      Icons.play_arrow_rounded,
      size: size,
      color: Colors.white,
      shadows: const [Shadow(color: Colors.black54, offset: Offset(0, 1))],
    ),
  );

  static final _videoRe = RegExp(r'\.(mp4|mov|m4v|webm|3gp)$', caseSensitive: false);

  Widget _previewMedia(String url) {
    if (url.isEmpty) return ColoredBox(color: context.isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F4));
    if (_videoRe.hasMatch(url)) {
      return Stack(
        fit: StackFit.expand,
        children: [
          VideoThumb(url: url),
          _playIcon(40),
        ],
      );
    }
    return NetImage(url);
  }

  Widget _cardColumn(BuildContext context, bool mine, String title, List<Widget> children) => Column(
    crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Text(title, style: TextStyle(fontSize: 12, color: context.fgMuted)),
      ),
      const SizedBox(height: 4),
      ...children,
    ],
  );

  Widget _cardButton(BuildContext context, String label, IconData icon, {bool primary = false, required VoidCallback onTap}) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_busy) ...[
            SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: primary ? context.onPill : context.fg)),
            const SizedBox(width: 6),
          ],
          Icon(icon, size: 17, color: primary ? context.onPill : context.fg),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5, color: primary ? context.onPill : context.fg),
          ),
        ],
      ),
    );
    return GestureDetector(
      onTap: _busy ? null : onTap,
      child: primary ? GlassPill(radius: 18, shadow: false, child: row) : Glass(radius: 18, shadow: false, child: row),
    );
  }

  /// zametkaga javob kartasi: pufak (rang, emoji, matn yoki GIF)
  Widget _noteChip(BuildContext context, Json? meta) {
    final hex = '${meta?['color'] ?? ''}';
    final bg = hex.length == 7 ? Color(int.parse('FF${hex.substring(1)}', radix: 16)) : (context.isDark ? const Color(0xFF2A2A2E) : const Color(0xFFEDEDF0));
    final fg = bg.computeLuminance() > 0.5 ? Colors.black : Colors.white;
    final gif = meta?['gif'] is Map ? '${(meta!['gif'] as Map)['url'] ?? ''}' : '';
    final emoji = '${meta?['emoji'] ?? ''}';
    final text = '${meta?['note'] ?? ''}';
    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(18)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (gif.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(width: 40, height: 40, child: GifView(url: gif)),
            ),
            const SizedBox(width: 8),
          ],
          if (emoji.isNotEmpty) ...[Text(emoji, style: const TextStyle(fontSize: 18)), const SizedBox(width: 6)],
          if (text.isNotEmpty)
            Flexible(
              child: Text(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: fg, fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }

  /// 1/2/5 marta ko'riladigan rasm/video
  Widget _limitedBubble(BuildContext context, Message m, bool mine) {
    final video = m.kind == 'video';
    final left = m.viewsLeft;
    final active = !mine && left > 0;
    final sub = mine
        ? context.t(m.opened > 0 ? 'media_opened' : 'media_not_opened')
        : left <= 0
        ? context.t('media_viewed')
        : m.viewLimit == 1
        ? context.t('tap_to_view')
        : context.t('views_left', {'n': '$left'});
    final fg = mine ? mineFg(context) : (active ? context.fg : context.fgMuted);
    final row = Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ViewOnceIcon(count: m.viewLimit, size: 28, color: mine ? mineFg(context) : (active ? const Color(0xFF00E5B0) : context.fgMuted)),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(video ? Icons.videocam_rounded : Icons.photo_rounded, size: 15, color: fg),
                  const SizedBox(width: 4),
                  Text(
                    context.t(video ? 'once_video' : 'once_photo'),
                    style: TextStyle(color: fg, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              Text(sub, style: TextStyle(fontSize: 12, color: mine ? mineFg(context).withValues(alpha: 0.75) : context.fgMuted)),
            ],
          ),
        ],
      ),
    );
    return GestureDetector(
      onTap: active ? () => _openLimited(context, m) : (mine ? () => toast(context, context.t('e_view_limited')) : null),
      child: mine ? mineBubble(context, radius: 22, child: row) : Glass(radius: 22, shadow: false, child: row),
    );
  }

  Future<void> _openLimited(BuildContext context, Message m) async {
    if (_busy) return;
    _busy = true;
    try {
      final r = await Api.instance.post('/dm/${m.conversationId}/messages/${m.id}/open');
      if (!context.mounted) return;
      setState(() => m.viewsLeft = (r['viewsLeft'] as num?)?.toInt() ?? 0);
      await openChatMedia(context, url: '${r['mediaUrl']}', video: m.kind == 'video', canSave: false);
    } catch (e) {
      if (e is ApiException && e.code == 'view_expired' && mounted) setState(() => m.viewsLeft = 0);
      if (context.mounted) toast(context, context.err(e));
    } finally {
      _busy = false;
    }
  }

  Future<void> _addMentionToStory(BuildContext context, Message m) async {
    if (_busy || m.storyId == null) return;
    setState(() => _busy = true);
    try {
      await Api.instance.post('/stories', {'fromStory': m.storyId});
      if (context.mounted) toast(context, context.t('added_to_story'));
    } catch (e) {
      if (context.mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _collab(BuildContext context, Message m, bool accept) async {
    if (_busy) return;
    final path = m.kind == 'story_collab' ? '/stories/${m.storyId}/collab' : '/posts/${m.post?.id}/collab';
    setState(() => _busy = true);
    try {
      await Api.instance.post('$path/${accept ? 'accept' : 'decline'}');
      if (mounted) setState(() => _status = accept ? 'accepted' : 'declined');
    } catch (e) {
      if (context.mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _textBubble(BuildContext context, String text, bool mine, double maxW) {
    final child = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: RichCaption(
        text: text,
        style: TextStyle(color: mine ? mineFg(context) : context.fg, fontSize: 15, height: 1.3),
      ),
    );
    if (mine) {
      return ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: mineBubble(context, radius: 22, child: child),
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxW),
      child: Glass(radius: 22, shadow: false, child: child),
    );
  }
}

/// Javob/oldindan ko'rish uchun xabar turi matni
String kindLabel(BuildContext context, String kind, String text, Json? meta) => switch (kind) {
  'image' => context.t('photo'),
  'video' => context.t('sent_video'),
  'voice' => '🎤 ${context.t('voice_msg')}',
  'note_reply' => text.isNotEmpty ? text : context.t('note_replied'),
  'story_mention' => context.t('mentioned_you_story'),
  'collab_invite' => context.t('collab_post_invite'),
  'story_collab' => context.t('collab_story_invite'),
  'post' => context.t('sent_post'),
  'file' => '📎 ${meta?['name'] ?? context.t('file')}',
  'location' => '📍 ${context.t('location')}',
  'gif' => '🎞️ GIF',
  'like' => '❤️',
  _ => text.isNotEmpty ? text : context.t('photo'),
};

/// Bolasining o'lchami o'zgarganda xabar beradi (yozish paneli balandligi)
class _SizeReporter extends SingleChildRenderObjectWidget {
  const _SizeReporter({required this.onSize, super.child});
  final ValueChanged<Size> onSize;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSizeReporter(onSize);
  @override
  void updateRenderObject(BuildContext context, _RenderSizeReporter r) => r.onSize = onSize;
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onSize);
  ValueChanged<Size> onSize;
  Size? _last;
  @override
  void performLayout() {
    super.performLayout();
    if (size != _last) {
      _last = size;
      final s = size;
      WidgetsBinding.instance.addPostFrameCallback((_) => onSize(s));
    }
  }
}

/// Tizim xabari matni: guruhdan chiqish, mavzu, yo'qoladigan xabarlar, taxallus (chat va inbox uchun)
String systemMessageText(BuildContext context, Message m, List<User> members) {
  User? member(int id) => members.where((u) => u.id == id).firstOrNull;
  final me = AppScope.read(context).me!;
  String nameOf(int id) => id == me.id ? context.t('you') : (member(id)?.chatName ?? '');
  final who = nameOf(m.userId);
  // o'zim qilgan bo'lsam — "Siz ... -dingiz" shakli
  String k(String key) => m.userId == me.id ? '${key}_me' : key;
  switch (m.text) {
    case 'left_group':
      return '${member(m.userId)?.username ?? ''} ${context.t('left_group')}';
    case 'sys_theme':
      final t = '${m.meta?['theme'] ?? ''}';
      return context.t(k('sys_theme'), {'u': who, 't': context.t('theme_${t.isEmpty ? 'default' : t}')});
    case 'sys_disappear':
      final sec = (m.meta?['sec'] as num?)?.toInt() ?? 0;
      if (sec == 0) return context.t(k('sys_disappear_off'), {'u': who});
      final d = switch (sec) {
        3600 => context.t('dis_1h'),
        86400 => context.t('dis_24h'),
        _ => context.t('dis_7d'),
      };
      return context.t(k('sys_disappear_on'), {'u': who, 't': d});
    case 'sys_nickname':
      final uid = (m.meta?['uid'] as num?)?.toInt() ?? 0;
      final nick = '${m.meta?['nickname'] ?? ''}';
      final target = uid == me.id ? context.t('you_lower') : (member(uid)?.username ?? '');
      return nick.isEmpty ? context.t(k('sys_nickname_off'), {'u': who, 'x': target}) : context.t(k('sys_nickname'), {'u': who, 'x': target, 'n': nick});
  }
  return context.t(m.text);
}
