import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Qoralama yoki rejalashtirilgan post (server: /posts/drafts)
class Draft {
  Draft(this.j);
  final Json j;
  int get id => (j['id'] as num).toInt();
  String get type => '${j['type'] ?? 'post'}';
  String get caption => '${j['caption'] ?? ''}';
  List<MediaItem> get media => ((j['media'] as List?) ?? const []).cast<Json>().map(MediaItem.fromJson).toList();
  int? get publishAt => (j['publishAt'] as num?)?.toInt();
  bool get scheduled => publishAt != null;
}

/// "14-dek, 15:30" ko'rinishidagi sana
String scheduleText(BuildContext context, int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final months = context.t('months_short').split(',');
  final m = months.length == 12 ? months[d.month - 1] : '${d.month}';
  final hh = d.hour.toString().padLeft(2, '0'), mm = d.minute.toString().padLeft(2, '0');
  return '${d.day} $m, $hh:$mm';
}

/// Rejalashtirish vaqtini tanlash (kamida 2 daqiqa keyin, ko'pi bilan 90 kun)
Future<DateTime?> pickScheduleTime(BuildContext context, {int? initialMs}) async {
  final now = DateTime.now();
  final init = initialMs != null ? DateTime.fromMillisecondsSinceEpoch(initialMs) : now.add(const Duration(hours: 1));
  final day = await showDatePicker(
    context: context,
    initialDate: init.isBefore(now) ? now : init,
    firstDate: DateTime(now.year, now.month, now.day),
    lastDate: now.add(const Duration(days: 89)),
    helpText: context.t('schedule_post'),
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(init),
    helpText: context.t('schedule_post'),
    builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
  );
  if (time == null || !context.mounted) return null;
  final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
  if (at.isBefore(DateTime.now().add(const Duration(minutes: 2)))) {
    toast(context, context.t('schedule_too_soon'));
    return null;
  }
  return at;
}

class DraftsScreen extends StatefulWidget {
  const DraftsScreen({super.key});
  @override
  State<DraftsScreen> createState() => _DraftsScreenState();
}

class _DraftsScreenState extends State<DraftsScreen> {
  List<Draft>? _drafts;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/posts/drafts');
      if (!mounted) return;
      setState(() {
        _drafts = (r['drafts'] as List).cast<Json>().map(Draft.new).toList();
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
    _load();
  }

  void _menu(Draft d) {
    showActions(context, [
      SheetAction(
        context.t('publish_now'),
        Icons.send_rounded,
        () => _run(() async {
          await Api.instance.post('/posts/drafts/${d.id}/publish');
          if (!mounted) return;
          AppScope.read(context).bumpFeed();
          toast(context, context.t('published'));
        }),
      ),
      SheetAction(context.t(d.scheduled ? 'change_time' : 'schedule_post'), Icons.schedule_rounded, () async {
        final at = await pickScheduleTime(context, initialMs: d.publishAt);
        if (at != null) _run(() => Api.instance.patch('/posts/drafts/${d.id}', {'publishAt': at.millisecondsSinceEpoch}));
      }),
      if (d.scheduled)
        SheetAction(context.t('unschedule'), Icons.edit_calendar_outlined, () => _run(() => Api.instance.patch('/posts/drafts/${d.id}', {'publishAt': null}))),
      SheetAction(context.t('edit_caption'), Icons.edit_outlined, () => _editCaption(d)),
      SheetAction(context.t('delete'), Icons.delete_outline_rounded, () async {
        final ok = await confirmDialog(context, context.t('delete_draft_q'), context.t('delete'), context.t('cancel'));
        if (ok) _run(() => Api.instance.delete('/posts/drafts/${d.id}'));
      }, danger: true),
    ]);
  }

  Future<void> _editCaption(Draft d) async {
    final c = TextEditingController(text: d.caption);
    final ok = await showGlassSheet<bool>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                ctx.t('edit_caption'),
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: ctx.fg),
              ),
              const SizedBox(height: 12),
              GlassField(controller: c, hint: ctx.t('caption_hint'), maxLines: 6, maxLength: 2200),
              const SizedBox(height: 12),
              GlassButton(label: ctx.t('save'), onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        ),
      ),
    );
    if (ok == true) _run(() => Api.instance.patch('/posts/drafts/${d.id}', {'caption': c.text.trim()}));
  }

  @override
  Widget build(BuildContext context) {
    final list = _drafts;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('drafts')),
      body: _error != null && list == null
          ? EmptyState(
              icon: Icons.wifi_off_rounded,
              title: context.err(_error!),
              action: GlassButton(label: context.t('retry'), expand: false, onTap: _load),
            )
          : list == null
          ? const Loader()
          : list.isEmpty
          ? EmptyState(icon: Icons.edit_note_rounded, title: context.t('no_drafts'), subtitle: context.t('no_drafts_hint'))
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: GridView.builder(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                padding: EdgeInsets.fromLTRB(2, topInset(context) + 4, 2, bottomInset(context)),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 2,
                  crossAxisSpacing: 2,
                  childAspectRatio: 3 / 4,
                ),
                itemCount: list.length,
                itemBuilder: (_, i) => _DraftTile(draft: list[i], onTap: () => _menu(list[i])),
              ),
            ),
    );
  }
}

class _DraftTile extends StatelessWidget {
  const _DraftTile({required this.draft, required this.onTap});
  final Draft draft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final media = draft.media;
    final m = media.isNotEmpty ? media.first : null;
    final at = draft.publishAt;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (m == null) const ColoredBox(color: Colors.black) else if (m.isVideo) VideoThumb(url: m.url, thumb: m.thumb) else NetImage(m.url),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(begin: Alignment.center, end: Alignment.bottomCenter, colors: [Colors.transparent, Color(0x99000000)]),
            ),
          ),
          Positioned(
            top: 6,
            right: 6,
            child: Icon(
              draft.type == 'reel' ? Icons.movie_rounded : (media.length > 1 ? Icons.collections_rounded : Icons.image_outlined),
              color: Colors.white,
              size: 17,
              shadows: const [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
            ),
          ),
          Positioned(
            left: 6,
            right: 6,
            bottom: 6,
            child: Row(
              children: [
                Icon(at != null ? Icons.schedule_rounded : Icons.edit_note_rounded, color: Colors.white, size: 15),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    at != null ? scheduleText(context, at) : context.t('draft'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700),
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
