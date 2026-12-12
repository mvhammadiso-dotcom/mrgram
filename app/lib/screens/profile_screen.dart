import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'chat_screen.dart';
import 'create_screen.dart';
import 'edit_profile_screen.dart';
import 'follow_list_screen.dart';
import 'settings_screen.dart';
import 'story_viewer.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.username, this.isTab = false});
  final String username;
  final bool isTab;
  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  User? _user;
  Object? _error;
  int _tab = 0;
  List<Post>? _posts;
  List<Post>? _reels;
  List<Post>? _tagged;
  List<Highlight> _highlights = [];
  int _seenVersion = -1;

  bool get _isMe => _user != null && _user!.followStatus == 'self';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final v = AppScope.of(context).feedVersion;
    if (_seenVersion != -1 && v != _seenVersion && widget.isTab) _load();
    _seenVersion = v;
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/users/${widget.username}');
      final u = User.fromJson(r['user'] as Json);
      if (!mounted) return;
      setState(() {
        _user = u;
        _error = null;
        _posts = null;
        _reels = null;
        _tagged = null;
      });
      if (u.canSee) {
        final res = await Future.wait([
          Api.instance.get('/users/${u.username}/posts'),
          Api.instance.get('/stories/highlights/${u.id}'),
        ]);
        if (!mounted) return;
        setState(() {
          _posts = (res[0]['posts'] as List).cast<Json>().map(Post.fromJson).toList();
          _highlights = (res[1]['highlights'] as List).cast<Json>().map(Highlight.fromJson).toList();
        });
        _loadTab(_tab);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadTab(int i) async {
    final u = _user;
    if (u == null || !u.canSee) return;
    if (i == 1 && _reels == null) {
      final r = await Api.instance.get('/users/${u.username}/reels');
      if (mounted) setState(() => _reels = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
    } else if (i == 2 && _tagged == null) {
      final r = await Api.instance.get('/users/${u.username}/tagged');
      if (mounted) setState(() => _tagged = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
    }
  }

  Future<void> _openStory() async {
    final u = _user!;
    final r = await Api.instance.get('/stories/user/${u.id}');
    final stories = (r['stories'] as List).cast<Json>().map(Story.fromJson).toList();
    if (!mounted || stories.isEmpty) return;
    await openStories(context, [StoryGroup(user: u, stories: stories)], 0);
    if (mounted) setState(() => u.story = 'seen');
  }

  Future<void> _message() async {
    try {
      final r = await Api.instance.post('/dm/direct/${_user!.id}');
      if (!mounted) return;
      push(context, ChatScreen(conversation: Conversation.fromJson(r['conversation'] as Json)));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  void _otherMenu() {
    final u = _user!;
    showActions(context, [
      SheetAction(context.t(u.closeFriend ? 'remove_close_friend' : 'add_close_friend'), Icons.stars_rounded, () async {
        final r = u.closeFriend
            ? await Api.instance.delete('/users/${u.username}/close-friend')
            : await Api.instance.post('/users/${u.username}/close-friend');
        setState(() => u.closeFriend = r['closeFriend'] == true);
      }),
      if (u.followsYou)
        SheetAction(context.t('remove_follower'), Icons.person_remove_outlined, () async {
          await Api.instance.delete('/users/${u.username}/follower');
          _load();
        }),
      SheetAction(context.t('copy_link'), Icons.link_rounded, () {
        Clipboard.setData(ClipboardData(text: '${Api.instance.baseUrl}/@${u.username}'));
        toast(context, context.t('copy_link'));
      }),
      SheetAction(context.t(u.blocked ? 'unblock' : 'block'), Icons.block_rounded, () async {
        if (!u.blocked) {
          final ok = await confirmDialog(context, '${context.t('block')} @${u.username}?', context.t('block'), context.t('cancel'));
          if (!ok) return;
        }
        u.blocked ? await Api.instance.delete('/users/${u.username}/block') : await Api.instance.post('/users/${u.username}/block');
        _load();
      }, danger: true),
      SheetAction(context.t('report'), Icons.flag_outlined, () async {
        await Api.instance.post('/report', {'type': 'user', 'id': u.id});
        if (mounted) toast(context, context.t('reported'));
      }, danger: true),
    ]);
  }

  Future<void> _newHighlight() async {
    final r = await Api.instance.get('/stories/archive');
    final stories = (r['stories'] as List).cast<Json>().map(Story.fromJson).toList();
    if (!mounted) return;
    final created = await push<bool>(context, HighlightEditor(stories: stories));
    if (created == true) _load();
  }

  void _highlightMenu(Highlight h) {
    if (!_isMe) return;
    showActions(context, [
      SheetAction(context.t('delete'), Icons.delete_outline_rounded, () async {
        await Api.instance.delete('/stories/highlights/${h.id}');
        _load();
      }, danger: true),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final u = _user;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        back: !widget.isTab,
        titleWidget: Row(children: [
          if (u?.isPrivate ?? false) Icon(Icons.lock_outline_rounded, size: 16, color: context.fg),
          if (u?.isPrivate ?? false) const SizedBox(width: 4),
          Flexible(
            child: Text(widget.username,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: context.fg)),
          ),
          if (u?.verified ?? false) const VerifiedBadge(size: 16),
        ]),
        actions: [
          if (_isMe) ...[
            GlassIconButton(icon: Icons.add_box_outlined, onTap: () => openCreate(context)),
            GlassIconButton(icon: Icons.menu_rounded, onTap: () => push(context, const SettingsScreen()).then((_) => _load())),
          ] else if (u != null)
            GlassIconButton(icon: Icons.more_horiz_rounded, onTap: _otherMenu),
        ],
      ),
      body: _error != null
          ? EmptyState(
              icon: Icons.person_off_outlined,
              title: context.err(_error!),
              action: GlassButton(label: context.t('retry'), expand: false, onTap: _load),
            )
          : u == null
              ? const Loader()
              : RefreshIndicator(
                  edgeOffset: topInset(context),
                  onRefresh: _load,
                  child: CustomScrollView(
                    physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
                      SliverToBoxAdapter(child: _header(u)),
                      if (u.canSee) ...[
                        SliverToBoxAdapter(child: _highlightsRow(u)),
                        SliverPersistentHeader(pinned: true, delegate: _TabsDelegate(_tab, (i) {
                          setState(() => _tab = i);
                          _loadTab(i);
                        }, MediaQuery.of(context).padding.top)),
                        ..._grid(),
                      ] else
                        SliverToBoxAdapter(
                          child: Glass(
                            margin: const EdgeInsets.all(12),
                            radius: 26,
                            padding: const EdgeInsets.all(28),
                            child: Column(children: [
                              Icon(Icons.lock_outline_rounded, size: 48, color: context.fg),
                              const SizedBox(height: 10),
                              Text(context.t('private_hint'),
                                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: context.fg)),
                              const SizedBox(height: 4),
                              Text(context.t('private_hint2'), textAlign: TextAlign.center, style: TextStyle(color: context.fgMuted)),
                            ]),
                          ),
                        ),
                      SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
                    ],
                  ),
                ),
    );
  }

  Widget _stat(String n, String label, VoidCallback? onTap) => Expanded(
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Column(children: [
            Text(n, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: context.fg)),
            Text(label, style: TextStyle(fontSize: 13, color: context.fgMuted)),
          ]),
        ),
      );

  Widget _header(User u) {
    return Glass(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      radius: 30,
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Avatar(
            user: u,
            size: 86,
            onTap: u.story != 'none' ? _openStory : (_isMe ? () => push(context, const EditProfileScreen()).then((_) => _load()) : null),
          ),
          const SizedBox(width: 12),
          _stat(compactNum(u.postCount), context.t('posts'), null),
          _stat(compactNum(u.followerCount), context.t('followers'),
              u.canSee ? () => push(context, FollowListScreen(username: u.username, initialTab: 0)).then((_) => _load()) : null),
          _stat(compactNum(u.followingCount), context.t('following'),
              u.canSee ? () => push(context, FollowListScreen(username: u.username, initialTab: 1)).then((_) => _load()) : null),
        ]),
        const SizedBox(height: 12),
        if (u.name.isNotEmpty) Text(u.name, style: TextStyle(fontWeight: FontWeight.w700, color: context.fg)),
        if (u.bio.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: RichCaption(text: u.bio)),
        if (u.website.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(children: [
              Icon(Icons.link_rounded, size: 16, color: context.fg),
              const SizedBox(width: 4),
              Flexible(
                child: Text(u.website.replaceFirst(RegExp(r'^https?://'), ''),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: context.fg, fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        if (u.mutual.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              SizedBox(
                width: 20.0 + 14 * (u.mutual.length - 1),
                height: 22,
                child: Stack(children: [
                  for (var i = 0; i < u.mutual.length; i++)
                    Positioned(left: i * 14.0, child: Avatar(user: u.mutual[i], size: 22, ring: 'none')),
                ]),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(context.t('followed_by', {'u': u.mutual.map((m) => m.username).join(', ')}),
                    maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.fgMuted)),
              ),
            ]),
          ),
        const SizedBox(height: 14),
        Row(children: [
          if (_isMe) ...[
            Expanded(
              child: GlassButton(
                label: context.t('edit_profile'),
                primary: false,
                height: 40,
                onTap: () => push(context, const EditProfileScreen()).then((_) => _load()),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: GlassButton(
                label: context.t('share_profile'),
                primary: false,
                height: 40,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: '${Api.instance.baseUrl}/@${u.username}'));
                  toast(context, context.t('copy_link'));
                },
              ),
            ),
          ] else if (u.blocked)
            Expanded(
              child: GlassButton(
                label: context.t('unblock'),
                height: 40,
                onTap: () async {
                  await Api.instance.delete('/users/${u.username}/block');
                  _load();
                },
              ),
            )
          else ...[
            Expanded(child: FollowButton(user: u, onChanged: (_) => _load())),
            const SizedBox(width: 8),
            Expanded(child: GlassButton(label: context.t('message'), primary: false, height: 40, onTap: _message)),
          ],
        ]),
      ]),
    );
  }

  Widget _highlightsRow(User u) {
    if (_highlights.isEmpty && !_isMe) return const SizedBox.shrink();
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        children: [
          for (final h in _highlights)
            GestureDetector(
              onTap: () => openStories(context, [StoryGroup(user: u, stories: h.stories, title: h.title)], 0),
              onLongPress: () => _highlightMenu(h),
              child: _HighlightBubble(title: h.title, child: NetImage(h.cover)),
            ),
          if (_isMe)
            GestureDetector(
              onTap: _newHighlight,
              child: _HighlightBubble(
                title: context.t('new_highlight'),
                child: Icon(Icons.add_rounded, size: 32, color: context.fg),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _grid() {
    final list = switch (_tab) { 1 => _reels, 2 => _tagged, _ => _posts };
    if (list == null) return const [SliverToBoxAdapter(child: Loader())];
    if (list.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 30),
            child: EmptyState(
              icon: _tab == 2 ? Icons.person_pin_outlined : Icons.photo_camera_outlined,
              title: context.t(_isMe && _tab == 0 ? 'share_first' : 'no_posts'),
              action: _isMe && _tab == 0
                  ? GlassButton(label: context.t('new_post'), expand: false, onTap: () => openCreate(context))
                  : null,
            ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        sliver: PostGrid(posts: list, reels: _tab == 1),
      ),
    ];
  }
}

class _HighlightBubble extends StatelessWidget {
  const _HighlightBubble({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 80,
      child: Column(children: [
        Glass(
          radius: 34,
          padding: const EdgeInsets.all(3),
          child: ClipOval(child: SizedBox(width: 62, height: 62, child: Center(child: child))),
        ),
        const SizedBox(height: 6),
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.fg)),
      ]),
    );
  }
}

