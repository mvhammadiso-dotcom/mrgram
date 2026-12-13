import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/media_cache.dart';
import '../core/models.dart';
import '../core/story_seen.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/post_social.dart';
import '../ui/story_layers.dart';
import 'post_screen.dart';
import 'profile_screen.dart';
import 'reels_screen.dart';

/// Bitta odamning faol story'larini ochish (avatar bosilganda). Story qolmagan bo'lsa — [orElse] (odatda profil).
Future<void> openUserStories(BuildContext context, User u, {VoidCallback? orElse}) async {
  try {
    final r = await Api.instance.get('/stories/user/${u.id}');
    final stories = ((r['stories'] as List?) ?? const []).cast<Json>().map(Story.fromJson).toList();
    if (!context.mounted) return;
    if (stories.isEmpty) {
      u.story = 'none';
      StorySeen.version.value++;
      orElse?.call();
      return;
    }
    final user = r['user'] is Map ? User.fromJson((r['user'] as Map).cast<String, dynamic>()) : u;
    await openStories(context, [StoryGroup(user: user, stories: stories)], 0);
  } catch (_) {
    if (context.mounted) orElse?.call();
  }
}

/// Keyingi [count] ta story mediasini oldindan yuklab qo'yish: video — diskka, rasm — keshga.
/// [index] < 0 bo'lsa — har bir guruhning birinchi ko'rilmagan story'sidan boshlanadi.
void preloadStories(List<StoryGroup> groups, int group, int index, {int count = 10}) {
  final videos = <String>[];
  final images = <String>[];
  var n = 0;
  for (var g = group; g < groups.length && n < count; g++) {
    final st = groups[g].stories;
    var k = g == group && index >= 0 ? index : st.indexWhere((s) => !s.seen);
    if (k < 0) k = 0;
    for (; k < st.length && n < count; k++, n++) {
      final s = st[k];
      if (s.isVideo) {
        videos.add(s.url);
        if (s.thumb.isNotEmpty) images.add(s.thumb);
      } else {
        images.add(s.url);
      }
    }
  }
  MediaCache.instance.preloadVideos(videos);
  MediaCache.instance.preloadImages(images);
}

Future<void> openStories(BuildContext context, List<StoryGroup> groups, int start) {
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (_, _, _) => StoryViewer(groups: groups, start: start),
      transitionsBuilder: (_, a, _, child) => FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween(begin: 0.92, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOut)),
          child: child,
        ),
      ),
    ),
  );
}

