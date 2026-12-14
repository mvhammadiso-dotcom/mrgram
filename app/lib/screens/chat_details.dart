import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/chat_media.dart';
import '../ui/chat_theme.dart';
import '../ui/common.dart';
import '../ui/gif_picker.dart';
import '../ui/glass.dart';
import 'chat_screen.dart';
import 'search_people_screen.dart';

export '../ui/chat_theme.dart';

Widget _themeDot(String theme, double size, BuildContext context) {
  final c = kChatThemes[theme];
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      gradient: c == null
          ? LinearGradient(colors: context.isDark ? const [Color(0xFFFFFFFF), Color(0xFFC4C4CA)] : const [Color(0xFF48484E), Color(0xFF050506)])
          : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: c),
    ),
  );
}

// ============================================================================
// Akkaunt haqida
// ============================================================================

/// "Yanvar 2026" ko'rinishida
String monthYear(BuildContext context, int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final names = context.t('months').split(',');
  return '${names.length == 12 ? names[d.month - 1] : d.month} ${d.year}';
}

/// "Akkaunt haqida": qachon ochilgani (oy va yil)
Future<void> showAccountAbout(BuildContext context, User user) async {
  var u = user;
  try {
    final r = await Api.instance.get('/users/${user.username}');
    u = User.fromJson(r['user'] as Json);
  } catch (_) {}
  if (!context.mounted) return;
  Widget row(BuildContext ctx, IconData icon, String title, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      children: [
        Icon(icon, size: 26, color: ctx.fg),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(fontWeight: FontWeight.w700, color: ctx.fg),
              ),
              Text(value, style: TextStyle(color: ctx.fgMuted)),
            ],
          ),
        ),
      ],
    ),
  );
  await showGlassSheet(
    context,
    (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 6, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Avatar(user: u, size: 72, ring: 'none', openStory: false),
            const SizedBox(height: 10),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  u.username,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: ctx.fg),
                ),
                if (u.verified) ...[const SizedBox(width: 4), const VerifiedBadge(size: 16)],
              ],
            ),
            const SizedBox(height: 6),
            Text(
              ctx.t('about_account_hint'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: ctx.fgMuted),
            ),
            const SizedBox(height: 14),
            row(ctx, Icons.calendar_month_outlined, ctx.t('date_joined'), u.createdAt > 0 ? monthYear(ctx, u.createdAt) : '—'),
            if (u.verified) row(ctx, Icons.verified_outlined, ctx.t('verified'), ctx.t('acc_verified')),
          ],
        ),
      ),
    ),
  );
}

// ============================================================================
// Chat tafsilotlari
// ============================================================================

/// Chat sarlavhasi bosilganda: profil, qidiruv, ovozsiz, boshqa; mavzu, yo'qoladigan xabarlar,
/// maxfiylik, taxalluslar, guruh yaratish, joylashuvni so'rash; pastda — chatdagi media va repostlar.
class ChatDetailsScreen extends StatefulWidget {
  const ChatDetailsScreen({super.key, required this.conversation, required this.onChanged});
  final Conversation conversation;
  final ValueChanged<Conversation> onChanged;
  @override
  State<ChatDetailsScreen> createState() => _ChatDetailsScreenState();
}

class _ChatDetailsScreenState extends State<ChatDetailsScreen> {
  late Conversation _c = widget.conversation;
  int _tab = 0;
  List<Message>? _media;
  bool _mediaMore = false;
  bool _mediaLoading = false;
  List<Post>? _reposts;

  User? get _other => !_c.isGroup && _c.members.isNotEmpty ? _c.members.first : null;

  @override
  void initState() {
    super.initState();
    _loadMedia();
  }

  void _set(Json r) {
    final c = Conversation.fromJson(r['conversation'] as Json);
    if (!mounted) return;
    setState(() => _c = c);
    widget.onChanged(c);
  }

