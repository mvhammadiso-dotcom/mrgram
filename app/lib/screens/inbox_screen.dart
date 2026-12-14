import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/realtime.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/notes.dart';
import 'chat_screen.dart';
import 'search_people_screen.dart';
import 'staff_screens.dart';

/// Xabarlar ro'yxati
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});
  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

/// Xabarlar filtri: hammasi, General papkasi, guruhlar, o'qilmaganlar, so'rovlar
enum _Tab { all, general, groups, unread, requests, support }

/// Bildirishnomadan (yangi Support xabari) — xodimning Xabarlar'ida "Support" tabi ochiladi
final inboxSupportRequest = ValueNotifier<int>(0);

class _InboxScreenState extends State<InboxScreen> {
  List<Conversation>? _convs;

  /// Support: shikoyatlar va ularga javoblar (bo'lsa — ro'yxat tepasida)
  List<Json> _support = const [];

  /// 24 soatlik zametkalar (chatlar tepasidagi qator)
  Note? _myNote;
  List<Note> _notes = const [];
  int _supportUnread = 0;

  /// xodim (@mrgram): Supportga yozganlar — ochiq xabarlar soni
  int _staffSupport = 0;
  final _q = TextEditingController();
  final _qFocus = FocusNode();
  bool _searching = false;
  _Tab _tab = _Tab.all;
  final Map<int, DateTime> _typing = {};
  late final StreamSubscription<RtEvent> _sub;
  Timer? _tick;
  Timer? _reload;

  /// bildirishnoma bosilib Support tabi so'ralgan (bo'lim keyin qurilgan bo'lsa ham ochiladi)
  static int _supportHandled = 0;
  void _onSupportRequest() {
    _supportHandled = inboxSupportRequest.value;
    if (mounted) setState(() => _tab = _Tab.support);
  }

