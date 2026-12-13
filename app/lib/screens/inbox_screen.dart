import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/realtime.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'chat_screen.dart';
import 'search_people_screen.dart';

/// Xabarlar ro'yxati
class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});
  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  List<Conversation>? _convs;
  final _q = TextEditingController();
  final Map<int, DateTime> _typing = {};
  late final StreamSubscription<RtEvent> _sub;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    _sub = Realtime.instance.stream.listen((e) {
      if (e.event == 'message' || e.event == 'read') _load();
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
    _sub.cancel();
    _tick?.cancel();
    super.dispose();
  }

  /// Chatni bosib turish: ovozsiz qilish / o'chirish (faqat o'zi uchun)
  void _convMenu(Conversation c) {
    showActions(context, [
      SheetAction(context.t(c.muted ? 'unmute' : 'mute'), c.muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, () async {
        await Api.instance.patch('/dm/${c.id}', {'muted': !c.muted});
        _load();
      }),
      SheetAction(context.t('delete_chat'), Icons.delete_outline_rounded, () async {
        final ok = await confirmDialog(context, context.t('delete_chat_me_q'), context.t('delete'), context.t('cancel'));
        if (!ok) return;
        setState(() => _convs?.removeWhere((x) => x.id == c.id));
        await Api.instance.delete('/dm/${c.id}');
        _load();
      }, danger: true),
    ], title: c.displayTitle);
  }

  Future<void> _load() async {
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
    final prefix = c.isGroup && m.userId != me.id ? '${c.members.firstWhere((u) => u.id == m.userId, orElse: () => User(id: 0, username: '')).username}: ' : '';
    final body = switch (m.kind) {
      'image' => context.t('sent_photo'),
      'video' => context.t('sent_video'),
      'post' => context.t('sent_post'),
      'file' => '📎 ${m.meta?['name'] ?? context.t('file')}',
      'location' => '📍 ${context.t('location')}',
      'gif' => '🎞️ GIF',
      'story_reply' => '${context.t('replied_story')}: ${m.text}',
      'deleted' => context.t('msg_deleted'),
      'like' => '❤️',
      'system' => context.t(m.text),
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
    final q = _q.text.trim().toLowerCase();
    final list = (_convs ?? []).where((c) => q.isEmpty || c.displayTitle.toLowerCase().contains(q)).toList();
    final online = (_convs ?? []).where((c) => !c.isGroup && c.members.isNotEmpty && c.members.first.online).toList();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        title: me.username,
        actions: [
          GlassIconButton(icon: Icons.group_add_outlined, onTap: () => _newMessage(group: true)),
          GlassIconButton(icon: Icons.edit_square, onTap: _newMessage),
        ],
      ),
      body: _convs == null
          ? const Loader()
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: GlassField(
                      controller: _q,
                      radius: 22,
                      hint: context.t('search'),
                      prefix: Icon(Icons.search_rounded, color: context.fgMuted),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (online.isNotEmpty)
                    SizedBox(
                      height: 96,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        children: [
                          for (final c in online)
                            GestureDetector(
                              onTap: () => pushFull(context, ChatScreen(conversation: c)).then((_) => _load()),
                              child: SizedBox(
                                width: 76,
                                child: Column(
                                  children: [
                                    Stack(
                                      children: [
                                        Avatar(user: c.members.first, size: 60, ring: 'none'),
                                        const Positioned(right: 2, bottom: 2, child: _OnlineDot()),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      c.members.first.username,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 12, color: context.fg),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
                    child: Text(
                      context.t('messages'),
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.fg),
                    ),
                  ),
                  if (list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 40),
                      child: EmptyState(
                        icon: Icons.near_me_outlined,
                        title: context.t('no_messages'),
                        action: GlassButton(label: context.t('new_message'), expand: false, onTap: _newMessage),
                      ),
                    ),
                  for (final c in list)
                    InkWell(
                      onTap: () => pushFull(context, ChatScreen(conversation: c)).then((_) => _load()),
                      onLongPress: () => _convMenu(c),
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
                                  Text(
                                    c.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w800 : FontWeight.w600, color: context.fg),
                                  ),
                                  const SizedBox(height: 2),
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          _typing.containsKey(c.id) ? context.t('typing') : _preview(c),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: c.unread > 0 ? context.fg : context.fgMuted,
                                            fontStyle: _typing.containsKey(c.id) ? FontStyle.italic : null,
                                            fontWeight: c.unread > 0 ? FontWeight.w700 : FontWeight.w400,
                                          ),
                                        ),
                                      ),
                                      if (c.lastMessage != null)
                                        Text(' · ${timeAgo(context, c.lastMessage!.createdAt)}', style: TextStyle(color: context.fgMuted)),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            if (c.muted) Icon(Icons.notifications_off_outlined, size: 16, color: context.fgMuted),
                            if (c.unread > 0)
                              Container(
                                margin: const EdgeInsets.only(left: 8),
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(color: context.fg, shape: BoxShape.circle),
                              ),
                          ],
                        ),
                      ),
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
        Avatar(user: u, size: 56, ring: 'none'),
        if (u?.online ?? false) const Positioned(right: 0, bottom: 0, child: _OnlineDot()),
      ],
    );
  }
}
