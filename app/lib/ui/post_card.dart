import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../screens/comments_sheet.dart';
import '../screens/create_screen.dart';
import '../screens/post_screen.dart';
import '../screens/search_people_screen.dart';
import '../screens/share_sheet.dart';
import 'common.dart';
import 'glass.dart';
import 'post_social.dart';
import 'media_viewer.dart';

/// Lentadagi post: sarlavha, karusel, amallar, izoh
class PostCard extends StatefulWidget {
  const PostCard({super.key, required this.post, this.onDeleted, this.active = true, this.heroTag, this.list});
  final Post post;
  final VoidCallback? onDeleted;
  final String? heroTag;

  /// Lentadagi boshqa postlar: video bosilganda shu videolar orasida surib ko'riladi
  final List<Post>? list;

  /// ekranda ko'rinib turibdimi (video avtomatik ijrosi uchun)
  final bool active;
  @override
  State<PostCard> createState() => _PostCardState();
}

class _PostCardState extends State<PostCard> {
  int _page = 0;
  int _burst = 0;
  bool _saveBusy = false;
  final _pages = PageController();

  Post get p => widget.post;

  /// Kattalashib ochilish animatsiyasi uchun Hero belgisi
  String get _tag => widget.heroTag ?? 'pc-${p.id}-${identityHashCode(this)}';

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  /// Media bosilganda: video — reels kabi butun ekranda, rasm — butun ekranda kattalashib ochiladi
  Future<void> _expand() async {
    if (p.media.isEmpty) return;
    final page = _page.clamp(0, p.media.length - 1);
    if (p.firstIsVideo && page == 0) {
      openPost(context, p, list: widget.list ?? [p], heroTag: _tag);
      return;
    }
    final back = await openMediaViewer(context, p, initial: page, heroTag: _tag);
    if (back != null && back != _page && mounted && _pages.hasClients) _pages.jumpToPage(back);
  }

  Widget _coverAt(int i) {
    final m = p.media[i.clamp(0, p.media.length - 1)];
    return m.isVideo ? VideoThumb(url: m.url, thumb: m.thumb) : NetImage(m.url);
  }

  Future<void> _like({bool onlyLike = false}) async {
    if (onlyLike && p.liked) return;
    final was = p.liked;
    setState(() {
      p.liked = !was;
      if (p.likeCount != null) p.likeCount = p.likeCount! + (was ? -1 : 1);
    });
    HapticFeedback.lightImpact();
    try {
      final r = was ? await Api.instance.delete('/posts/${p.id}/like') : await Api.instance.post('/posts/${p.id}/like');
      if (mounted) setState(() => p.apply(Post.fromJson(r['post'] as Json)));
    } catch (e) {
      if (mounted) {
        setState(() {
          p.liked = was;
          if (p.likeCount != null) p.likeCount = p.likeCount! + (was ? 1 : -1);
        });
      }
    }
  }

  Future<void> _save([String collection = '']) async {
    if (_saveBusy) return;
    _saveBusy = true;
    final was = p.saved;
    setState(() => p.saved = collection.isNotEmpty ? true : !was);
    try {
      final r = (was && collection.isEmpty)
          ? await Api.instance.delete('/posts/${p.id}/save')
          : await Api.instance.post('/posts/${p.id}/save', {'collection': collection});
      if (mounted) setState(() => p.apply(Post.fromJson(r['post'] as Json)));
      if (mounted && collection.isNotEmpty) toast(context, '${context.t('saved')}: $collection');
    } catch (e) {
      if (mounted) setState(() => p.saved = was);
    } finally {
      _saveBusy = false;
    }
  }

