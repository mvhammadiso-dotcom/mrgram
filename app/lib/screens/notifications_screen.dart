import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/realtime.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import 'post_screen.dart';
import 'settings_screen.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});
  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  List<AppNotification>? _items;
  int _requests = 0;
  late final _sub = Realtime.instance.on('notification').listen((_) => _load());

  @override
  void initState() {
    super.initState();
    _sub;
    _load();
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/notifications');
      if (!mounted) return;
      setState(() {
        _items = (r['notifications'] as List).cast<Json>().map(AppNotification.fromJson).toList();
        _requests = (r['requestCount'] as num).toInt();
      });
      await Api.instance.post('/notifications/read');
      if (mounted) AppScope.read(context).refreshCounters();
    } catch (_) {
      if (mounted) setState(() => _items ??= []);
    }
  }

  String _text(AppNotification n) {
    final base = context.t('n_${n.type}');
    return n.text.isNotEmpty && ['comment', 'reply', 'mention', 'comment_like', 'story_answer'].contains(n.type) ? '$base ${n.text}' : base;
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final now = DateTime.now();
    final groups = <String, List<AppNotification>>{'today': [], 'this_week': [], 'earlier': []};
    for (final n in items ?? const <AppNotification>[]) {
      final d = now.difference(DateTime.fromMillisecondsSinceEpoch(n.createdAt));
      groups[d.inHours < 24 ? 'today' : (d.inDays < 7 ? 'this_week' : 'earlier')]!.add(n);
    }
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('notifications')),
      body: items == null
          ? const Loader()
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
                children: [
                  if (_requests > 0)
                    Glass(
                      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      radius: 22,
                      child: ListTile(
                        leading: GlassPill(
                          circle: true,
                          width: 44,
                          height: 44,
                          shadow: false,
                          child: Icon(Icons.person_add_alt_1_rounded, color: context.onPill),
                        ),
                        title: Text(context.t('follow_requests'), style: TextStyle(fontWeight: FontWeight.w700, color: context.fg)),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: Brand.like, borderRadius: BorderRadius.circular(10)),
                            child: Text('$_requests', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                          ),
                          Icon(Icons.chevron_right_rounded, color: context.fgMuted),
                        ]),
                        onTap: () => push(context, const RequestsScreen()).then((_) => _load()),
                      ),
                    ),
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 60),
                      child: EmptyState(icon: Icons.favorite_border_rounded, title: context.t('no_notifications')),
                    ),
                  for (final g in groups.entries)
                    if (g.value.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
                        child: Text(context.t(g.key), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: context.fg)),
                      ),
                      Glass(
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        radius: 24,
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(children: [for (final n in g.value) _tile(n)]),
                      ),
                    ],
                ],
              ),
            ),
    );
  }

  Widget _tile(AppNotification n) {
    final isFollow = n.type == 'follow' || n.type == 'follow_accepted';
    return InkWell(
      onTap: () => n.postId != null ? push(context, PostByIdScreen(id: n.postId!)) : openProfile(context, n.actor.username),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          Avatar(user: n.actor, size: 44, onTap: () => openProfile(context, n.actor.username)),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(style: TextStyle(color: context.fg, height: 1.3), children: [
                TextSpan(text: n.actor.username, style: const TextStyle(fontWeight: FontWeight.w700)),
                TextSpan(text: ' ${_text(n)} '),
                TextSpan(text: timeAgo(context, n.createdAt), style: TextStyle(color: context.fgMuted)),
              ]),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          if (isFollow)
            SizedBox(width: 118, child: FollowButton(user: n.actor, compact: true))
          else if (n.thumb != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 46,
                height: 46,
                child: n.thumb!.endsWith('.mp4') || n.thumb!.endsWith('.mov') || n.thumb!.endsWith('.webm')
                    ? VideoThumb(url: n.thumb!)
                    : NetImage(n.thumb),
              ),
            ),
        ]),
      ),
    );
  }
}
