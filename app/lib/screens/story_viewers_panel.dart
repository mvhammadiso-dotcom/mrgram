import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/story_layers.dart';
import 'chat_screen.dart';
import 'create_screen.dart';

/// O'z story'm tepaga surilganda (yoki "Faollik" bosilganda): tepada storylarim qatori,
/// ostida ko'rganlar soni, highlight va o'chirish, pastda — kim ko'rgani.
/// Story o'chirilsa `group.stories` ro'yxatidan ham olib tashlanadi.
Future<void> openStoryViewersPanel(BuildContext context, {required StoryGroup group, required int index}) {
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (_, _, _) => StoryViewersPanel(group: group, index: index),
      transitionsBuilder: (_, a, _, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return SlideTransition(
          position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(c),
          child: child,
        );
      },
    ),
  );
}

/// Story'ni highlight'ga qo'shish: mavjudlaridan biri yoki yangisi
Future<void> addStoryToHighlight(BuildContext context, int sid) async {
  final me = AppScope.read(context).me!;
  List<Json> list = const [];
  try {
    list = ((await Api.instance.get('/stories/highlights/${me.id}'))['highlights'] as List).cast<Json>();
  } catch (_) {}
  if (!context.mounted) return;
  await showActions(context, title: context.t('add_to_highlight'), [
    SheetAction(context.t('new_highlight'), Icons.add_rounded, () async {
      final title = TextEditingController();
      final ok = await showGlassSheet<bool>(
        context,
        (ctx) => Padding(
          padding: EdgeInsets.fromLTRB(20, 14, 20, 18 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GlassField(controller: title, hint: ctx.t('highlight_name'), autofocus: true, maxLength: 30),
              const SizedBox(height: 12),
              GlassButton(label: ctx.t('save'), onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        ),
      );
      if (ok != true) return;
      try {
        await Api.instance.post('/stories/highlights', {
          'title': title.text.trim(),
          'storyIds': [sid],
        });
        if (context.mounted) toast(context, context.t('added_to_highlight'));
      } catch (e) {
        if (context.mounted) toast(context, context.err(e));
      }
    }),
    for (final h in list)
      SheetAction('${h['title']}', Icons.bookmark_border_rounded, () async {
        final ids = {...((h['stories'] as List?) ?? const []).map((x) => (x as Map)['id']), sid}.toList();
        try {
          await Api.instance.patch('/stories/highlights/${h['id']}', {'storyIds': ids});
          if (context.mounted) toast(context, context.t('added_to_highlight'));
        } catch (e) {
          if (context.mounted) toast(context, context.err(e));
        }
      }),
  ]);
}

class StoryViewersPanel extends StatefulWidget {
  const StoryViewersPanel({super.key, required this.group, required this.index});
  final StoryGroup group;
  final int index;
  @override
  State<StoryViewersPanel> createState() => _StoryViewersPanelState();
}

class _StoryViewersPanelState extends State<StoryViewersPanel> {
  late int _i = widget.index.clamp(0, widget.group.stories.length - 1);
  final Map<int, List<Json>> _viewers = {};
  late final _strip = ScrollController();

  List<Story> get _stories => widget.group.stories;
  Story get _s => _stories[_i];

  static const _bigW = 116.0, _smallW = 78.0, _gap = 10.0;

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _center(jump: true));
  }

  @override
  void dispose() {
    _strip.dispose();
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    final id = _s.id;
    if (_viewers.containsKey(id) && !force) return;
    try {
      final r = await Api.instance.get('/stories/$id/viewers');
      if (mounted) setState(() => _viewers[id] = (r['viewers'] as List).cast<Json>());
    } catch (_) {
      if (mounted) setState(() => _viewers[id] = const []);
    }
  }

  /// Tanlangan story qator o'rtasida turadi
  void _center({bool jump = false}) {
    if (!_strip.hasClients) return;
    final w = MediaQuery.sizeOf(context).width;
    final target = (_i * (_smallW + _gap) + _bigW / 2 - w / 2 + 16).clamp(0.0, _strip.position.maxScrollExtent);
    if (jump) {
      _strip.jumpTo(target);
    } else {
      _strip.animateTo(target, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    }
  }

  void _select(int i) {
    if (i == _i) return;
    HapticFeedback.selectionClick();
    setState(() => _i = i);
    _load();
    _center();
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context, context.t('delete_story_q'), context.t('delete'), context.t('cancel'));
    if (!ok || !mounted) return;
    try {
      await Api.instance.delete('/stories/${_s.id}');
      if (!mounted) return;
      AppScope.read(context).bumpFeed();
      setState(() {
        _stories.removeAt(_i);
        if (_stories.isNotEmpty) _i = _i.clamp(0, _stories.length - 1);
      });
      if (_stories.isEmpty) return Navigator.pop(context);
      _load();
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _highlight() => addStoryToHighlight(context, _s.id);

  Future<void> _message(User u) async {
    try {
      final r = await Api.instance.post('/dm/direct/${u.id}');
      if (!mounted) return;
      Navigator.of(
        context,
        rootNavigator: true,
      ).push(MaterialPageRoute(builder: (_) => ChatScreen(conversation: Conversation.fromJson(r['conversation'] as Json))));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  void _viewerMenu(Json v) {
    final u = User.fromJson(v['user'] as Json);
    final hidden = v['hidden'] == true;
    showActions(context, title: u.username, [
      SheetAction(context.t('block'), Icons.block_rounded, () async {
        final ok = await confirmDialog(context, context.t('block_q', {'u': u.username}), context.t('block'), context.t('cancel'));
        if (!ok) return;
        await Api.instance.post('/users/${u.username}/block').catchError((_) => <String, dynamic>{});
        if (mounted) _load(force: true);
      }, danger: true),
      if (v['follower'] == true)
        SheetAction(context.t('remove_follower'), Icons.person_remove_outlined, () async {
          await Api.instance.delete('/users/${u.username}/follower').catchError((_) => <String, dynamic>{});
          if (mounted) setState(() => v['follower'] = false);
        }),
      SheetAction(context.t(hidden ? 'show_your_story' : 'hide_your_story'), hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, () async {
        try {
          hidden ? await Api.instance.delete('/stories/hidden/${u.id}') : await Api.instance.post('/stories/hidden/${u.id}');
          if (!mounted) return;
          // shu odam hamma storylarim ro'yxatida bir xil belgilanadi
          setState(() {
            for (final l in _viewers.values) {
              for (final x in l) {
                if ((x['user'] as Json)['id'] == u.id) x['hidden'] = !hidden;
              }
            }
          });
          toast(context, context.t(hidden ? 'story_shown_to' : 'story_hidden_from', {'u': u.username}));
        } catch (e) {
          if (mounted) toast(context, context.err(e));
        }
      }),
      SheetAction(context.t('view_profile'), Icons.person_outline_rounded, () => openProfile(context, u.username)),
    ]);
  }

  Widget _thumb(Story s, bool big) {
    final w = big ? _bigW : _smallW;
    final views = s.viewCount ?? 0;
    final cover = s.kind == 'video' ? s.thumb : s.url;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      width: w,
      height: w * 16 / 9,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: big ? Border.all(color: context.fg, width: 2) : null,
        color: Colors.black,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (cover.isNotEmpty) NetImage(cover, fit: BoxFit.cover) else if (s.kind == 'video') VideoThumb(url: s.url),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.center, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0x99000000)]),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 6,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.people_outline_rounded, size: 15, color: Colors.white),
                const SizedBox(width: 4),
                Text(
                  '$views',
                  style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewers = _viewers[_s.id];
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      body: Column(
        children: [
          // ---- tepada: storylarim qatori ----
          Container(
            color: context.fieldFill,
            padding: EdgeInsets.only(top: top + 4, bottom: 14),
            child: Column(
              children: [
                Row(
                  children: [
                    const SizedBox(width: 56),
                    const Spacer(),
                    GlassIconButton(icon: Icons.close_rounded, onTap: () => Navigator.pop(context)),
                    const SizedBox(width: 10),
                  ],
                ),
                const SizedBox(height: 4),
                SizedBox(
                  height: _bigW * 16 / 9,
                  child: ListView.separated(
                    controller: _strip,
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _stories.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(width: _gap),
                    itemBuilder: (context, k) {
                      if (k == _stories.length) {
                        // yangi story qo'shish
                        return Center(
                          child: GestureDetector(
                            onTap: () => openCreate(context, initialMode: CreateMode.story),
                            child: Container(
                              width: _smallW,
                              height: _smallW * 16 / 9,
                              decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(14)),
                              child: const Icon(Icons.add_rounded, color: Colors.white, size: 34),
                            ),
                          ),
                        );
                      }
                      return Center(
                        child: GestureDetector(onTap: () => _select(k), child: _thumb(_stories[k], k == _i)),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          // ---- ko'rganlar soni, highlight, o'chirish ----
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
            child: Row(
              children: [
                Icon(Icons.people_outline_rounded, color: context.fg, size: 24),
                const SizedBox(width: 6),
                Text(
                  '${viewers?.length ?? _s.viewCount ?? 0}',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: context.fg),
                ),
                const Spacer(),
                IconButton(
                  tooltip: context.t('add_to_highlight'),
                  icon: Icon(Icons.bookmark_add_outlined, color: context.fg, size: 26),
                  onPressed: _highlight,
                ),
                IconButton(
                  tooltip: context.t('delete'),
                  icon: Icon(Icons.delete_outline_rounded, color: context.fg, size: 26),
                  onPressed: _delete,
                ),
              ],
            ),
          ),
          Divider(height: 1, color: context.hairline),
          Expanded(
            child: viewers == null
                ? const Loader()
                : ListView(
                    padding: EdgeInsets.fromLTRB(0, 12, 0, MediaQuery.paddingOf(context).bottom + 16),
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                        child: Text(
                          context.t('who_viewed_story'),
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: context.fg),
                        ),
                      ),
                      if (viewers.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(28),
                          child: Text(
                            context.t('no_viewers_yet'),
                            textAlign: TextAlign.center,
                            style: TextStyle(color: context.fgMuted),
                          ),
                        ),
                      for (final v in viewers) _viewerRow(v),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _viewerRow(Json v) {
    final u = User.fromJson(v['user'] as Json);
    final reaction = '${v['reaction'] ?? ''}';
    final poll = _s.layers.where((l) => l['t'] == 'poll').map(StoryLayer.new).firstOrNull;
    final vote = (v['vote'] as num?)?.toInt();
    final voteText = poll != null && vote != null && vote < poll.opts.length ? poll.opts[vote] : null;
    return InkWell(
      onTap: () => openProfile(context, u.username),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 7, 4, 7),
        child: Row(
          children: [
            // yoqtirgan bo'lsa — avatar burchagida yurakcha
            Stack(
              clipBehavior: Clip.none,
              children: [
                Avatar(user: u, size: 48, openStory: false),
                if (v['liked'] == true)
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Brand.like,
                        shape: BoxShape.circle,
                        border: Border.all(color: context.bg, width: 2),
                      ),
                      child: const Icon(Icons.favorite_rounded, size: 11, color: Colors.white),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          u.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, color: context.fg),
                        ),
                      ),
                      if (u.verified) ...[const SizedBox(width: 3), const VerifiedBadge(size: 13)],
                    ],
                  ),
                  if (u.name.isNotEmpty || v['hidden'] == true)
                    Text(
                      v['hidden'] == true ? context.t('story_hidden_label') : u.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: context.fgMuted),
                    ),
                ],
              ),
            ),
            if (voteText != null)
              Container(
                margin: const EdgeInsets.only(right: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: context.fieldFill, borderRadius: BorderRadius.circular(8)),
                child: Text(
                  voteText,
                  style: TextStyle(color: context.fg, fontSize: 12, fontWeight: FontWeight.w700),
                ),
              ),
            if (reaction.isNotEmpty) Text(reaction, style: const TextStyle(fontSize: 20)),
            IconButton(
              icon: Icon(Icons.more_vert_rounded, color: context.fg),
              onPressed: () => _viewerMenu(v),
            ),
            IconButton(
              icon: Icon(Icons.near_me_outlined, color: context.fg),
              onPressed: () => _message(u),
            ),
          ],
        ),
      ),
    );
  }
}
