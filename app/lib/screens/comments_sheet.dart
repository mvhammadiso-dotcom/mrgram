import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/chat_media.dart' show openChatMedia;
import '../ui/common.dart';
import '../ui/gif_picker.dart';
import '../ui/glass.dart';

Future<void> showComments(BuildContext context, Post post) {
  return showGlassSheet(context, (_) => CommentsView(post: post), full: true);
}

class CommentsView extends StatefulWidget {
  const CommentsView({super.key, required this.post});
  final Post post;
  @override
  State<CommentsView> createState() => _CommentsViewState();
}

class _CommentsViewState extends State<CommentsView> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  List<Comment> _comments = [];
  final Map<int, List<Comment>> _replies = {};
  bool _loading = true;
  bool _sending = false;
  Comment? _replyTo;

  /// izohga qo'shilgan rasm yoki GIF: {url, kind: 'image'|'gif', w, h}
  Json? _media;
  bool _uploading = false;

  /// post egasi uchun: yashirin so'zlarga mos kelgan izohlar soni va ro'yxati
  int _hiddenCount = 0;
  List<Comment>? _hidden;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/posts/${widget.post.id}/comments');
      if (!mounted) return;
      setState(() {
        _comments = (r['comments'] as List).cast<Json>().map(Comment.fromJson).toList();
        _hiddenCount = (r['hiddenCount'] as num?)?.toInt() ?? 0;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleHidden() async {
    if (_hidden != null) return setState(() => _hidden = null);
    final r = await Api.instance.get('/posts/${widget.post.id}/comments', {'hidden': '1'});
    if (!mounted) return;
    setState(() => _hidden = (r['comments'] as List).cast<Json>().map(Comment.fromJson).toList());
  }

  Future<void> _loadReplies(Comment c) async {
    final r = await Api.instance.get('/posts/${widget.post.id}/comments', {'parent': c.id});
    if (!mounted) return;
    setState(() => _replies[c.id] = (r['comments'] as List).cast<Json>().map(Comment.fromJson).toList());
  }

  /// Galereyadan rasm: yuklanadi, izoh yuborilganda unga biriktiriladi
  Future<void> _pickPhoto() async {
    if (_uploading) return;
    final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 86);
    if (x == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      final bytes = await x.readAsBytes();
      var w = 0, h = 0;
      try {
        final img = await decodeImageFromList(bytes);
        w = img.width;
        h = img.height;
        img.dispose();
      } catch (_) {}
      final mime = x.mimeType ?? (x.name.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
      final r = await Api.instance.upload(bytes, mime);
      if (mounted) setState(() => _media = {'url': r['url'], 'kind': 'image', 'w': w, 'h': h});
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _pickGif() async {
    final g = await pickGif(context);
    if (g == null || !mounted) return;
    setState(() => _media = {'url': g['url'], 'kind': 'gif', 'w': g['w'] ?? 0, 'h': g['h'] ?? 0});
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if ((text.isEmpty && _media == null) || _sending || _uploading) return;
    setState(() => _sending = true);
    try {
      final r = await Api.instance.post('/posts/${widget.post.id}/comments', {
        'text': text,
        'media': ?_media,
        if (_replyTo != null) 'parentId': _replyTo!.parentId ?? _replyTo!.id,
      });
      final c = Comment.fromJson(r['comment'] as Json);
      if (!c.hidden) widget.post.commentCount++;
      _input.clear();
      setState(() {
        _media = null;
        if (c.parentId != null) {
          final parent = _comments.firstWhere((x) => x.id == c.parentId, orElse: () => c);
          parent.replyCount++;
          (_replies[c.parentId!] ??= []).add(c);
        } else {
          _comments.insert(0, c);
        }
        _replyTo = null;
      });
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _toggleLike(Comment c) async {
    final was = c.liked;
    setState(() {
      c.liked = !was;
      c.likeCount += was ? -1 : 1;
    });
    try {
      final path = '/posts/${widget.post.id}/comments/${c.id}/like';
      was ? await Api.instance.delete(path) : await Api.instance.post(path);
    } catch (_) {
      if (mounted) {
        setState(() {
          c.liked = was;
          c.likeCount += was ? 1 : -1;
        });
      }
    }
  }

  void _menu(Comment c) {
    final me = AppScope.read(context).me!;
    final canDelete = c.user.id == me.id || widget.post.user.id == me.id;
    showActions(context, [
      SheetAction(context.t('reply'), Icons.reply_rounded, () => _startReply(c)),
      if (canDelete)
        SheetAction(context.t('delete'), Icons.delete_outline_rounded, () async {
          await Api.instance.delete('/posts/${widget.post.id}/comments/${c.id}');
          if (!c.hidden) widget.post.commentCount--;
          setState(() {
            _comments.removeWhere((x) => x.id == c.id);
            if (_hidden?.any((x) => x.id == c.id) ?? false) {
              _hidden!.removeWhere((x) => x.id == c.id);
              _hiddenCount--;
            }
            for (final l in _replies.values) {
              l.removeWhere((x) => x.id == c.id);
            }
          });
        }, danger: true),
      if (c.user.id != me.id)
        SheetAction(context.t('report'), Icons.flag_outlined, () async {
          await Api.instance.post('/report', {'type': 'comment', 'id': c.id});
          if (mounted) toast(context, context.t('reported'));
        }, danger: true),
    ]);
  }

  void _startReply(Comment c) {
    setState(() => _replyTo = c);
    _input.text = '@${c.user.username} ';
    _input.selection = TextSelection.collapsed(offset: _input.text.length);
    _focus.requestFocus();
  }

  /// Izohdagi rasm/GIF: asl nisbatda, eni ko'pi bilan 200
  Widget _commentMedia(String url, String kind, int w, int h, {double maxW = 200}) {
    final aspect = (w > 0 && h > 0 ? w / h : 1.0).clamp(0.5, 2.0);
    final width = aspect >= 1 ? maxW : maxW * aspect;
    return GestureDetector(
      onTap: kind == 'gif' ? null : () => openChatMedia(context, url: url, video: false, canSave: false),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: width,
          height: width / aspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (kind == 'gif') GifView(url: url) else NetImage(url, fit: BoxFit.cover),
              if (kind == 'gif') const Positioned(left: 6, bottom: 6, child: GifBadge()),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(Comment c, {bool reply = false}) {
    return GestureDetector(
      onLongPress: () => _menu(c),
      onDoubleTap: () => _toggleLike(c),
      child: Padding(
        padding: EdgeInsets.fromLTRB(reply ? 60 : 16, 8, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Avatar(user: c.user, size: reply ? 28 : 36, onTap: () => openProfile(context, c.user.username)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        c.user.username,
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: context.fg),
                      ),
                      if (c.user.verified) const VerifiedBadge(size: 12),
                      const SizedBox(width: 6),
                      Text(timeAgo(context, c.createdAt), style: TextStyle(fontSize: 12, color: context.fgMuted)),
                    ],
                  ),
                  const SizedBox(height: 2),
                  if (c.text.isNotEmpty) RichCaption(text: c.text),
                  if (c.mediaUrl.isNotEmpty) ...[const SizedBox(height: 6), _commentMedia(c.mediaUrl, c.mediaKind, c.mediaW, c.mediaH)],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => _startReply(c),
                        child: Text(
                          context.t('reply'),
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.fgMuted),
                        ),
                      ),
                      if (c.likeCount > 0) ...[
                        const SizedBox(width: 14),
                        Text('${c.likeCount} ${context.t('likes')}', style: TextStyle(fontSize: 12, color: context.fgMuted)),
                      ],
                    ],
                  ),
                  if (!reply && c.replyCount > 0)
                    GestureDetector(
                      onTap: () => _replies.containsKey(c.id) ? setState(() => _replies.remove(c.id)) : _loadReplies(c),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          children: [
                            Container(width: 24, height: 1, color: context.fgMuted),
                            const SizedBox(width: 8),
                            Text(
                              _replies.containsKey(c.id) ? context.t('hide_replies') : context.t('view_replies', {'n': '${c.replyCount}'}),
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.fgMuted),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(c.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 16, color: c.liked ? Brand.like : context.fgMuted),
              onPressed: () => _toggleLike(c),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me!;
    final items = <Widget>[];
    for (final c in _comments) {
      items.add(_tile(c));
      for (final r in _replies[c.id] ?? const <Comment>[]) {
        items.add(_tile(r, reply: true));
      }
    }
    final p = widget.post;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              context.t('comments'),
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: context.fg),
            ),
          ),
          Divider(height: 1, color: Theme.of(context).dividerColor),
          Expanded(
            child: _loading
                ? const Loader()
                : ListView(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    children: [
                      if (p.caption.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Avatar(user: p.user, size: 36),
                              const SizedBox(width: 10),
                              Expanded(
                                child: RichCaption(text: p.caption, username: p.user.username, verified: p.user.verified),
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 1, color: Theme.of(context).dividerColor),
                      ],
                      if (items.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 40),
                          child: Column(
                            children: [
                              Text(
                                context.t('no_comments'),
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: context.fg),
                              ),
                              const SizedBox(height: 4),
                              Text(context.t('start_conversation'), style: TextStyle(color: context.fgMuted)),
                            ],
                          ),
                        ),
                      ...items,
                      if (_hiddenCount > 0) ...[
                        GestureDetector(
                          onTap: _toggleHidden,
                          behavior: HitTestBehavior.opaque,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                            child: Row(
                              children: [
                                Icon(Icons.visibility_off_outlined, size: 18, color: context.fgMuted),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    context.t(_hidden == null ? 'view_hidden_comments' : 'hide_hidden_comments', {'n': '$_hiddenCount'}),
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.fgMuted),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        for (final c in _hidden ?? const <Comment>[]) Opacity(opacity: 0.6, child: _tile(c)),
                      ],
                    ],
                  ),
          ),
          if (p.commentsOff && p.user.id != me.id)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.t('comments_off'), style: TextStyle(color: context.fgMuted)),
            )
          else
            SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // tez emoji tugmalari
                  SizedBox(
                    height: 40,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      children: [
                        for (final e in ['❤️', '🙌', '🔥', '👏', '😢', '😍', '😮', '😂'])
                          GestureDetector(
                            onTap: () {
                              _input.text += e;
                              _input.selection = TextSelection.collapsed(offset: _input.text.length);
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(e, style: const TextStyle(fontSize: 24)),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_replyTo != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(context.t('replying_to', {'u': _replyTo!.user.username}), style: TextStyle(color: context.fgMuted, fontSize: 12)),
                          ),
                          GestureDetector(
                            onTap: () => setState(() {
                              _replyTo = null;
                              _input.clear();
                            }),
                            child: Icon(Icons.close_rounded, size: 16, color: context.fgMuted),
                          ),
                        ],
                      ),
                    ),
                  if (_media != null || _uploading)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(56, 6, 16, 0),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: _uploading
                            ? const SizedBox(width: 60, height: 60, child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
                            : Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  _commentMedia(
                                    '${_media!['url']}',
                                    '${_media!['kind']}',
                                    (_media!['w'] as num?)?.toInt() ?? 0,
                                    (_media!['h'] as num?)?.toInt() ?? 0,
                                    maxW: 90,
                                  ),
                                  Positioned(
                                    right: -8,
                                    top: -8,
                                    child: GestureDetector(
                                      onTap: () => setState(() => _media = null),
                                      child: Container(
                                        padding: const EdgeInsets.all(3),
                                        decoration: BoxDecoration(color: context.fg, shape: BoxShape.circle),
                                        child: Icon(Icons.close_rounded, size: 14, color: context.bg),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
                    child: Row(
                      children: [
                        Avatar(user: me, size: 36, ring: 'none'),
                        const SizedBox(width: 8),
                        Expanded(
                          child: GlassField(
                            controller: _input,
                            focusNode: _focus,
                            hint: context.t('add_comment'),
                            maxLines: 4,
                            radius: 22,
                            onSubmitted: (_) => _send(),
                            onChanged: (_) => setState(() {}),
                            suffix: _input.text.trim().isEmpty && _media == null && !_sending
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: context.t('comment_photo'),
                                        icon: Icon(Icons.photo_outlined, color: context.fg),
                                        onPressed: _pickPhoto,
                                      ),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        tooltip: 'GIF',
                                        icon: Icon(Icons.gif_box_outlined, color: context.fg),
                                        onPressed: _pickGif,
                                      ),
                                    ],
                                  )
                                : _sending
                                ? const Padding(
                                    padding: EdgeInsets.all(8),
                                    child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                                  )
                                : IconButton(
                                    icon: GlassPill(
                                      circle: true,
                                      width: 34,
                                      height: 34,
                                      shadow: false,
                                      child: Icon(Icons.arrow_upward_rounded, size: 20, color: context.onPill),
                                    ),
                                    onPressed: _send,
                                  ),
                          ),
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
  }
}