  Future<void> _patch(Json body) async {
    try {
      _set(await Api.instance.patch('/dm/${_c.id}', body));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _loadMedia({bool more = false}) async {
    if (_mediaLoading) return;
    _mediaLoading = true;
    try {
      final before = more && (_media?.isNotEmpty ?? false) ? _media!.last.id : null;
      final r = await Api.instance.get('/dm/${_c.id}/media', {'before': ?before});
      final list = (r['messages'] as List).cast<Json>().map(Message.fromJson).toList();
      if (mounted) {
        setState(() {
          _media = [...(more ? _media ?? const <Message>[] : const <Message>[]), ...list];
          _mediaMore = r['more'] == true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _media ??= const []);
    } finally {
      _mediaLoading = false;
    }
  }

  Future<void> _loadReposts() async {
    final u = _other;
    if (u == null || _reposts != null) return;
    try {
      final r = await Api.instance.get('/users/${u.username}/reposts');
      if (mounted) setState(() => _reposts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
    } catch (_) {
      if (mounted) setState(() => _reposts = const []);
    }
  }

  // ---------------------------------------------------------------- amallar

  void _theme() {
    showGlassSheet(
      context,
      title: context.t('chat_theme'),
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 14,
            children: [
              for (final t in ['', ...kChatThemes.keys])
                GestureDetector(
                  onTap: () {
                    Navigator.pop(ctx);
                    HapticFeedback.selectionClick();
                    if (t != _c.theme) _patch({'theme': t});
                  },
                  child: SizedBox(
                    width: 76,
                    child: Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: t == _c.theme ? ctx.fg : Colors.transparent, width: 2),
                          ),
                          child: _themeDot(t, 48, ctx),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          ctx.t('theme_${t.isEmpty ? 'default' : t}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: ctx.fg),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  String _disappearLabel(int sec) => switch (sec) {
    3600 => context.t('dis_1h'),
    86400 => context.t('dis_24h'),
    604800 => context.t('dis_7d'),
    _ => context.t('dis_off'),
  };

  void _disappear() {
    showActions(context, title: context.t('disappearing'), [
      for (final s in const [0, 3600, 86400, 604800])
        SheetAction(
          _disappearLabel(s),
          s == 0 ? Icons.timer_off_outlined : Icons.timer_outlined,
          () => _patch({'disappear': s}),
          trailing: s == _c.disappear ? Icon(Icons.check_rounded, color: context.fg) : null,
        ),
    ]);
  }

  Future<String?> _askText(String title, String initial) {
    final c = TextEditingController(text: initial);
    return showGlassSheet<String>(
      context,
      (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, 18 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ctx.fg),
            ),
            const SizedBox(height: 12),
            GlassField(controller: c, hint: title, autofocus: true),
            const SizedBox(height: 14),
            GlassButton(label: ctx.t('save'), onTap: () => Navigator.pop(ctx, c.text.trim())),
          ],
        ),
      ),
    );
  }

  void _nicknames() {
    final me = AppScope.read(context).me!;
    final people = [(me, _c.myNickname), for (final u in _c.members) (u, u.nickname)];
    showGlassSheet(
      context,
      title: context.t('nicknames'),
      (ctx) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            for (final (u, nick) in people)
              ListTile(
                leading: Avatar(user: u, size: 40, ring: 'none', openStory: false),
                title: NameBadge(
                  nick.isNotEmpty ? nick : u.displayName,
                  verified: u.verified,
                  style: TextStyle(fontWeight: FontWeight.w600, color: ctx.fg),
                ),
                subtitle: Text(nick.isNotEmpty ? u.username : ctx.t('set_nickname'), style: TextStyle(color: ctx.fgMuted)),
                trailing: Icon(Icons.edit_outlined, size: 20, color: ctx.fgMuted),
                onTap: () async {
                  Navigator.pop(ctx);
                  final v = await _askText(ctx.t('nickname_for', {'u': u.username}), nick);
                  if (v == null || !mounted) return;
                  try {
                    _set(await Api.instance.post('/dm/${_c.id}/nickname', {'userId': u.id, 'nickname': v}));
                  } catch (e) {
                    if (mounted) toast(context, context.err(e));
                  }
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _report(User u) async {
    try {
      await Api.instance.post('/report', {'type': 'user', 'id': u.id});
      if (mounted) toast(context, context.t('reported'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _block(User u) async {
    final ok = await confirmDialog(context, context.t('block_q', {'u': u.username}), context.t('block'), context.t('cancel'));
    if (!ok || !mounted) return;
    try {
      await Api.instance.post('/users/${u.username}/block');
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  void _privacy() {
    final u = _other;
    showActions(context, title: context.t('privacy_safety'), [
      if (u != null) SheetAction(context.t('about_account'), Icons.info_outline_rounded, () => showAccountAbout(context, u)),
      SheetAction(
        context.t(_c.muted ? 'unmute' : 'mute'),
        _c.muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
        () => _patch({'muted': !_c.muted}),
      ),
      if (u != null) SheetAction(context.t('report'), Icons.flag_outlined, () => _report(u)),
      if (u != null) SheetAction(context.t('block'), Icons.block_rounded, () => _block(u), danger: true),
    ]);
  }

  Future<void> _deleteChat() async {
    final ok = await confirmDialog(context, context.t('delete_chat_me_q'), context.t('delete'), context.t('cancel'));
    if (!ok || !mounted) return;
    await Api.instance.delete('/dm/${_c.id}').catchError((_) => <String, dynamic>{});
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  void _options() {
    final u = _other;
    showActions(context, [
      SheetAction(
        context.t(_c.folder == 'general' ? 'move_primary' : 'move_general'),
        Icons.drive_file_move_outline,
        () => _patch({'folder': _c.folder == 'general' ? 'primary' : 'general'}),
      ),
      if (_c.isGroup) SheetAction(context.t('group_name'), Icons.edit_outlined, _rename),
      if (u != null) SheetAction(context.t('report'), Icons.flag_outlined, () => _report(u)),
      SheetAction(context.t('delete_chat'), Icons.delete_outline_rounded, _deleteChat, danger: true),
      if (_c.isGroup) SheetAction(context.t('leave_group'), Icons.logout_rounded, _leave, danger: true),
    ]);
  }

  Future<void> _rename() async {
    final v = await _askText(context.t('group_name'), _c.title);
    if (v == null || v.isEmpty) return;
    await _patch({'title': v});
  }

  Future<void> _leave() async {
    final ok = await confirmDialog(context, context.t('leave_group'), context.t('leave_group'), context.t('cancel'));
    if (!ok || !mounted) return;
    await Api.instance.delete('/dm/${_c.id}/members/me').catchError((_) => <String, dynamic>{});
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _addPeople() async {
    final users = await push<List<User>>(context, SearchPeopleScreen(multi: true, title: context.t('add_people')));
    if (users == null || users.isEmpty || !mounted) return;
    try {
      final r = await Api.instance.post('/dm/${_c.id}/members', {'userIds': users.map((u) => u.id).toList()});
      _set(r);
      final skipped = (r['skipped'] as List?)?.length ?? 0;
      if (skipped > 0 && mounted) toast(context, context.t('group_skipped', {'n': '$skipped'}));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  /// Shu odam bilan (va yana tanlanganlar bilan) yangi guruh
  Future<void> _createGroup() async {
    final u = _other;
    if (u == null) return;
    final picked = await push<List<User>>(context, SearchPeopleScreen(multi: true, title: context.t('new_group'), initial: [u]));
    if (picked == null || !mounted) return;
    final ids = {u.id, ...picked.map((x) => x.id)}.toList();
    if (ids.length < 2) return toast(context, context.t('e_need_two_members'));
    try {
      final r = await Api.instance.post('/dm/group', {'userIds': ids, 'title': ''});
      if (!mounted) return;
      final c = Conversation.fromJson(r['conversation'] as Json);
      Navigator.of(context, rootNavigator: true).pushReplacement(MaterialPageRoute(builder: (_) => ChatScreen(conversation: c)));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _requestLocation() async {
    try {
      await Api.instance.post('/dm/${_c.id}/messages', {'kind': 'location_request'});
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  void _members() {
    showGlassSheet(
      context,
      title: context.t('members'),
      (ctx) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            ListTile(
              leading: CircleAvatar(
                radius: 20,
                backgroundColor: ctx.fieldFill,
                child: Icon(Icons.person_add_alt_1_rounded, color: ctx.fg),
              ),
              title: Text(
                ctx.t('add_people'),
                style: TextStyle(fontWeight: FontWeight.w600, color: ctx.fg),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _addPeople();
              },
            ),
            for (final u in _c.members) UserTile(user: u, showFollow: false),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- ko'rinish

  Widget _quick(IconData icon, String label, VoidCallback onTap) => Expanded(
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: LiquidPress(
        child: Column(
          children: [
            SizedBox(
              width: 52,
              height: 52,
              child: Glass(radius: 26, shadow: false, child: Center(child: Glyph3D(icon, size: 24))),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: context.fg),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _row(Widget leading, String title, {String? subtitle, VoidCallback? onTap, Color? color}) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        children: [
          SizedBox(width: 30, child: Center(child: leading)),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: color ?? context.fg),
                ),
                if (subtitle != null) Text(subtitle, style: TextStyle(fontSize: 13, color: context.fgMuted)),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final u = _other;
    final ic = context.fg;
    final tabs = u != null ? 2 : 1;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: const GlassTopBar(),
      body: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (_tab == 0 && _mediaMore && n.metrics.pixels > n.metrics.maxScrollExtent - 400) _loadMedia(more: true);
          return false;
        },
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, topInset(context) + 6, 16, 0),
                child: Column(
                  children: [
                    if (u != null)
                      Avatar(user: u, size: 84)
                    else
                      Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: context.fieldFill),
                        child: Icon(Icons.group_rounded, size: 40, color: context.fg),
                      ),
                    const SizedBox(height: 10),
                    NameBadge(
                      u?.chatName ?? _c.displayTitle,
                      verified: u?.verified ?? false,
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      badgeSize: 19,
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: context.fg),
                    ),
                    Text(
                      u != null ? '${u.username} · mrgram' : context.t('n_members', {'n': '${_c.members.length + 1}'}),
                      style: TextStyle(color: context.fgMuted),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        if (u != null)
                          _quick(Icons.person_outline_rounded, context.t('profile'), () => openProfile(context, u.username))
                        else
                          _quick(Icons.group_outlined, context.t('members'), _members),
                        _quick(Icons.search_rounded, context.t('search'), () => push(context, ChatSearchScreen(conversation: _c))),
                        _quick(
                          _c.muted ? Icons.notifications_off_outlined : Icons.notifications_none_rounded,
                          context.t(_c.muted ? 'unmute' : 'mute'),
                          () => _patch({'muted': !_c.muted}),
                        ),
                        _quick(Icons.more_horiz_rounded, context.t('options'), _options),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Glass(
                      radius: 22,
                      shadow: false,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: [
                          _row(
                            _themeDot(_c.theme, 26, context),
                            context.t('chat_theme'),
                            subtitle: context.t('theme_${_c.theme.isEmpty ? 'default' : _c.theme}'),
                            onTap: _theme,
                          ),
                          _row(
                            Icon(Icons.timer_outlined, color: ic),
                            context.t('disappearing'),
                            subtitle: _disappearLabel(_c.disappear),
                            onTap: _disappear,
                          ),
                          _row(Icon(Icons.lock_outline_rounded, color: ic), context.t('privacy_safety'), onTap: _privacy),
                          _row(Icon(Icons.badge_outlined, color: ic), context.t('nicknames'), onTap: _nicknames),
                          if (u != null) _row(Icon(Icons.group_add_outlined, color: ic), context.t('create_group_with'), onTap: _createGroup),
                          if (u == null) _row(Icon(Icons.person_add_alt_1_outlined, color: ic), context.t('add_people'), onTap: _addPeople),
                          _row(
                            Icon(Icons.near_me_outlined, color: Brand.verified),
                            context.t('request_location'),
                            subtitle: context.t('request_location_hint'),
                            color: Brand.verified,
                            onTap: _requestLocation,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    // chatdagi media | uning repostlari
                    Row(
                      children: [
                        for (var i = 0; i < tabs; i++)
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                setState(() => _tab = i);
                                if (i == 1) _loadReposts();
                              },
                              child: Column(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 10),
                                    child: Icon(
                                      i == 0 ? Icons.perm_media_outlined : Icons.repeat_rounded,
                                      size: 26,
                                      color: _tab == i ? context.fg : context.fgMuted,
                                    ),
                                  ),
                                  AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    height: 2,
                                    color: _tab == i ? context.fg : context.fg.withValues(alpha: 0.08),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                  ],
                ),
              ),
            ),
            if (_tab == 0) ..._mediaSlivers() else ..._repostSlivers(),
            SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom + 24)),
          ],
        ),
      ),
    );
  }

  List<Widget> _mediaSlivers() {
    final list = _media;
    if (list == null) {
      return const [
        SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.all(30), child: Loader()),
        ),
      ];
    }
    if (list.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: EmptyState(icon: Icons.perm_media_outlined, title: context.t('no_shared_media')),
        ),
      ];
    }
    return [
      SliverGrid(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, mainAxisSpacing: 1.5, crossAxisSpacing: 1.5),
        delegate: SliverChildBuilderDelegate((context, i) {
          final m = list[i];
          final video = m.kind == 'video' || (m.kind == 'gif' && isGifVideo(m.mediaUrl));
          return GestureDetector(
            onTap: () => openChatMedia(context, url: m.mediaUrl, video: video),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (video) VideoThumb(url: m.mediaUrl) else NetImage(m.mediaUrl, fit: BoxFit.cover),
                if (m.kind == 'video') const Positioned(right: 6, top: 6, child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20)),
                if (m.kind == 'gif') const Positioned(right: 6, top: 6, child: GifBadge()),
              ],
            ),
          );
        }, childCount: list.length),
      ),
    ];
  }

  List<Widget> _repostSlivers() {
    final list = _reposts;
    if (list == null) {
      return const [
        SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.all(30), child: Loader()),
        ),
      ];
    }
    if (list.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: EmptyState(icon: Icons.repeat_rounded, title: context.t('no_reposts')),
        ),
      ];
    }
    return [PostGrid(posts: list)];
  }
}

// ============================================================================
// Chat ichida qidiruv
// ============================================================================

class ChatSearchScreen extends StatefulWidget {
  const ChatSearchScreen({super.key, required this.conversation});
  final Conversation conversation;
  @override
  State<ChatSearchScreen> createState() => _ChatSearchScreenState();
}

class _ChatSearchScreenState extends State<ChatSearchScreen> {
  final _q = TextEditingController();
  List<Message>? _res;
  int _req = 0;

  Future<void> _search(String v) async {
    final term = v.trim();
    final req = ++_req;
    if (term.isEmpty) return setState(() => _res = null);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (req != _req) return;
    try {
      final r = await Api.instance.get('/dm/${widget.conversation.id}/search', {'q': term});
      if (mounted && req == _req) setState(() => _res = (r['messages'] as List).cast<Json>().map(Message.fromJson).toList());
    } catch (_) {}
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  String _date(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int x) => x.toString().padLeft(2, '0');
    return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me!;
    final c = widget.conversation;
    final res = _res;
    final term = _q.text.trim().toLowerCase();
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        titleWidget: TextField(
          controller: _q,
          autofocus: true,
          onChanged: _search,
          style: TextStyle(color: context.fg),
          decoration: InputDecoration(
            hintText: context.t('search_in_chat'),
            hintStyle: TextStyle(color: context.fgMuted),
            border: InputBorder.none,
            filled: false,
            isDense: true,
          ),
        ),
      ),
      body: res == null
          ? const SizedBox.shrink()
          : res.isEmpty
          ? EmptyState(icon: Icons.search_off_rounded, title: context.t('no_results'))
          : ListView.builder(
              padding: EdgeInsets.fromLTRB(0, topInset(context) + 4, 0, 24),
              itemCount: res.length,
              itemBuilder: (context, i) {
                final m = res[i];
                final u = m.userId == me.id ? me : c.members.where((x) => x.id == m.userId).firstOrNull;
                final text = m.text;
                final at = term.isEmpty ? -1 : text.toLowerCase().indexOf(term);
                return ListTile(
                  leading: u == null ? null : Avatar(user: u, size: 40, ring: 'none', openStory: false),
                  title: NameBadge(
                    m.userId == me.id ? context.t('you') : (u?.chatName ?? ''),
                    verified: m.userId != me.id && (u?.verified ?? false),
                    style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
                  ),
                  subtitle: Text.rich(
                    at < 0
                        ? TextSpan(text: text)
                        : TextSpan(
                            children: [
                              TextSpan(text: text.substring(0, at)),
                              TextSpan(
                                text: text.substring(at, at + term.length),
                                style: TextStyle(fontWeight: FontWeight.w800, color: context.fg),
                              ),
                              TextSpan(text: text.substring(at + term.length)),
                            ],
                          ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.fgMuted),
                  ),
                  trailing: Text(_date(m.createdAt), style: TextStyle(fontSize: 11.5, color: context.fgMuted)),
                );
              },
            ),
    );
  }
}