class StoryViewer extends StatefulWidget {
  const StoryViewer({super.key, required this.groups, required this.start});
  final List<StoryGroup> groups;
  final int start;
  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer> {
  late final PageController _pages = PageController(initialPage: widget.start);
  late int _group = widget.start;
  double _drag = 0;

  void _nextGroup() {
    if (_group < widget.groups.length - 1) {
      _pages.nextPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    } else {
      Navigator.pop(context);
    }
  }

  void _prevGroup() {
    if (_group > 0) _pages.previousPage(duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: GestureDetector(
        onVerticalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dy).clamp(0, 400)),
        onVerticalDragEnd: (d) {
          if (_drag > 120 || (d.primaryVelocity ?? 0) > 800) {
            Navigator.pop(context);
          } else {
            setState(() => _drag = 0);
          }
        },
        child: Transform.translate(
          offset: Offset(0, _drag),
          child: Transform.scale(
            scale: 1 - _drag / 1600,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: PageView.builder(
                controller: _pages,
                itemCount: widget.groups.length,
                onPageChanged: (i) => setState(() => _group = i),
                itemBuilder: (_, i) => _GroupView(
                  key: ValueKey(i),
                  group: widget.groups[i],
                  active: i == _group,
                  paused: _drag > 0,
                  onDone: _nextGroup,
                  onBack: _prevGroup,
                  // ko'rilayotgan story'dan keyingi 10 tasi oldindan yuklanadi
                  onShow: (k) => preloadStories(widget.groups, i, k + 1),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupView extends StatefulWidget {
  const _GroupView({super.key, required this.group, required this.active, required this.paused, required this.onDone, required this.onBack, this.onShow});
  final StoryGroup group;
  final ValueChanged<int>? onShow;
  final bool active;
  final bool paused;
  final VoidCallback onDone;
  final VoidCallback onBack;
  @override
  State<_GroupView> createState() => _GroupViewState();
}

class _GroupViewState extends State<_GroupView> with SingleTickerProviderStateMixin {
  late final AnimationController _progress = AnimationController(vsync: this, duration: const Duration(seconds: 5))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _next();
    });
  int _index = 0;
  bool _holding = false;
  bool _typing = false;
  VideoPlayerController? _video;

  /// Boshqa odamning reels/posti ulashilgan story'da bir marta bosilganda chiqadigan
  /// "To'liq reelni ko'rish" pufagi (bosilgan joyda). Ko'rinib turganda story to'xtaydi.
  Offset? _bubble;
  bool _opening = false;
  final _reply = TextEditingController();
  final _focus = FocusNode();

  Story get _story => widget.group.stories[_index];
  bool get _mine => widget.group.user.id == AppScope.read(context).me!.id;

  @override
  void initState() {
    super.initState();
    // ko'rilmagan birinchi story'dan boshlash
    final firstUnseen = widget.group.stories.indexWhere((s) => !s.seen);
    if (widget.group.title == null && firstUnseen > 0) _index = firstUnseen;
    _focus.addListener(() {
      setState(() => _typing = _focus.hasFocus);
      _sync();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void didUpdateWidget(_GroupView old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active || old.paused != widget.paused) {
      if (widget.active && old.active != widget.active) {
        _start();
      } else {
        _sync();
      }
    }
  }

  @override
  void dispose() {
    _progress.dispose();
    _video?.dispose();
    super.dispose();
  }

  bool get _shouldRun => widget.active && !widget.paused && !_holding && !_typing && _bubble == null && !_opening;

  /// story ustidagi oyna (javob yozish, javoblar) ochiq — qatlamlar ko'rinib turadi
  bool _sheet = false;

  /// Biror ish davomida story to'xtab turadi
  bool _adding = false;

  /// Meni belgilagan story'ni o'z story'imga qo'shish (asl muallif "asosiy" bo'lib qoladi)
  Future<void> _addToMyStory() async {
    if (_adding) return;
    setState(() => _adding = true);
    try {
      await Api.instance.post('/stories', {'fromStory': _story.id});
      if (!mounted) return;
      AppScope.read(context).bumpFeed();
      toast(context, context.t('added_to_story'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  /// Hamkorlikdagi story: mualliflar ro'yxati — tanlangan profilga o'tish
  Future<void> _openCollabs(User owner, Story s) => _paused(() async {
    String? pick;
    await showActions(context, title: context.t('collaborators'), [
      for (final u in [owner, ...s.collabs])
        SheetAction(
          u.username,
          Icons.person_outline_rounded,
          () => pick = u.username,
          leading: Avatar(user: u, size: 34, ring: 'none'),
          subtitle: u.name.isEmpty ? null : u.name,
        ),
    ]);
    final name = pick;
    if (name == null || !mounted) return;
    Navigator.pop(context);
    openProfile(context, name);
  });

  /// Asl story (belgilangan odam o'z story'siga qo'shgan bo'lsa — kim belgilagani)
  Future<void> _openOrigin() => _paused(() async {
    final o = _story.origin;
    if (o == null) return;
    try {
      final r = await Api.instance.get('/stories/${o.id}');
      if (!mounted) return;
      await openStories(context, [
        StoryGroup(user: User.fromJson(r['user'] as Json), stories: [Story.fromJson(r['story'] as Json)]),
      ], 0);
    } catch (_) {
      if (mounted) toast(context, context.t('story_unavailable'));
    }
  });

  Future<void> _paused(Future<void> Function() f) async {
    setState(() {
      _holding = true;
      _sheet = true;
    });
    _sync();
    try {
      await f();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _holding = false;
        _sheet = false;
      });
      _sync();
    }
  }

  Future<void> _vote(int option) async {
    final s = _story;
    HapticFeedback.mediumImpact();
    try {
      final r = await Api.instance.post('/stories/${s.id}/vote', {'option': option});
      final fresh = Story.fromJson(r['story'] as Json);
      if (mounted) setState(() => s.layers = fresh.layers);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  /// Savol stikeriga javob yozish
  Future<void> _answer() => _paused(() async {
    final s = _story;
    final q = s.layers.firstWhere((l) => l['t'] == 'question', orElse: () => const {})['q'] ?? '';
    final c = TextEditingController();
    final text = await showGlassSheet<String>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '$q',
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: ctx.fg),
              ),
              const SizedBox(height: 12),
              GlassField(controller: c, hint: ctx.t('type_answer'), autofocus: true, maxLines: 4, maxLength: 300),
              const SizedBox(height: 10),
              GlassButton(label: ctx.t('send'), onTap: () => Navigator.pop(ctx, c.text.trim())),
            ],
          ),
        ),
      ),
    );
    if (text == null || text.isEmpty) return;
    try {
      await Api.instance.post('/stories/${s.id}/answer', {'text': text});
      if (mounted) toast(context, context.t('answer_sent'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  });

  /// Egasi uchun: savolga kelgan javoblar
  Future<void> _showAnswers() => _paused(() async {
    final r = await Api.instance.get('/stories/${_story.id}/answers');
    final list = (r['answers'] as List).cast<Json>();
    if (!mounted) return;
    await showGlassSheet<void>(
      context,
      (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.6,
        child: list.isEmpty
            ? Center(
                child: Text(ctx.t('no_answers'), style: TextStyle(color: ctx.fgMuted)),
              )
            : ListView(
                padding: const EdgeInsets.symmetric(vertical: 6),
                children: [
                  for (final a in list)
                    ListTile(
                      leading: Avatar(user: User.fromJson(a['user'] as Json), size: 40, ring: 'none'),
                      title: Text(
                        '${(a['user'] as Json)['username']}',
                        style: TextStyle(color: ctx.fg, fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      subtitle: Text('${a['text']}', style: TextStyle(color: ctx.fg, fontSize: 14.5)),
                      trailing: Text(timeAgo(ctx, (a['at'] as num).toInt()), style: TextStyle(color: ctx.fgMuted, fontSize: 12)),
                    ),
                ],
              ),
      ),
      title: context.t('answers'),
    );
  });

  void _sync() {
    if (_shouldRun) {
      if (_story.isVideo ? (_video?.value.isInitialized ?? false) : true) {
        _progress.forward();
        _video?.play();
      }
    } else {
      _progress.stop();
      _video?.pause();
    }
  }

  Future<void> _start() async {
    if (!mounted || !widget.active) return;
    _progress.stop();
    _progress.value = 0;
    _bubble = null;
    _video?.dispose();
    _video = null;
    final s = _story;
    StorySeen.mark(widget.group.user.id, s.id);
    if (!s.seen && !_mine) {
      s.seen = true;
      Api.instance.post('/stories/${s.id}/view').ignore();
    }
    widget.onShow?.call(_index);
    if (s.isVideo) {
      // oldindan yuklangan bo'lsa — diskdan, darhol
      final c = await MediaCache.instance.controller(s.url);
      if (!mounted || _story.id != s.id || !widget.active) {
        await c.dispose();
        return;
      }
      _video = c;
      setState(() {});
      try {
        await c.initialize();
        if (!mounted || _video != c) return;
        var d = c.value.duration > Duration.zero ? c.value.duration : const Duration(seconds: 15);
        // ulashilgan reels uzun bo'lishi mumkin — story'da faqat boshi, qolgani "To'liq reelni ko'rish"da
        if (s.post != null && d > const Duration(seconds: 15)) d = const Duration(seconds: 15);
        _progress.duration = d;
        setState(() {});
      } catch (_) {
        _progress.duration = const Duration(seconds: 5);
      }
    } else {
      _progress.duration = const Duration(seconds: 5);
      setState(() {});
    }
    _sync();
  }

  void _next() {
    if (_index < widget.group.stories.length - 1) {
      setState(() => _index++);
      _start();
    } else {
      widget.onDone();
    }
  }

  void _prev() {
    if (_index > 0) {
      setState(() => _index--);
      _start();
    } else {
      widget.onBack();
      _start();
    }
  }

  void _onTap(TapUpDetails d, double width) {
    if (_bubble != null) {
      setState(() => _bubble = null);
      _sync();
      return;
    }
    final x = d.globalPosition.dx;
    if (_story.post != null && x > width * 0.28 && x < width * 0.72) {
      HapticFeedback.selectionClick();
      setState(() => _bubble = d.localPosition);
      _sync();
      return;
    }
    x < width * 0.3 ? _prev() : _next();
  }

  /// Ulashilgan reels/postni ochish: reels bo'lsa — vertikal video oynasi, aks holda post ko'rinishi.
  /// Qaytilganda story davom etadi.
  Future<void> _openShared() async {
    final sp = _story.post;
    if (sp == null || _opening) return;
    setState(() {
      _bubble = null;
      _opening = true;
    });
    _sync();
    try {
      final r = await Api.instance.get('/posts/${sp.id}');
      if (!mounted) return;
      final p = Post.fromJson(r['post'] as Json);
      await Navigator.of(context, rootNavigator: true).push(
        ZoomRoute(
          page: p.firstIsVideo ? ReelsScreen(list: [p], initial: p) : PostListScreen(posts: [p], initial: p),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _sync();
      }
    }
  }

  Widget _sharedLabel(StoryPost sp) => Text(
    context.t(sp.isReel ? 'watch_full_reel' : 'view_full_post'),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: const TextStyle(
      color: Colors.white,
      fontSize: 13,
      fontWeight: FontWeight.w600,
      shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
    ),
  );

  Future<void> _sendReply(String text, {bool reaction = false}) async {
    if (text.trim().isEmpty) return;
    try {
      await Api.instance.post('/stories/${_story.id}/reply', {'text': text.trim(), 'reaction': reaction});
      _reply.clear();
      _focus.unfocus();
      if (mounted) toast(context, context.t('sent'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _toggleLike() async {
    final s = _story;
    setState(() => s.liked = !s.liked);
    HapticFeedback.lightImpact();
    try {
      await Api.instance.post('/stories/${s.id}/like', {'liked': s.liked});
    } catch (_) {}
  }

  Future<void> _showViewers() async {
    setState(() => _holding = true);
    _sync();
    final r = await Api.instance.get('/stories/${_story.id}/viewers');
    final viewers = (r['viewers'] as List).cast<Json>();
    final poll = _story.layers.where((l) => l['t'] == 'poll').map(StoryLayer.new).firstOrNull;
    final pollOpts = poll?.opts ?? const <String>[];
    if (!mounted) return;
    await showGlassSheet(
      context,
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '${ctx.t('viewers')} · ${viewers.length}',
              style: TextStyle(fontWeight: FontWeight.w700, color: ctx.fg),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final v in viewers)
                  UserTile(
                    user: User.fromJson(v['user'] as Json),
                    showFollow: false,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (v['vote'] != null && pollOpts.length > (v['vote'] as num).toInt())
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(color: ctx.isDark ? Colors.white12 : Colors.black12, borderRadius: BorderRadius.circular(8)),
                            child: Text(
                              pollOpts[(v['vote'] as num).toInt()],
                              style: TextStyle(color: ctx.fg, fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        if ((v['reaction'] as String? ?? '').isNotEmpty) Text(v['reaction'] as String, style: const TextStyle(fontSize: 20)),
                        if (v['liked'] == true)
                          const Padding(
                            padding: EdgeInsets.only(left: 6),
                            child: Icon(Icons.favorite_rounded, color: Brand.like),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (mounted) {
      setState(() => _holding = false);
      _sync();
    }
  }

  Future<void> _ownerMenu() async {
    setState(() => _holding = true);
    _sync();
    await showActions(context, [
      SheetAction(context.t('delete'), Icons.delete_outline_rounded, () async {
        await Api.instance.delete('/stories/${_story.id}');
        if (!mounted) return;
        widget.group.stories.removeAt(_index);
        if (widget.group.stories.isEmpty) {
          Navigator.pop(context);
        } else {
          setState(() => _index = _index.clamp(0, widget.group.stories.length - 1));
          _start();
        }
      }, danger: true),
    ]);
    if (mounted) {
      setState(() => _holding = false);
      _sync();
    }
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.group;
    if (g.stories.isEmpty) return const SizedBox.shrink();
    final s = _story;
    final width = MediaQuery.of(context).size.width;
    return Stack(
      fit: StackFit.expand,
      children: [
        // ---- kontent ----
        GestureDetector(
          onTapUp: (d) => _onTap(d, width),
          onLongPressStart: (_) {
            setState(() => _holding = true);
            _sync();
          },
          onLongPressEnd: (_) {
            setState(() => _holding = false);
            _sync();
          },
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Container(
              color: Colors.black,
              // 9:16 kanvas: media va muharrir qatlamlari har qanday ekranda bir xil joyda
              child: StoryCanvas(
                builder: (context, canvas) => Stack(
                  fit: StackFit.expand,
                  children: [
                    // media asl shakli va o'lchamida (kesilmaydi); bo'sh joy — xiralashgan nusxa bilan to'ladi
                    if ((s.isVideo ? s.thumb : s.url).isNotEmpty) StoryBackdrop(url: s.isVideo ? s.thumb : s.url),
                    s.isVideo
                        ? (_video != null && _video!.value.isInitialized
                              ? FittedBox(
                                  fit: BoxFit.contain,
                                  child: SizedBox(
                                    width: _video!.value.size.width,
                                    height: _video!.value.size.height,
                                    child: IgnorePointer(child: VideoPlayer(_video!)),
                                  ),
                                )
                              : const Center(child: CircularProgressIndicator(color: Colors.white)))
                        : NetImage(s.url, fit: BoxFit.contain),
                    if (s.layers.isNotEmpty)
                      AnimatedOpacity(
                        opacity: _holding && !_sheet ? 0 : 1,
                        duration: const Duration(milliseconds: 150),
                        child: StoryLayersView(
                          layers: s.layers.map(StoryLayer.new).toList(),
                          canvas: canvas,
                          answers: _mine ? (s.answerCount ?? 0) : null,
                          onVote: _mine ? null : _vote,
                          onQuestion: _mine ? _showAnswers : _answer,
                          onMention: (u) =>
                              _paused(() => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => ProfileScreen(username: u)))),
                          onMentions: (list) => _paused(
                            () => showActions(context, [
                              for (final u in list)
                                SheetAction(
                                  '@$u',
                                  Icons.person_outline_rounded,
                                  () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(builder: (_) => ProfileScreen(username: u))),
                                ),
                            ]),
                          ),
                          onLink: (url) => _paused(() => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        // yuqoridagi soya
        const IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.black54, Colors.transparent, Colors.transparent, Colors.black45],
                stops: [0, 0.18, 0.75, 1],
              ),
            ),
          ),
        ),
        // ---- progress va sarlavha ----
        SafeArea(
          child: AnimatedOpacity(
            opacity: _holding ? 0 : 1,
            duration: const Duration(milliseconds: 150),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Row(
                    children: [
                      for (var i = 0; i < g.stories.length; i++)
                        Expanded(
                          child: Container(
                            height: 3,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(2)),
                            child: i < _index
                                ? Container(
                                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
                                  )
                                : i == _index
                                ? AnimatedBuilder(
                                    animation: _progress,
                                    builder: (_, _) => FractionallySizedBox(
                                      alignment: Alignment.centerLeft,
                                      widthFactor: _progress.value,
                                      child: Container(
                                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
                                      ),
                                    ),
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 4, 0),
                  child: Row(
                    children: [
                      if (s.collabs.isNotEmpty)
                        StackedAvatars(first: g.user, second: s.collabs.first, size: 34, edge: Colors.black, onTap: () => _openCollabs(g.user, s))
                      else
                        Avatar(
                          user: g.user,
                          size: 34,
                          ring: 'none',
                          onTap: () {
                            Navigator.pop(context);
                            openProfile(context, g.user.username);
                          },
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    g.title ??
                                        (s.collabs.isEmpty
                                            ? g.user.username
                                            : '${g.user.username} ${context.t('and_word')} ${s.collabs.length == 1 ? s.collabs.first.username : '${s.collabs.length}'}'),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  timeAgo(context, s.createdAt),
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                                  ),
                                ),
                                if (s.closeFriends) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(gradient: Brand.closeFriends, borderRadius: BorderRadius.circular(8)),
                                    child: const Icon(Icons.star_rounded, size: 14, color: Colors.white),
                                  ),
                                ],
                              ],
                            ),
                            // boshqaning story'sidan qo'shilgan (belgilangan): ism ostida asl muallif — bosilsa asl story
                            if (s.origin?.user != null && s.origin!.user!.id != g.user.id && s.origin!.kind == 'mention')
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _openOrigin,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 1, bottom: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                        Icons.repeat_rounded,
                                        size: 14,
                                        color: Colors.white,
                                        shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          context.t('story_of', {'u': s.origin!.user!.username}),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            // ulashilgan reels: ism ostida "▶ To'liq reelni ko'rish"
                            if (s.post != null)
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: _openShared,
                                child: Padding(
                                  padding: const EdgeInsets.only(top: 1, bottom: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        s.post!.isReel ? Icons.play_arrow_rounded : Icons.grid_view_rounded,
                                        size: s.post!.isReel ? 17 : 13,
                                        color: Colors.white,
                                        shadows: const [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                                      ),
                                      const SizedBox(width: 3),
                                      Flexible(child: _sharedLabel(s.post!)),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_mine)
                        IconButton(
                          icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
                          onPressed: _ownerMenu,
                        ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Colors.white),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (s.caption.isNotEmpty)
          Positioned(
            left: 20,
            right: 20,
            bottom: s.post != null ? 150 : 130,
            child: Center(
              child: Glass(
                radius: 18,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Text(
                  s.caption,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        // ---- ulashilgan reels muallifi (media ustida, chap pastda) ----
        if (s.post != null)
          Positioned(
            left: 14,
            bottom: 86 + MediaQuery.of(context).padding.bottom,
            child: AnimatedOpacity(
              opacity: _holding || _typing ? 0 : 1,
              duration: const Duration(milliseconds: 150),
              child: GestureDetector(
                onTap: _openShared,
                child: MediaGlass(
                  radius: 14,
                  padding: const EdgeInsets.fromLTRB(5, 5, 11, 5),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Avatar(user: s.post!.user, size: 22, ring: 'none'),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: width * 0.5),
                        child: Text(
                          s.post!.user.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                      if (s.post!.isReel) ...[const SizedBox(width: 6), const Icon(Icons.slow_motion_video_rounded, size: 15)],
                    ],
                  ),
                ),
              ),
            ),
          ),
        // ---- "To'liq reelni ko'rish >" pufagi (bosilgan joyda) ----
        if (_bubble != null && s.post != null)
          Positioned(
            left: _bubble!.dx,
            top: _bubble!.dy,
            child: FractionalTranslation(
              translation: const Offset(-0.5, -1.1),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.7, end: 1),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutBack,
                builder: (_, v, child) => Transform.scale(scale: v, alignment: Alignment.bottomCenter, child: child),
                child: GestureDetector(
                  onTap: _openShared,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 16, offset: Offset(0, 4))],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 11, 10, 11),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                context.t(s.post!.isReel ? 'watch_full_reel' : 'view_full_post'),
                                style: const TextStyle(color: Colors.black, fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.chevron_right_rounded, color: Colors.black, size: 22),
                            ],
                          ),
                        ),
                      ),
                      CustomPaint(size: const Size(16, 8), painter: _BubbleTail()),
                    ],
                  ),
                ),
              ),
            ),
          ),
        // ---- meni belgilashgan: "Story'ingizga qo'shish" ----
        if (s.mentionsMe && !_mine)
          Positioned(
            left: 0,
            right: 0,
            bottom: 78 + MediaQuery.of(context).padding.bottom,
            child: AnimatedOpacity(
              opacity: _holding || _typing ? 0 : 1,
              duration: const Duration(milliseconds: 150),
              child: Center(
                child: GestureDetector(
                  onTap: _addToMyStory,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 14, offset: Offset(0, 4))],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_adding)
                          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                        else
                          const Icon(Icons.add_circle_outline_rounded, color: Colors.black, size: 20),
                        const SizedBox(width: 8),
                        Text(
                          context.t('add_to_your_story'),
                          style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w700, fontSize: 14.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        // ---- pastki panel ----
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, 8, 12, 10 + MediaQuery.of(context).viewInsets.bottom),
              child: _mine
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: GestureDetector(
                        onTap: _showViewers,
                        child: Glass(
                          radius: 20,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.visibility_outlined, color: Colors.white, size: 18),
                              const SizedBox(width: 6),
                              Text(
                                '${s.viewCount ?? 0} ${context.t('views')}',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_typing)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                for (final e in ['😂', '😮', '😍', '😢', '👏', '🔥', '🎉', '💯'])
                                  GestureDetector(
                                    onTap: () => _sendReply(e, reaction: true),
                                    child: Text(e, style: const TextStyle(fontSize: 30)),
                                  ),
                              ],
                            ),
                          ),
                        Row(
                          children: [
                            Expanded(
                              child: Theme(
                                data: ThemeData.dark(),
                                child: GlassField(
                                  controller: _reply,
                                  focusNode: _focus,
                                  radius: 26,
                                  hint: context.t('send_message_story'),
                                  onSubmitted: _sendReply,
                                ),
                              ),
                            ),
                            IconButton(
                              icon: Icon(
                                s.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: s.liked ? Brand.like : Colors.white,
                                size: 28,
                              ),
                              onPressed: _toggleLike,
                            ),
                            IconButton(
                              icon: const Icon(Icons.send_rounded, color: Colors.white, size: 26),
                              onPressed: () => _sendReply(_reply.text),
                            ),
                          ],
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Pufak ostidagi kichik uchburchak
class _BubbleTail extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_BubbleTail old) => false;
}

/// Story ortidagi xira fon: shu rasmning juda kichik nusxasi kattalashtiriladi (arzon "blur")
class StoryBackdrop extends StatelessWidget {
  const StoryBackdrop({super.key, required this.url});
  final String url;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      CachedNetworkImage(
        imageUrl: Api.instance.media(url),
        memCacheWidth: 24,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        fadeInDuration: Duration.zero,
        errorWidget: (_, _, _) => const SizedBox.shrink(),
      ),
      const ColoredBox(color: Color(0x47000000)),
    ],
  );
}