  @override
  void initState() {
    super.initState();
    inboxSupportRequest.addListener(_onSupportRequest);
    if (inboxSupportRequest.value != _supportHandled) {
      _supportHandled = inboxSupportRequest.value;
      _tab = _Tab.support;
    }
    _load();
    _sub = Realtime.instance.stream.listen((e) {
      if (e.event == 'message' || e.event == 'read') {
        // ketma-ket xabarlarda ro'yxat bir marta yangilanadi
        _reload?.cancel();
        _reload = Timer(const Duration(milliseconds: 500), _loadConvs);
      }
      if (e.event == 'support') _loadSupport();
      if (e.event == 'support_staff') _loadStaffSupport();
      if (e.event == 'typing') {
        setState(() => _typing[(e.data['conversationId'] as num).toInt()] = DateTime.now());
      }
    });
    _tick = Timer.periodic(const Duration(seconds: 2), (_) {
      final now = DateTime.now();
      final before = _typing.length;
      _typing.removeWhere((_, t) => now.difference(t).inSeconds > 4);
      if (before != _typing.length && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    inboxSupportRequest.removeListener(_onSupportRequest);
    _sub.cancel();
    _tick?.cancel();
    _reload?.cancel();
    _q.dispose();
    _qFocus.dispose();
    super.dispose();
  }

  void _toggleSearch() {
    setState(() {
      _searching = !_searching;
      if (!_searching) _q.clear();
    });
    if (_searching) _qFocus.requestFocus();
  }

  Future<void> _patch(Conversation c, Json body) async {
    try {
      final r = await Api.instance.patch('/dm/${c.id}', body);
      final n = Conversation.fromJson(r['conversation'] as Json);
      if (mounted) setState(() => _convs = [for (final x in _convs ?? <Conversation>[]) x.id == n.id ? n : x]);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  bool _inTab(Conversation c, _Tab t) => switch (t) {
    _Tab.all => !c.request,
    _Tab.general => !c.request && c.folder == 'general',
    _Tab.groups => !c.request && c.isGroup,
    _Tab.unread => !c.request && c.unread > 0,
    _Tab.requests => c.request,
    _Tab.support => false,
  };

  /// Chatni bosib turish: ovozsiz qilish / o'chirish (faqat o'zi uchun)
  void _convMenu(Conversation c) {
    if (c.request) {
      showActions(context, [
        SheetAction(context.t('accept'), Icons.check_circle_outline_rounded, () async {
          await Api.instance.post('/dm/${c.id}/accept').catchError((_) => <String, dynamic>{});
          _load();
        }),
        SheetAction(context.t('delete'), Icons.delete_outline_rounded, () async {
          setState(() => _convs?.removeWhere((x) => x.id == c.id));
          await Api.instance.delete('/dm/${c.id}').catchError((_) => <String, dynamic>{});
          _load();
        }, danger: true),
      ], title: c.displayTitle);
      return;
    }
    final general = c.folder == 'general';
    showActions(context, [
      SheetAction(
        context.t(general ? 'move_primary' : 'move_general'),
        general ? Icons.inbox_outlined : Icons.drive_file_move_outline,
        () => _patch(c, {'folder': general ? 'primary' : 'general'}),
      ),
      SheetAction(
        context.t(c.muted ? 'unmute' : 'mute'),
        c.muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
        () => _patch(c, {'muted': !c.muted}),
      ),
      SheetAction(context.t('delete_chat'), Icons.delete_outline_rounded, () async {
        final ok = await confirmDialog(context, context.t('delete_chat_me_q'), context.t('delete'), context.t('cancel'));
        if (!ok) return;
        setState(() => _convs?.removeWhere((x) => x.id == c.id));
        await Api.instance.delete('/dm/${c.id}');
        _load();
      }, danger: true),
    ], title: c.displayTitle);
  }

  Future<void> _loadSupport() async {
    try {
      final r = await Api.instance.get('/support');
      if (!mounted) return;
      setState(() {
        _support = (r['tickets'] as List).cast<Json>();
        _supportUnread = (r['unread'] as num?)?.toInt() ?? 0;
      });
    } catch (_) {}
  }

  void _openSupport() => push(context, SupportScreen(tickets: _support)).then((_) => _loadSupport());

  Future<void> _loadNotes() async {
    try {
      final r = await Api.instance.get('/notes');
      if (!mounted) return;
      setState(() {
        _myNote = r['mine'] is Map ? Note.fromJson((r['mine'] as Map).cast<String, dynamic>()) : null;
        _notes = ((r['notes'] as List?) ?? const []).cast<Json>().map(Note.fromJson).toList();
      });
    } catch (_) {}
  }

  Future<void> _loadStaffSupport() async {
    if (AppScope.read(context).me?.staff != true) return;
    try {
      final r = await Api.instance.get('/support/staff/summary');
      if (mounted) setState(() => _staffSupport = (r['support'] as num?)?.toInt() ?? 0);
    } catch (_) {}
  }

  Future<void> _load() async {
    _loadSupport();
    _loadStaffSupport();
    _loadNotes();
    await _loadConvs();
  }

  /// Faqat suhbatlar ro'yxati (yangi xabar kelganda zametka va yordam qayta so'ralmaydi)
  Future<void> _loadConvs() async {
    try {
      final r = await Api.instance.get('/dm');
      if (mounted) setState(() => _convs = (r['conversations'] as List).cast<Json>().map(Conversation.fromJson).toList());
    } catch (_) {
      if (mounted) setState(() => _convs ??= []);
    }
  }

  String _preview(Conversation c) {
    final m = c.lastMessage;
    if (m == null) return '';
    final me = AppScope.read(context).me!;
    // tizim xabarida kim qilgani matnning o'zida bor
    if (m.kind == 'system') return systemMessageText(context, m, c.members);
    final prefix = c.isGroup && m.userId != me.id ? '${c.members.firstWhere((u) => u.id == m.userId, orElse: () => User(id: 0, username: '')).username}: ' : '';
    final body = switch (m.kind) {
      'image' ||
      'video' when m.viewLimit > 0 => '◌ ${context.t(m.kind == 'video' ? 'once_video' : 'once_photo')} · ${context.t('view_n', {'n': '${m.viewLimit}'})}',
      'image' => context.t('sent_photo'),
      'video' => context.t('sent_video'),
      'voice' => '🎤 ${context.t('voice_msg')}',
      'note_reply' => '${context.t(m.userId == me.id ? 'note_you_replied' : 'note_replied')}: ${m.text}',
      'story_mention' => context.t('mentioned_you_story'),
      'collab_invite' => context.t('collab_post_invite'),
      'story_collab' => context.t('collab_story_invite'),
      'post' => context.t('sent_post'),
      'file' => '📎 ${m.meta?['name'] ?? context.t('file')}',
      'location' => '📍 ${context.t('location')}',
      'location_request' => '📍 ${context.t(m.userId == me.id ? 'loc_req_mine' : 'loc_req_theirs')}',
      'gif' => '🎞️ GIF',
      'story_reply' => '${context.t('replied_story')}: ${m.text}',
      'deleted' => context.t('msg_deleted'),
      'like' => '❤️',
      _ => m.text,
    };
    return '$prefix$body';
  }

  Future<void> _newMessage({bool group = false}) async {
    if (group) {
      final users = await push<List<User>>(context, SearchPeopleScreen(multi: true, title: context.t('new_group')));
      if (users == null || users.length < 2 || !mounted) {
        if (users != null && users.length < 2 && mounted) toast(context, context.t('e_need_two_members'));
        return;
      }
      final title = TextEditingController();
      final ok = await showGlassSheet<bool>(
        context,
        (ctx) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ctx.t('group_name'),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ctx.fg),
              ),
              const SizedBox(height: 12),
              GlassField(controller: title, hint: ctx.t('group_name'), autofocus: true),
              const SizedBox(height: 14),
              GlassButton(label: ctx.t('create_group'), onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        ),
      );
      if (ok != true) return;
      try {
        final r = await Api.instance.post('/dm/group', {'userIds': users.map((u) => u.id).toList(), 'title': title.text.trim()});
        final skipped = (r['skipped'] as List?)?.length ?? 0;
        if (skipped > 0 && mounted) toast(context, context.t('group_skipped', {'n': '$skipped'}));
        if (mounted) pushFull(context, ChatScreen(conversation: Conversation.fromJson(r['conversation'] as Json))).then((_) => _load());
      } catch (e) {
        if (mounted) toast(context, context.err(e));
      }
      return;
    }
    final u = await push<User>(context, SearchPeopleScreen(title: context.t('new_message')));
    if (u == null || !mounted) return;
    try {
      final r = await Api.instance.post('/dm/direct/${u.id}');
      if (mounted) pushFull(context, ChatScreen(conversation: Conversation.fromJson(r['conversation'] as Json))).then((_) => _load());
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me!;
    final all = _convs ?? const <Conversation>[];
    final q = _q.text.trim().toLowerCase();
    final list = all
        .where((c) => _inTab(c, _tab))
        .where((c) => q.isEmpty || c.displayTitle.toLowerCase().contains(q) || c.members.any((u) => u.username.toLowerCase().contains(q)))
        .toList();
    final online = q.isEmpty ? all.where((c) => !c.request && !c.isGroup && c.members.isNotEmpty && c.members.first.online).toList() : const <Conversation>[];
    final requests = all.where((c) => c.request).length;
    final unread = all.where((c) => !c.request && c.unread > 0).length;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        title: _searching ? null : me.username,
        titleVerified: me.verified,
        titleWidget: _searching
            ? SizedBox(
                width: double.infinity,
                child: TextField(
                  controller: _q,
                  focusNode: _qFocus,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  style: TextStyle(color: context.fg, fontSize: 16),
                  decoration: InputDecoration(
                    icon: Icon(Icons.search_rounded, color: context.fgMuted, size: 22),
                    hintText: context.t('search'),
                    hintStyle: TextStyle(color: context.fgMuted),
                    border: InputBorder.none,
                    isDense: true,
                  ),
                ),
              )
            : null,
        actions: _searching
            ? [GlassIconButton(icon: Icons.close_rounded, onTap: _toggleSearch)]
            : [
                GlassIconButton(icon: Icons.search_rounded, onTap: _toggleSearch),
                GlassIconButton(icon: Icons.group_add_outlined, onTap: () => _newMessage(group: true)),
                GlassIconButton(icon: Icons.edit_square, onTap: _newMessage),
              ],
      ),
      body: _convs == null
          ? const Loader()
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
                itemCount: 3 + (_tab == _Tab.support || list.isEmpty ? 1 : list.length),
                itemBuilder: (context, i) {
                  // tepada — zametkalar, ularning ostida — filtr tablari
                  if (i == 0) {
                    if (q.isNotEmpty) return const SizedBox.shrink();
                    return NotesRow(
                      mine: _myNote,
                      notes: _notes,
                      online: [for (final c in online) c.members.first],
                      onChanged: _loadNotes,
                      onOpenUser: (u) {
                        final c = online.where((c) => c.members.first.id == u.id).firstOrNull;
                        if (c != null) _open(c);
                      },
                    );
                  }
                  if (i == 1) {
                    return _Filters(
                      tab: _tab,
                      unread: unread,
                      requests: requests,
                      support: me.staff ? _staffSupport : null,
                      onTab: (t) => setState(() => _tab = t),
                    );
                  }
                  if (_tab == _Tab.support) {
                    // xodim: Supportga yozganlar
                    return i == 2 ? const SizedBox(height: 4) : StaffSupportPanel(onCount: (n) => setState(() => _staffSupport = n));
                  }
                  if (i == 2) {
                    if (_tab == _Tab.requests) {
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                        child: Text(context.t('requests_hint'), style: TextStyle(fontSize: 12.5, color: context.fgMuted)),
                      );
                    }
                    final support = _tab == _Tab.all && q.isEmpty && _support.isNotEmpty;
                    return support ? _SupportTile(tickets: _support, unread: _supportUnread, onTap: _openSupport) : const SizedBox(height: 4);
                  }
                  if (list.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: _tab == _Tab.requests
                          ? EmptyState(icon: Icons.mark_chat_unread_outlined, title: context.t('no_requests'))
                          : EmptyState(
                              icon: Icons.near_me_outlined,
                              title: context.t('no_messages'),
                              action: _tab == _Tab.all && q.isEmpty ? GlassButton(label: context.t('new_message'), expand: false, onTap: _newMessage) : null,
                            ),
                    );
                  }
                  final c = list[i - 3];
                  return _ConvTile(c: c, typing: _typing.containsKey(c.id), preview: _preview(c), onTap: () => _open(c), onLongPress: () => _convMenu(c));
                },
              ),
            ),
    );
  }

  void _open(Conversation c) => pushFull(context, ChatScreen(conversation: c)).then((_) => _load());
}