class _TabsDelegate extends SliverPersistentHeaderDelegate {
  _TabsDelegate(this.tab, this.onTap, this.topPad);
  final int tab;
  final ValueChanged<int> onTap;
  final double topPad;

  @override
  double get minExtent => 60 + topPad;
  @override
  double get maxExtent => 60 + topPad;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final icons = [Icons.grid_on_rounded, Icons.smart_display_outlined, Icons.person_pin_outlined];
    return Padding(
      padding: EdgeInsets.only(top: topPad * (shrinkOffset > 0 || overlapsContent ? 1 : 0)),
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Glass(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          radius: 22,
          padding: const EdgeInsets.all(4),
          child: Row(children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: GestureDetector(
                  onTap: () => onTap(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 38,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      color: tab == i ? (context.isDark ? Colors.white.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.8)) : null,
                    ),
                    child: Icon(icons[i], color: tab == i ? context.fg : context.fgMuted),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_TabsDelegate old) => old.tab != tab || old.topPad != topPad;
}

/// Story arxividan highlight yaratish
class HighlightEditor extends StatefulWidget {
  const HighlightEditor({super.key, required this.stories});
  final List<Story> stories;
  @override
  State<HighlightEditor> createState() => _HighlightEditorState();
}

class _HighlightEditorState extends State<HighlightEditor> {
  final _title = TextEditingController();
  final Set<int> _sel = {};
  bool _busy = false;

  Future<void> _save() async {
    if (_sel.isEmpty) return;
    setState(() => _busy = true);
    try {
      await Api.instance.post('/stories/highlights', {'title': _title.text.trim(), 'storyIds': _sel.toList()});
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('new_highlight'), actions: [
        TextButton(onPressed: _busy || _sel.isEmpty ? null : _save, child: Text(context.t('done'))),
      ]),
      body: CustomScrollView(slivers: [
        SliverToBoxAdapter(child: SizedBox(height: topInset(context))),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: GlassField(controller: _title, hint: context.t('highlight_name'), maxLength: 30),
          ),
        ),
        if (widget.stories.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: EmptyState(icon: Icons.history_toggle_off_rounded, title: context.t('stories_archive')),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            sliver: SliverGrid(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, childAspectRatio: 9 / 16, mainAxisSpacing: 4, crossAxisSpacing: 4),
              delegate: SliverChildBuilderDelegate((_, i) {
                final s = widget.stories[i];
                final sel = _sel.contains(s.id);
                return GestureDetector(
                  onTap: () => setState(() => sel ? _sel.remove(s.id) : _sel.add(s.id)),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(fit: StackFit.expand, children: [
                      s.isVideo ? VideoThumb(url: s.url) : NetImage(s.url),
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: sel ? Colors.white : Colors.black26,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                          child: sel ? const Icon(Icons.check_rounded, size: 14, color: Colors.black) : null,
                        ),
                      ),
                    ]),
                  ),
                );
              }, childCount: widget.stories.length),
            ),
          ),
        SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
      ]),
    );
  }
}
