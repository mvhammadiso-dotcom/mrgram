import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/glass.dart';

/// Postni DM orqali do'stlarga yuborish
Future<void> showShareSheet(BuildContext context, Post post) {
  return showGlassSheet(context, (_) => _ShareView(post: post));
}

class _ShareView extends StatefulWidget {
  const _ShareView({required this.post});
  final Post post;
  @override
  State<_ShareView> createState() => _ShareViewState();
}

class _ShareViewState extends State<_ShareView> {
  final _q = TextEditingController();
  final _note = TextEditingController();
  List<User> _people = [];
  final Map<int, Conversation> _convByUser = {};
  final Set<int> _selected = {};
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    try {
      final r = await Api.instance.get('/dm');
      final convs = (r['conversations'] as List).cast<Json>().map(Conversation.fromJson).toList();
      final people = <User>[];
      for (final c in convs) {
        if (!c.isGroup && c.members.length == 1) {
          people.add(c.members.first);
          _convByUser[c.members.first.id] = c;
        }
      }
      if (people.length < 12) {
        final me = await Api.instance.get('/auth/me');
        final f = await Api.instance.get('/users/${(me['user'] as Json)['username']}/following');
        for (final u in (f['users'] as List).cast<Json>().map(User.fromJson)) {
          if (!people.any((p) => p.id == u.id)) people.add(u);
        }
      }
      if (mounted) setState(() => _people = people);
    } catch (_) {}
  }

  Future<void> _search(String q) async {
    if (q.trim().isEmpty) return _loadRecent();
    final r = await Api.instance.get('/search', {'q': '@${q.trim()}'});
    if (mounted) {
      setState(() => _people = (r['users'] as List).cast<Json>().map(User.fromJson).where((u) => u.followStatus != 'self').toList());
    }
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      for (final uid in _selected) {
        final c = _convByUser[uid] ?? Conversation.fromJson((await Api.instance.post('/dm/direct/$uid'))['conversation'] as Json);
        await Api.instance.post('/dm/${c.id}/messages', {'kind': 'post', 'postId': widget.post.id});
        widget.post.shareCount++;
        if (_note.text.trim().isNotEmpty) {
          await Api.instance.post('/dm/${c.id}/messages', {'text': _note.text.trim()});
        }
      }
      if (mounted) {
        Navigator.pop(context);
        toast(context, context.t('sent'));
      }
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String get _link => '${Api.instance.baseUrl}/p/${widget.post.id}';

  Future<void> _toStory() async {
    final m = widget.post.media.first;
    try {
      // post bilan bog'lanadi: story ko'rganlar "To'liq reelni ko'rish" orqali o'sha reelga o'ta oladi
      await Api.instance.post('/stories', {'postId': widget.post.id, 'url': m.url, 'kind': m.kind, if (m.thumb.isNotEmpty) 'thumb': m.thumb});
      widget.post.shareCount++;
      if (!mounted) return;
      AppScope.read(context).bumpFeed();
      Navigator.pop(context);
      toast(context, context.t('added_to_story'));
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  Future<void> _download() async {
    final m = widget.post.media.first;
    Navigator.pop(context);
    final messenger = ScaffoldMessenger.of(context);
    final ctx = context;
    try {
      final perm = await PhotoManager.requestPermissionExtend();
      if (!perm.hasAccess) throw Exception();
      final r = await http.get(Uri.parse(Api.instance.media(m.url)));
      final name = 'mrgram_${widget.post.id}.${m.isVideo ? 'mp4' : 'jpg'}';
      await PhotoManager.editor.saveImage(r.bodyBytes, filename: name);
      if (ctx.mounted) toast(ctx, ctx.t('saved_to_gallery'));
    } catch (_) {
      messenger.hideCurrentSnackBar();
      if (ctx.mounted) toast(ctx, ctx.t('error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.62,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: GlassField(
              controller: _q,
              hint: context.t('search'),
              prefix: Icon(Icons.search_rounded, size: 20, color: context.fgMuted),
              onChanged: _search,
            ),
          ),
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 3, childAspectRatio: 1.08, mainAxisSpacing: 2),
              itemCount: _people.length,
              itemBuilder: (_, i) {
                final u = _people[i];
                final sel = _selected.contains(u.id);
                return GestureDetector(
                  onTap: () => setState(() => sel ? _selected.remove(u.id) : _selected.add(u.id)),
                  child: Column(
                    children: [
                      Stack(
                        children: [
                          Avatar(user: u, size: 62, ring: 'none'),
                          if (sel)
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: GlassPill(
                                circle: true,
                                shadow: false,
                                padding: const EdgeInsets.all(3),
                                child: Icon(Icons.check_rounded, size: 16, color: context.onPill),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      NameBadge(
                        u.displayName,
                        verified: u.verified,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        badgeSize: 12,
                        style: TextStyle(fontSize: 12, color: context.fg),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: _selected.isEmpty
                  ? SizedBox(
                      height: 84,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _QuickAction(icon: Icons.add_circle_outline_rounded, label: context.t('add_to_story'), onTap: _toStory),
                          _QuickAction(
                            icon: Icons.link_rounded,
                            label: context.t('copy_link'),
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: _link));
                              Navigator.pop(context);
                              toast(context, context.t('link_copied'));
                            },
                          ),
                          _QuickAction(
                            icon: Icons.ios_share_rounded,
                            label: context.t('share'),
                            onTap: () {
                              SharePlus.instance.share(ShareParams(text: _link, subject: 'mrgram'));
                            },
                          ),
                          if (!kIsWeb && widget.post.media.isNotEmpty && !widget.post.media.first.isVideo)
                            _QuickAction(icon: Icons.download_rounded, label: context.t('download'), onTap: _download),
                        ],
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        GlassField(controller: _note, hint: context.t('type_message')),
                        const SizedBox(height: 10),
                        GlassButton(label: context.t('send'), loading: _sending, onTap: _send),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  const _QuickAction({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: SizedBox(
      width: 76,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Glass(
            radius: 26,
            strength: 1.4,
            shadow: false,
            child: SizedBox(width: 52, height: 52, child: Icon(icon, size: 24, color: context.fg)),
          ),
          const SizedBox(height: 5),
          Text(
            label,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, color: context.fg),
          ),
        ],
      ),
    ),
  );
}