/// Filtr tablari: Hammasi | General | Guruhlar | O'qilmaganlar | So'rovlar
class _Filters extends StatelessWidget {
  const _Filters({required this.tab, required this.unread, required this.requests, required this.onTab, this.support});
  final _Tab tab;
  final int unread;
  final int requests;

  /// faqat xodimda (@mrgram): oxirida "Support" tabi, ochiq xabarlar soni bilan
  final int? support;
  final ValueChanged<_Tab> onTab;

  @override
  Widget build(BuildContext context) {
    final items = <(_Tab, String, int)>[
      (_Tab.all, context.t('f_all'), 0),
      (_Tab.general, context.t('f_general'), 0),
      (_Tab.groups, context.t('f_groups'), 0),
      (_Tab.unread, context.t('f_unread'), unread),
      (_Tab.requests, context.t('f_requests'), requests),
      if (support != null) (_Tab.support, 'Support', support!),
    ];
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
        children: [
          for (final (t, label, n) in items)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTab(t),
                child: LiquidPress(
                  grow: 0.08,
                  child: _FilterPill(label: label, count: n, selected: t == tab),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({required this.label, required this.count, required this.selected});
  final String label;
  final int count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final color = selected ? context.onPill : context.fg;
    final text = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 13.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w600, color: color),
        ),
        if (count > 0) ...[
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            constraints: const BoxConstraints(minWidth: 18),
            decoration: BoxDecoration(color: Brand.like, borderRadius: BorderRadius.circular(9)),
            child: Text(
              count > 99 ? '99+' : '$count',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ],
    );
    const pad = EdgeInsets.symmetric(horizontal: 14);
    final child = SizedBox(height: 34, child: Center(widthFactor: 1, child: text));
    return selected
        ? GlassPill(radius: 17, padding: pad, shadow: false, child: child)
        : Glass(radius: 17, shadow: false, strength: 1.25, padding: pad, child: child);
  }
}

