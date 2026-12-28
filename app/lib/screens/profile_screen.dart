import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/kalit.dart';
import '../ui/notes.dart';
import 'accounts_sheet.dart';
import 'chat_screen.dart';
import 'create_screen.dart';
import 'edit_profile_screen.dart';
import 'follow_list_screen.dart';
import 'qr_screen.dart';
import 'scan_screen.dart';
import 'settings_screen.dart';
import 'story_viewer.dart';
import 'verify_screen.dart';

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

  /// profilning "Repostlar" bo'limi
  List<Post>? _reposts;
  List<Highlight> _highlights = [];
  int _seenVersion = -1;

  bool get _isMe => _user != null && _user!.followStatus == 'self';

  @override
  void dispose() {
    _app?.removeListener(_onApp);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  AppState? _app;

  void _onApp() {
    final v = _app!.feedVersion;
    if (v != _seenVersion) {
      _seenVersion = v;
      if (widget.isTab) _load();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.read(context);
    if (!identical(s, _app)) {
      _app?.removeListener(_onApp);
      _app = s..addListener(_onApp);
      _seenVersion = s.feedVersion;
    }
  }

  Future<void> _load() async {
    // oldin ochilgan profil — internetni kutmasdan darhol ko'rinadi, keyin yangilanadi
    if (_user == null) {
      final cu = Api.instance.peek('/users/${widget.username}');
      if (cu != null) {
        final u = User.fromJson(cu['user'] as Json);
        final cp = Api.instance.peek('/users/${u.username}/posts');
        final ch = Api.instance.peek('/stories/highlights/${u.id}');
        _user = u;
        if (cp != null) _posts = (cp['posts'] as List).cast<Json>().map(Post.fromJson).toList();
        if (ch != null) _highlights = (ch['highlights'] as List).cast<Json>().map(Highlight.fromJson).toList();
      }
    }
    try {
      // postlar profil bilan bir vaqtda so'raladi (ketma-ket kutilmaydi)
      final early = Api.instance.get('/users/${widget.username}/posts').then<Json?>((v) => v, onError: (_) => null);
      final r = await Api.instance.get('/users/${widget.username}');
      final u = User.fromJson(r['user'] as Json);
      if (!mounted) return;
      // yangilanishda eski ro'yxatlar yangisi kelguncha ko'rinib turadi (sahifa sakramaydi)
      setState(() {
        _user = u;
        _error = null;
        if (!u.canSee) _posts = null;
        if (_tab != 1) _reels = null;
        if (_tab != 2) _reposts = null;
        if (_tab != 3) _tagged = null;
      });
      if (u.canSee) {
        final res = await Future.wait([
          early.then((v) async => v ?? await Api.instance.get('/users/${u.username}/posts')),
          Api.instance.get('/stories/highlights/${u.id}'),
        ]);
        if (!mounted) return;
        setState(() {
          _posts = (res[0]['posts'] as List).cast<Json>().map(Post.fromJson).toList();
          _highlights = (res[1]['highlights'] as List).cast<Json>().map(Highlight.fromJson).toList();
        });
        _loadTab(_tab, force: true);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadTab(int i, {bool force = false}) async {
    final u = _user;
    if (u == null || !u.canSee) return;
    if (i == 1 && (_reels == null || force)) {
      final r = await Api.instance.get('/users/${u.username}/reels');
      if (mounted) setState(() => _reels = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
    } else if (i == 2 && (_reposts == null || force)) {
      final r = await Api.instance.get('/users/${u.username}/reposts');
      if (mounted) setState(() => _reposts = (r['posts'] as List).cast<Json>().map(Post.fromJson).toList());
    } else if (i == 3 && (_tagged == null || force)) {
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
      pushFull(context, ChatScreen(conversation: Conversation.fromJson(r['conversation'] as Json)));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  void _otherMenu(BuildContext anchor) {
    final u = _user!;
    showGlassMenu(anchor, [
      SheetAction(context.t('qr_code'), Icons.qr_code_2_rounded, () => push(context, ProfileQrScreen(user: u))),
      SheetAction(context.t(u.mutedPosts || u.mutedStories ? 'unmute' : 'mute'), Icons.volume_off_outlined, () => _muteSheet(u)),
      SheetAction(context.t(u.closeFriend ? 'remove_close_friend' : 'add_close_friend'), Icons.stars_rounded, () async {
        final r = u.closeFriend ? await Api.instance.delete('/users/${u.username}/close-friend') : await Api.instance.post('/users/${u.username}/close-friend');
        setState(() => u.closeFriend = r['closeFriend'] == true);
      }),
      if (u.followsYou)
        SheetAction(context.t('remove_follower'), Icons.person_remove_outlined, () async {
          await Api.instance.delete('/users/${u.username}/follower');
          _load();
        }),
      SheetAction(context.t('copy_link'), Icons.link_rounded, () {
        Clipboard.setData(ClipboardData(text: '${Api.instance.baseUrl}/@${u.username}'));
        toast(context, context.t('link_copied'));
      }),
      null,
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

  /// Ovozsiz qilish: postlar va/yoki story'lar lentada ko'rinmaydi, obuna saqlanadi
  void _muteSheet(User u) {
    showGlassSheet(context, (ctx) => _MuteSheet(user: u, onChanged: () => setState(() {})));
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
        leading: widget.isTab ? GlassIconButton(icon: Icons.add_rounded, size: 28, onTap: () => openCreate(context)) : null,
        titleWidget: GestureDetector(
          // o'z profilida nom bosilsa — akkauntlar orasida almashish
          onTap: _isMe ? () => showAccountSwitcher(context) : null,
          behavior: HitTestBehavior.opaque,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (u?.isPrivate ?? false) ...[Icon(Icons.lock_rounded, size: 14, color: context.fg), const SizedBox(width: 4)],
              Flexible(
                child: Text(
                  widget.username,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: context.fg),
                ),
              ),
              if (u?.verified ?? false) VerifiedBadge(size: 15, onTap: () => showVerifiedInfo(context, u!)),
              if (_isMe) Icon(Icons.keyboard_arrow_down_rounded, size: 20, color: context.fg),
            ],
          ),
        ),
        actions: [
          // o'z profilida: boshqalarning QR kodini skanerlash (telefon ilovasida)
          if (_isMe && !kIsWeb) GlassIconButton(icon: Icons.qr_code_scanner_rounded, size: 23, onTap: () => openQrScanner(context)),
          if (_isMe)
            ListenableBuilder(
              listenable: AppScope.read(context),
              builder: (context, _) => GlassIconButton(
                icon: Icons.menu_rounded,
                dot: AppScope.read(context).updateAvailable,
                onTap: () => push(context, const SettingsScreen()).then((_) => _load()),
              ),
            )
          else if (u != null)
            Builder(
              builder: (bctx) => GlassIconButton(icon: Icons.more_vert_rounded, size: 23, onTap: () => _otherMenu(bctx)),
            ),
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
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _TabsDelegate(_tab, (i) {
                        setState(() => _tab = i);
                        _loadTab(i);
                      }, MediaQuery.of(context).padding.top),
                    ),
                    ..._grid(),
                  ] else
                    SliverToBoxAdapter(
                      child: Glass(
                        margin: const EdgeInsets.all(12),
                        radius: 26,
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          children: [
                            Icon(Icons.lock_outline_rounded, size: 48, color: context.fg),
                            const SizedBox(height: 10),
                            Text(
                              context.t('private_hint'),
                              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: context.fg),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              context.t('private_hint2'),
                              textAlign: TextAlign.center,
                              style: TextStyle(color: context.fgMuted),
                            ),
                          ],
                        ),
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            n,
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.fg),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: context.fg),
          ),
        ],
      ),
    ),
  );

  Future<void> _addStory() => openCreate(context, initialMode: CreateMode.story).then((_) => _load());

  /// Avatar ustidagi zametka pufagi (o'zimda — bo'sh bo'lsa "Zametka…" — bosilsa yozish oynasi)
  bool _hasBubble(User u) => u.note != null || _isMe;

  Future<void> _tapNote(User u) async {
    final n = u.note;
    if (n == null) {
      final created = await openNoteEditor(context);
      if (created != null && mounted) setState(() => u.note = created);
      return;
    }
    await showNoteSheet(context, n, onChanged: _load);
  }

  Widget _avatar(User u) {
    final ring = u.story != 'none';
    // bosib turilsa — rasm kattalashib ko'rinadi (o'zimniki ham, boshqalarniki ham)
    final av = GestureDetector(
      onLongPress: () => showAvatarZoom(context, u),
      child: Avatar(user: u, size: 76, openStory: false, onTap: ring ? _openStory : (_isMe ? _addStory : null)),
    );
    if (!_hasBubble(u)) return _avatarCore(u, av);
    // pufak avatar ustida (bosiladigan joyi ham Stack ichida bo'lishi uchun avatar pastga suriladi)
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(padding: const EdgeInsets.only(top: 40), child: _avatarCore(u, av)),
        Positioned(
          left: 0,
          top: 0,
          child: GestureDetector(
            onTap: () => _tapNote(u),
            child: NoteBubble(note: u.note, text: u.note == null ? '' : null, maxWidth: 98),
          ),
        ),
      ],
    );
  }

  Widget _avatarCore(User u, Widget av) {
    if (!_isMe) return av;
    // o'z profilida: story qo'shish uchun "+" belgisi
    return Stack(
      clipBehavior: Clip.none,
      children: [
        av,
        Positioned(
          right: -2,
          bottom: -2,
          child: GestureDetector(
            onTap: _addStory,
            child: Container(
              width: 26,
              height: 26,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(shape: BoxShape.circle, color: context.bg),
              child: GlassPill(circle: true, shadow: false, child: Icon(Icons.add_rounded, size: 16, color: context.onPill)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _btn(String label, VoidCallback onTap, {bool primary = false}) => Expanded(
    child: GlassButton(label: label, primary: primary, height: 34, onTap: onTap),
  );

  Widget _header(User u) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _avatar(u),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (u.name.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          u.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: context.fg),
                        ),
                      ),
                    Row(
                      children: [
                        _stat(compactNum(u.postCount), context.t('posts'), null),
                        _stat(
                          compactNum(u.followerCount),
                          context.t('followers'),
                          u.canSee ? () => push(context, FollowListScreen(username: u.username, initialTab: 0)).then((_) => _load()) : null,
                        ),
                        _stat(
                          compactNum(u.followingCount),
                          context.t('following'),
                          u.canSee ? () => push(context, FollowListScreen(username: u.username, initialTab: 1)).then((_) => _load()) : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (u.bio.isNotEmpty) RichCaption(text: u.bio, maxLines: 4),
          if (u.website.isNotEmpty)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => openUrl(context, u.website),
              child: Padding(
                padding: const EdgeInsets.only(top: 3, bottom: 3),
                child: Row(
                  children: [
                    Icon(Icons.link_rounded, size: 15, color: context.fg),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        u.website.replaceFirst(RegExp(r'^https?://'), ''),
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: context.fg, fontWeight: FontWeight.w600, fontSize: 13.5),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (u.mutual.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 20.0 + 14 * (u.mutual.length - 1),
                    height: 20,
                    child: Stack(
                      children: [
                        for (var i = 0; i < u.mutual.length; i++)
                          Positioned(
                            left: i * 14.0,
                            child: Avatar(user: u.mutual[i], size: 20, ring: 'none'),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      context.t('followed_by', {'u': u.mutual.map((m) => m.username).join(', ')}),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: context.fgMuted),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (_isMe) ...[
                _btn(context.t('edit_profile'), () => push(context, const EditProfileScreen()).then((_) => _load())),
                const SizedBox(width: 6),
                // "Profilni ulashish" — QR kod va havola
                _btn(context.t('share_profile'), () => push(context, ProfileQrScreen(user: u))),
                const SizedBox(width: 6),
                _SquareGlass(icon: Icons.person_add_alt_1_outlined, onTap: () => push(context, const DiscoverPeopleScreen())),
              ] else if (u.blocked)
                _btn(context.t('unblock'), () async {
                  await Api.instance.delete('/users/${u.username}/block');
                  _load();
                }, primary: true)
              else ...[
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: FollowButton(user: u, compact: true, onChanged: (_) => _load()),
                  ),
                ),
                const SizedBox(width: 6),
                _btn(context.t('message'), _message),
                const SizedBox(width: 6),
                _SquareGlass(icon: Icons.person_add_alt_1_outlined, onTap: () => push(context, const DiscoverPeopleScreen())),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _highlightsRow(User u) {
    if (_highlights.isEmpty && !_isMe) return const SizedBox.shrink();
    return SizedBox(
      height: 96,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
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
                child: Icon(Icons.add_rounded, size: 28, color: context.fg),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _grid() {
    final list = switch (_tab) {
      1 => _reels,
      2 => _reposts,
      3 => _tagged,
      _ => _posts,
    };
    if (list == null) return const [SliverToBoxAdapter(child: Loader())];
    if (list.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 30),
            child: EmptyState(
              icon: switch (_tab) {
                2 => Icons.repeat_rounded,
                3 => Icons.person_pin_outlined,
                _ => Icons.photo_camera_outlined,
              },
              title: context.t(_isMe && _tab == 0 ? 'share_first' : (_tab == 2 ? 'no_reposts' : 'no_posts')),
              action: _isMe && _tab == 0 ? GlassButton(label: context.t('new_post'), expand: false, onTap: () => openCreate(context)) : null,
            ),
          ),
        ),
      ];
    }
    return [PostGrid(posts: list, reels: _tab == 1)];
  }
}

class _HighlightBubble extends StatelessWidget {
  const _HighlightBubble({required this.title, required this.child});
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 74,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: context.hairline, width: 1),
            ),
            child: ClipOval(
              child: SizedBox(
                width: 58,
                height: 58,
                child: ColoredBox(
                  color: context.fieldFill,
                  child: Center(child: child),
                ),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: context.fg),
          ),
        ],
      ),
    );
  }
}

class _TabsDelegate extends SliverPersistentHeaderDelegate {
  _TabsDelegate(this.tab, this.onTap, this.topPad);
  final int tab;
  final ValueChanged<int> onTap;
  final double topPad;

  @override
  double get minExtent => 44 + topPad;
  @override
  double get maxExtent => 44 + topPad;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final icons = [Icons.grid_on_rounded, Icons.smart_display_outlined, Icons.repeat_rounded, Icons.person_pin_outlined];
    final pinned = shrinkOffset > 0 || overlapsContent;
    final bar = Container(
      padding: EdgeInsets.only(top: topPad * (pinned ? 1 : 0)),
      color: context.bg.withValues(alpha: pinned ? 0.75 : 1),
      alignment: Alignment.bottomCenter,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth / icons.length;
          return SizedBox(
            height: 44,
            child: Stack(
              children: [
                Row(
                  children: [
                    for (var i = 0; i < icons.length; i++)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onTap(i),
                          child: Center(child: Icon(icons[i], size: 25, color: tab == i ? context.fg : context.fgMuted)),
                        ),
                      ),
                  ],
                ),
                Positioned(left: 0, right: 0, bottom: 0, child: Divider(height: 0.5, thickness: 0.5, color: context.hairline)),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  left: w * tab + w * 0.15,
                  width: w * 0.7,
                  bottom: 0,
                  child: Container(height: 1.6, color: context.fg),
                ),
              ],
            ),
          );
        },
      ),
    );
    // Faqat yopishib qolganda (kontent ostidan o'tganda) xiralashtiriladi
    if (!pinned) return bar;
    return ClipRect(
      child: BackdropFilter.grouped(filter: liquidFilter(20), child: bar),
    );
  }

  @override
  bool shouldRebuild(_TabsDelegate old) => old.tab != tab || old.topPad != topPad;
}