  Future<void> _saveToCollection() async {
    final c = TextEditingController();
    final name = await showGlassSheet<String>(context, (ctx) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              ctx.t('save_to_collection'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: ctx.fg),
            ),
            const SizedBox(height: 12),
            GlassField(controller: c, hint: ctx.t('collection_name'), autofocus: true),
            const SizedBox(height: 14),
            GlassButton(label: ctx.t('save'), onTap: () => Navigator.pop(ctx, c.text.trim())),
          ],
        ),
      );
    });
    if (name != null && name.isNotEmpty) await _save(name);
  }

  void _menu() {
    final me = AppScope.read(context).me!;
    final mine = p.user.id == me.id;
    final collab = p.acceptedCollabs.any((u) => u.id == me.id);
    showActions(context, [
      if (mine) ...[
        SheetAction(context.t('edit'), Icons.edit_outlined, _edit),
        SheetAction(
          context.t('invite_collab'),
          Icons.group_add_outlined,
          _inviteCollabs,
          subtitle: p.collabs.isEmpty ? null : p.collabs.map((u) => '@${u.username}${u.collabStatus == 'pending' ? ' …' : ''}').join(', '),
        ),
        SheetAction(context.t(p.pinned ? 'unpin' : 'pin'), Icons.push_pin_outlined, () => _patch({'pinned': !p.pinned})),
        SheetAction(context.t(p.archived ? 'unarchive' : 'archive_post'), Icons.archive_outlined, () => _patch({'archived': !p.archived})),
        SheetAction(context.t(p.likesHidden ? 'likes' : 'hide_likes'), Icons.favorite_border_rounded, () => _patch({'likesHidden': !p.likesHidden})),
        SheetAction(context.t('turn_off_comments'), Icons.comments_disabled_outlined, () => _patch({'commentsOff': !p.commentsOff})),
      ],
      SheetAction(context.t('save_to_collection'), Icons.bookmark_add_outlined, _saveToCollection),
      SheetAction(context.t('share'), Icons.send_outlined, () => showShareSheet(context, p)),
      SheetAction(context.t('copy_link'), Icons.link_rounded, () {
        Clipboard.setData(ClipboardData(text: '${Api.instance.baseUrl}/p/${p.id}'));
        toast(context, context.t('link_copied'));
      }),
      if (!mine) ...[
        SheetAction(context.t('unfollow'), Icons.person_remove_outlined, () async {
          await Api.instance.delete('/users/${p.user.username}/follow');
          if (mounted) toast(context, '${context.t('unfollow')}: @${p.user.username}');
        }),
        SheetAction(context.t('report'), Icons.flag_outlined, () async {
          await Api.instance.post('/report', {'type': 'post', 'id': p.id});
          if (mounted) toast(context, context.t('reported'));
        }, danger: true),
      ],
      if (collab) SheetAction(context.t('leave_collab'), Icons.group_remove_outlined, () => _leaveCollab(me.id), danger: true),
      if (mine) SheetAction(context.t('delete'), Icons.delete_outline_rounded, _delete, danger: true),
    ]);
  }

  Future<void> _inviteCollabs() async {
    final r = await push<List<User>>(context, SearchPeopleScreen(multi: true, title: context.t('invite_collab')));
    if (r == null || r.isEmpty || !mounted) return;
    try {
      final res = await Api.instance.post('/posts/${p.id}/collabs', {'usernames': r.take(5).map((u) => u.username).toList()});
      if (!mounted) return;
      setState(() => p.apply(Post.fromJson(res['post'] as Json)));
      toast(context, context.t('collab_pending'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _leaveCollab(int myId) async {
    try {
      await Api.instance.delete('/posts/${p.id}/collabs/$myId');
      if (mounted) setState(() => p.collabs = p.collabs.where((u) => u.id != myId).toList());
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _patch(Map<String, dynamic> body) async {
    try {
      final r = await Api.instance.patch('/posts/${p.id}', body);
      if (mounted) setState(() => p.apply(Post.fromJson(r['post'] as Json)));
      if (body.containsKey('archived') && mounted) {
        AppScope.read(context).bumpFeed();
        widget.onDeleted?.call();
      }
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _edit() async {
    final updated = await push<Post>(context, EditPostScreen(post: p));
    if (updated != null && mounted) setState(() => p.apply(updated));
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context, context.t('delete_post_q'), context.t('delete'), context.t('cancel'));
    if (!ok) return;
    try {
      await Api.instance.delete('/posts/${p.id}');
      if (mounted) {
        AppScope.read(context).bumpFeed();
        widget.onDeleted?.call();
      }
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  void _comments() => showComments(context, p).then((_) {
    if (mounted) setState(() {});
  });

  Widget _count(String text, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Text(
        text,
        style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: context.fg),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    // juda baland rasm/video ekranni to'ldirib yubormasligi uchun 4:5 dan balandroq qilinmaydi
    final aspect = p.media.isEmpty ? 1.0 : p.media.first.aspect;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ---- obuna bo'lganlarimdan kimlar repost qilgan ----
          if (p.repostedBy.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
              child: RepostedBy(post: p, onMedia: false),
            ),
          // ---- sarlavha ----
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 0, 6),
            child: Row(
              children: [
                PostAuthorAvatars(post: p, size: 32),
                const SizedBox(width: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: () => openAuthors(context, p),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                postAuthors(context, p),
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: context.fg),
                              ),
                            ),
                            if (p.user.verified) const VerifiedBadge(),
                            if (p.pinned) ...[const SizedBox(width: 6), Icon(Icons.push_pin_rounded, size: 14, color: context.fgMuted)],
                          ],
                        ),
                        if (p.location.isNotEmpty)
                          Text(
                            p.location,
                            style: TextStyle(fontSize: 12, color: context.fgMuted),
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                  ),
                ),
                GlassIconButton(icon: Icons.more_vert_rounded, size: 22, onTap: _menu),
              ],
            ),
          ),
          // ---- media ----
          GestureDetector(
            // bir marta bosish — kattalashib ochiladi (video: reels kabi), ikki marta — yoqtirish
            onTap: _expand,
            onDoubleTap: () {
              setState(() => _burst++);
              _like(onlyLike: true);
            },
            child: AspectRatio(
              aspectRatio: aspect,
              child: KeepHero(
                tag: _tag,
                shuttle: (_) => ClipRect(child: _coverAt(_page)),
                child: ColoredBox(
                  color: context.isDark ? const Color(0xFF0E0E10) : const Color(0xFFF2F2F4),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PageView.builder(
                        controller: _pages,
                        itemCount: p.media.length,
                        onPageChanged: (i) => setState(() => _page = i),
                        itemBuilder: (_, i) {
                          final m = p.media[i];
                          return m.isVideo ? _FeedVideo(postId: p.id, url: m.url, thumb: m.thumb, play: widget.active && i == _page) : NetImage(m.url);
                        },
                      ),
                      HeartBurst(trigger: _burst),
                      if (p.media.length > 1)
                        Positioned(
                          top: 10,
                          right: 10,
                          child: MediaGlass(
                            radius: 14,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            child: Text('${_page + 1}/${p.media.length}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      if (p.tagged.isNotEmpty)
                        Positioned(
                          left: 10,
                          bottom: 10,
                          child: GestureDetector(
                            onTap: () => showGlassSheet(
                              context,
                              (ctx) => ListView(
                                shrinkWrap: true,
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                children: [for (final u in p.tagged) UserTile(user: u, showFollow: false)],
                              ),
                            ),
                            child: const MediaGlass(circle: true, child: Icon(Icons.person_rounded, size: 16)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          // ---- amallar (sonlari yonida) ----
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 0, 0),
            child: Row(
              children: [
                _LikeIcon(liked: p.liked, onTap: _like),
                if (p.likeCount != null && p.likeCount! > 0) _count(compactNum(p.likeCount!), () => push(context, LikesScreen(postId: p.id))),
                if (!p.commentsOff) ...[
                  GlassIconButton(icon: Icons.mode_comment_outlined, size: 24, onTap: _comments),
                  if (p.commentCount > 0) _count(compactNum(p.commentCount), _comments),
                ],
                if (p.user.followStatus != 'self') ...[
                  GlassIconButton(
                    icon: Icons.repeat_rounded,
                    size: 24,
                    color: p.reposted ? const Color(0xFF00B8FF) : null,
                    onTap: () => toggleRepost(context, p, onChanged: () => mounted ? setState(() {}) : null),
                  ),
                  if (p.repostCount > 0) _count(compactNum(p.repostCount), () => showReposters(context, p)),
                ],
                GlassIconButton(icon: Icons.near_me_outlined, size: 24, onTap: () => showShareSheet(context, p)),
                const Spacer(),
                if (p.media.length > 1)
                  Row(
                    children: [
                      for (var i = 0; i < p.media.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          width: i == _page ? 12 : 5,
                          height: 5,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: i == _page ? context.fg : context.fgMuted.withValues(alpha: 0.4),
                          ),
                        ),
                    ],
                  ),
                const Spacer(),
                GestureDetector(
                  onLongPress: _saveToCollection,
                  child: GlassIconButton(icon: p.saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded, size: 24, onTap: _save),
                ),
              ],
            ),
          ),
          // ---- like soni, izoh ----
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (p.likeCount != null && p.likeCount! > 1 && p.likedBy != null)
                  GestureDetector(
                    onTap: () => push(context, LikesScreen(postId: p.id)),
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 3),
                      child: Text.rich(
                        TextSpan(
                          style: TextStyle(color: context.fg, fontSize: 13.5),
                          children: [
                            TextSpan(
                              text: p.likedBy!.username,
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                            if (p.likedBy!.verified) verifiedSpan(size: 12),
                            TextSpan(text: ' ${context.t('and_others')} ${context.t('liked_by')}'),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (p.caption.isNotEmpty) RichCaption(text: p.caption, username: p.user.username, verified: p.user.verified, maxLines: 2),
                if (p.commentCount > 0 && !p.commentsOff)
                  GestureDetector(
                    onTap: _comments,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(context.t('view_all_comments', {'n': '${p.commentCount}'}), style: TextStyle(color: context.fgMuted, fontSize: 13.5)),
                    ),
                  ),
                const SizedBox(height: 3),
                Text(timeAgo(context, p.createdAt), style: TextStyle(fontSize: 11.5, color: context.fgMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LikeIcon extends StatefulWidget {
  const _LikeIcon({required this.liked, required this.onTap});
  final bool liked;
  final VoidCallback onTap;
  @override
  State<_LikeIcon> createState() => _LikeIconState();
}

class _LikeIconState extends State<_LikeIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 300), lowerBound: 0.0, upperBound: 1.0);
  @override
  void didUpdateWidget(_LikeIcon old) {
    super.didUpdateWidget(old);
    if (!old.liked && widget.liked) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) => Transform.scale(scale: 1 + 0.3 * (1 - (2 * _c.value - 1).abs()), child: child),
      child: GlassIconButton(
        icon: widget.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        color: widget.liked ? Brand.like : null,
        size: 25,
        onTap: widget.onTap,
      ),
    );
  }
}

class _FeedVideo extends StatelessWidget {
  const _FeedVideo({required this.postId, required this.url, required this.play, this.thumb = ''});
  final int postId;
  final String url;
  final String thumb;
  final bool play;

  /// lentada ijro etilgan video bir marta "ko'rildi" deb hisoblanadi (ilova ochiq turgan vaqt ichida)
  static final _counted = <int>{};
  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        AutoVideo(
          url: url,
          play: play,
          thumb: thumb,
          onReady: (_) {
            if (play && _counted.add(postId)) Api.instance.post('/posts/$postId/view', {'ms': 0}).ignore();
          },
        ),
        Positioned(
          right: 10,
          bottom: 10,
          child: ValueListenableBuilder<bool>(
            valueListenable: globalMuted,
            builder: (_, muted, _) => GestureDetector(
              onTap: () => globalMuted.value = !muted,
              child: MediaGlass(
                circle: true,
                padding: const EdgeInsets.all(7),
                child: Icon(muted ? Icons.volume_off_rounded : Icons.volume_up_rounded, size: 15),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