/// Bitta suhbat qatori
class _ConvTile extends StatelessWidget {
  const _ConvTile({required this.c, required this.typing, required this.preview, required this.onTap, required this.onLongPress});
  final Conversation c;
  final bool typing;
  final String preview;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final bold = c.unread > 0;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            _ConvAvatar(c: c),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NameBadge(
                    c.displayTitle,
                    verified: c.titleVerified,
                    style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600, color: context.fg),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          typing ? context.t('typing') : preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: bold ? context.fg : context.fgMuted,
                            fontStyle: typing ? FontStyle.italic : null,
                            fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (c.lastMessage != null) Text(' · ${timeAgo(context, c.lastMessage!.createdAt)}', style: TextStyle(color: context.fgMuted)),
                    ],
                  ),
                ],
              ),
            ),
            if (c.muted) Icon(Icons.notifications_off_outlined, size: 16, color: context.fgMuted),
            if (bold)
              Container(
                margin: const EdgeInsets.only(left: 8),
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: context.fg, shape: BoxShape.circle),
              ),
          ],
        ),
      ),
    );
  }
}

class _OnlineDot extends StatelessWidget {
  const _OnlineDot();
  @override
  Widget build(BuildContext context) => Container(
    width: 14,
    height: 14,
    decoration: BoxDecoration(
      color: Brand.online,
      shape: BoxShape.circle,
      border: Border.all(color: context.isDark ? Colors.black : Colors.white, width: 2),
    ),
  );
}