/// Kvadrat shisha tugma (profil sarlavhasidagi qo'shimcha tugma)
class _SquareGlass extends StatelessWidget {
  const _SquareGlass({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Glass(
      radius: 17,
      shadow: false,
      strength: 1.3,
      child: SizedBox(width: 40, height: 34, child: Icon(icon, size: 19, color: context.fg)),
    ),
  );
}

/// "Odamlarni kashf etish" — tavsiya etilgan akkauntlar
class DiscoverPeopleScreen extends StatefulWidget {
  const DiscoverPeopleScreen({super.key});
  @override
  State<DiscoverPeopleScreen> createState() => _DiscoverPeopleScreenState();
}

class _DiscoverPeopleScreenState extends State<DiscoverPeopleScreen> {
  List<User>? _users;
  @override
  void initState() {
    super.initState();
    Api.instance
        .get('/users/suggestions')
        .then((r) {
          if (mounted) setState(() => _users = (r['users'] as List).cast<Json>().map(User.fromJson).toList());
        })
        .catchError((_) {
          if (mounted) setState(() => _users = []);
        });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('discover_people')),
      body: _users == null
          ? const Loader()
          : _users!.isEmpty
          ? EmptyState(icon: Icons.people_outline_rounded, title: context.t('no_results'))
          : ListView(
              padding: EdgeInsets.only(top: topInset(context) + 4, bottom: bottomInset(context)),
              children: [
                for (final u in _users!)
                  UserTile(user: u, subtitle: u.reason == 'mutual' ? context.t('mutual') : (u.name.isNotEmpty ? u.name : context.t('popular'))),
              ],
            ),
    );
  }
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
      appBar: GlassTopBar(
        title: context.t('new_highlight'),
        actions: [TextButton(onPressed: _busy || _sel.isEmpty ? null : _save, child: Text(context.t('done')))],
      ),
      body: CustomScrollView(
        slivers: [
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
                  crossAxisCount: 3,
                  childAspectRatio: 9 / 16,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                ),
                delegate: SliverChildBuilderDelegate((_, i) {
                  final s = widget.stories[i];
                  final sel = _sel.contains(s.id);
                  return GestureDetector(
                    onTap: () => setState(() => sel ? _sel.remove(s.id) : _sel.add(s.id)),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          s.isVideo ? VideoThumb(url: s.url, thumb: s.thumb) : NetImage(s.url),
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
                        ],
                      ),
                    ),
                  );
                }, childCount: widget.stories.length),
              ),
            ),
          SliverToBoxAdapter(child: SizedBox(height: bottomInset(context))),
        ],
      ),
    );
  }
}