class _ConvAvatar extends StatelessWidget {
  const _ConvAvatar({required this.c});
  final Conversation c;
  @override
  Widget build(BuildContext context) {
    if (c.isGroup && c.members.length >= 2) {
      return SizedBox(
        width: 56,
        height: 56,
        child: Stack(
          children: [
            Positioned(
              top: 0,
              right: 0,
              child: Avatar(user: c.members[0], size: 38, ring: 'none'),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              child: Avatar(user: c.members[1], size: 38, ring: 'none'),
            ),
          ],
        ),
      );
    }
    final u = c.members.isNotEmpty ? c.members.first : null;
    return Stack(
      children: [
        Avatar(user: u, size: 56),
        if (u?.online ?? false) const Positioned(right: 0, bottom: 0, child: _OnlineDot()),
      ],
    );
  }
}

/// Xabarlar tepasida: "Support" — shikoyatingiz va unga javob
class _SupportTile extends StatelessWidget {
  const _SupportTile({required this.tickets, required this.unread, required this.onTap});
  final List<Json> tickets;
  final int unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final last = tickets.first;
    final replies = ((last['replies'] as List?) ?? const []).cast<Json>();
    final preview = replies.isNotEmpty ? '${replies.last['text']}' : context.t('support_waiting');
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(color: Brand.verified.withValues(alpha: 0.15), shape: BoxShape.circle),
        child: const Icon(Icons.support_agent_rounded, color: Brand.verified, size: 28),
      ),
      title: Row(
        children: [
          Text(
            'Support',
            style: TextStyle(color: context.fg, fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w600, fontSize: 15),
          ),
          const VerifiedBadge(size: 14),
        ],
      ),
      subtitle: Text(
        preview,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: unread > 0 ? context.fg : context.fgMuted, fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.w400, fontSize: 13.5),
      ),
      trailing: unread > 0
          ? Container(
              width: 10,
              height: 10,
              decoration: const BoxDecoration(color: Brand.verified, shape: BoxShape.circle),
            )
          : null,
    );
  }
}