class _MuteSheet extends StatefulWidget {
  const _MuteSheet({required this.user, required this.onChanged});
  final User user;
  final VoidCallback onChanged;
  @override
  State<_MuteSheet> createState() => _MuteSheetState();
}

class _MuteSheetState extends State<_MuteSheet> {
  Future<void> _set({bool? posts, bool? stories}) async {
    final u = widget.user;
    final old = (u.mutedPosts, u.mutedStories);
    setState(() {
      if (posts != null) u.mutedPosts = posts;
      if (stories != null) u.mutedStories = stories;
    });
    try {
      final r = await Api.instance.post('/users/${u.username}/mute', {'posts': ?posts, 'stories': ?stories});
      u.mutedPosts = r['mutedPosts'] == true;
      u.mutedStories = r['mutedStories'] == true;
      if (mounted) AppScope.read(context).bumpFeed();
    } catch (e) {
      u.mutedPosts = old.$1;
      u.mutedStories = old.$2;
      if (mounted) toast(context, context.err(e));
    }
    if (mounted) setState(() {});
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.user;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text(
                context.t('mute'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.fg),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                context.t('mute_hint', {'u': u.username}),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: context.fgMuted, height: 1.3),
              ),
            ),
            KalitTile(
              title: Text(context.t('mute_posts'), style: TextStyle(color: context.fg)),
              value: u.mutedPosts,
              onChanged: (v) => _set(posts: v),
            ),
            KalitTile(
              title: Text(context.t('stories'), style: TextStyle(color: context.fg)),
              value: u.mutedStories,
              onChanged: (v) => _set(stories: v),
            ),
          ],
        ),
      ),
    );
  }
}
