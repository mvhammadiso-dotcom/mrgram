import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import '../core/realtime.dart';
import '../ui/common.dart';
import '../ui/glass.dart';
import '../ui/kalit.dart';
import 'post_screen.dart';

// Xodimlar (admin va @mrgram): tasdiqlash arizalari va shikoyatlar. Foydalanuvchi uchun: Support oynasi.

String _date(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
}

int _n(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

/// Segmentli tanlov (Kutilmoqda | Tasdiqlangan | Rad etilgan)
class _Segments extends StatelessWidget {
  const _Segments({required this.items, required this.selected, required this.onSelect});
  final List<(String, String)> items;
  final String selected;
  final ValueChanged<String> onSelect;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 46,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      children: [
        for (final (key, label) in items)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelect(key),
              child: SelectPill(
                selected: key == selected,
                radius: 18,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Text(
                  label,
                  style: TextStyle(fontWeight: FontWeight.w600, color: context.pillFg(key == selected)),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Sozlamalar tepasida xodim uchun: arizalar va shikoyatlar (kutayotganlar soni bilan)
class StaffTiles extends StatefulWidget {
  const StaffTiles({super.key});
  @override
  State<StaffTiles> createState() => _StaffTilesState();
}

class _StaffTilesState extends State<StaffTiles> {
  int _verify = 0, _reports = 0, _support = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/support/staff/summary');
      if (mounted) {
        setState(() {
          _verify = _n(r['verify']);
          _reports = _n(r['reports']);
          _support = _n(r['support']);
        });
      }
    } catch (_) {}
  }

  Widget _tile(IconData icon, String label, int count, Widget page) => ListTile(
    leading: Icon(icon, size: 23, color: context.fg),
    title: Text(
      label,
      style: TextStyle(color: context.fg, fontWeight: FontWeight.w500, fontSize: 15),
    ),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (count > 0) GlassChip('$count', dot: Brand.like),
        Icon(Icons.chevron_right_rounded, color: context.fgMuted),
      ],
    ),
    onTap: () => push(context, page).then((_) => _load()),
  );

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _tile(Icons.verified_outlined, context.t('staff_verify'), _verify, const StaffVerifyScreen()),
      _tile(Icons.flag_outlined, context.t('staff_reports'), _reports, const StaffReportsScreen()),
      _tile(Icons.support_agent_rounded, 'Support', _support, const StaffSupportScreen()),
    ],
  );
}

// ======================= tasdiqlash arizalari =======================

class StaffVerifyScreen extends StatefulWidget {
  const StaffVerifyScreen({super.key});
  @override
  State<StaffVerifyScreen> createState() => _StaffVerifyScreenState();
}

class _StaffVerifyScreenState extends State<StaffVerifyScreen> {
  String _status = 'pending';
  List<Json>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/verify/requests', {'status': _status});
      if (mounted) {
        setState(() {
          _items = (r['requests'] as List).cast<Json>();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _items ??= [];
          _error = context.err(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _items;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('staff_verify')),
      body: RefreshIndicator(
        edgeOffset: topInset(context),
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
          children: [
            _Segments(
              items: [('pending', context.t('st_pending')), ('approved', context.t('st_approved')), ('rejected', context.t('st_rejected'))],
              selected: _status,
              onSelect: (s) {
                setState(() {
                  _status = s;
                  _items = null;
                });
                _load();
              },
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error!, style: const TextStyle(color: Brand.like)),
              ),
            if (list == null)
              const Padding(padding: EdgeInsets.only(top: 60), child: Loader())
            else if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: EmptyState(icon: Icons.verified_outlined, title: context.t('staff_no_requests')),
              )
            else
              for (final x in list)
                _VerifyTile(
                  x: x,
                  onOpen: () => push<bool>(context, StaffVerifyDetail(request: x)).then((_) => _load()),
                ),
          ],
        ),
      ),
    );
  }
}

String _docName(BuildContext context, Object? t) => context.t('doc_${t ?? 'id_card'}');

class _VerifyTile extends StatelessWidget {
  const _VerifyTile({required this.x, required this.onOpen});
  final Json x;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) {
    final u = x['user'] == null ? null : User.fromJson(x['user'] as Json);
    final check = x['check'] as Json?;
    final allOk = check != null && check['name'] == true && check['surname'] == true && check['birthDate'] == true && check['face'] == true;
    return ListTile(
      onTap: onOpen,
      leading: Avatar(user: u, size: 44),
      title: Row(
        children: [
          Flexible(
            child: Text(
              u?.username ?? '—',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.fg, fontWeight: FontWeight.w700),
            ),
          ),
          if (allOk)
            const Padding(
              padding: EdgeInsets.only(left: 6),
              child: Icon(Icons.task_alt_rounded, size: 16, color: Brand.online),
            ),
        ],
      ),
      subtitle: Text(
        '${x['firstName']} ${x['lastName']} · ${_docName(context, x['docType'])}\n${_date(_n(x['createdAt']))}',
        style: TextStyle(color: context.fgMuted, fontSize: 12.5),
      ),
      isThreeLine: true,
      trailing: Icon(Icons.chevron_right_rounded, color: context.fgMuted),
    );
  }
}

/// Ariza: hujjat rasmlari, yuz videosi, ilovadagi tekshiruv natijasi; tasdiqlash yoki rad etish
class StaffVerifyDetail extends StatefulWidget {
  const StaffVerifyDetail({super.key, required this.request});
  final Json request;
  @override
  State<StaffVerifyDetail> createState() => _StaffVerifyDetailState();
}

class _StaffVerifyDetailState extends State<StaffVerifyDetail> {
  late Json _x = widget.request;
  bool _busy = false;

  Future<void> _decide(bool approve) async {
    String note = '';
    if (!approve) {
      final c = TextEditingController();
      final ok = await showGlassSheet<bool>(
        context,
        (ctx) => Padding(
          padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ctx.t('staff_reject_reason'),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ctx.fg),
              ),
              const SizedBox(height: 12),
              GlassField(controller: c, hint: ctx.t('staff_reject_hint'), maxLines: 3, maxLength: 300, autofocus: true),
              const SizedBox(height: 12),
              GlassButton(label: ctx.t('staff_reject'), danger: true, onTap: () => Navigator.pop(ctx, true)),
            ],
          ),
        ),
      );
      note = c.text.trim();
      c.dispose();
      if (ok != true) return;
    } else {
      if (!mounted) return;
      final ok = await confirmDialog(context, context.t('staff_approve_q'), context.t('staff_approve'), context.t('cancel'), danger: false);
      if (!ok) return;
    }
    setState(() => _busy = true);
    try {
      final r = await Api.instance.post('/verify/requests/${_x['id']}/${approve ? 'approve' : 'reject'}', {'note': note});
      if (!mounted) return;
      setState(() => _x = r['request'] as Json);
      toast(context, context.t(approve ? 'staff_approved_toast' : 'staff_rejected_toast'));
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(k, style: TextStyle(color: context.fgMuted, fontSize: 13.5)),
        ),
        Expanded(
          child: Text(
            v.isEmpty ? '—' : v,
            style: TextStyle(color: context.fg, fontWeight: FontWeight.w600, fontSize: 14),
          ),
        ),
      ],
    ),
  );

  Widget _check(String label, Object? ok) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      children: [
        Icon(ok == true ? Icons.check_circle_rounded : Icons.help_outline_rounded, size: 18, color: ok == true ? Brand.online : const Color(0xFFFFB020)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(label, style: TextStyle(color: context.fg, fontSize: 13.5)),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final x = _x;
    final u = x['user'] == null ? null : User.fromJson(x['user'] as Json);
    final check = x['check'] as Json?;
    final pending = x['status'] == 'pending';
    final files = [
      for (final k in ['front', 'back'])
        if ('${x[k] ?? ''}'.isNotEmpty) '${x[k]}',
    ];
    final video = '${x['video'] ?? ''}';
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: u?.username ?? context.t('staff_verify')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, topInset(context) + 6, 14, bottomInset(context) + 20),
        children: [
          if (u != null)
            Glass(
              radius: 18,
              padding: const EdgeInsets.all(10),
              child: UserTile(user: u, showFollow: false),
            ),
          const SizedBox(height: 10),
          Glass(
            radius: 18,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _row(context.t('doc_type'), _docName(context, x['docType'])),
                _row(context.t('doc_first_name_short'), '${x['firstName'] ?? ''}'),
                _row(context.t('doc_last_name_short'), '${x['lastName'] ?? ''}'),
                _row(context.t('doc_patronymic_short'), '${x['patronymic'] ?? ''}'),
                _row(context.t('doc_birth'), '${x['birthDate'] ?? ''}'),
                _row(context.t('staff_sent_at'), _date(_n(x['createdAt']))),
                if (!pending) _row(context.t('staff_status'), context.t('st_${x['status']}')),
                if ('${x['note'] ?? ''}'.isNotEmpty) _row(context.t('staff_note'), '${x['note']}'),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Glass(
            radius: 18,
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.t('staff_auto_check'),
                  style: TextStyle(fontWeight: FontWeight.w800, color: context.fg),
                ),
                const SizedBox(height: 6),
                if (check == null)
                  Text(context.t('staff_no_check'), style: TextStyle(color: context.fgMuted, fontSize: 13))
                else ...[
                  _check(context.t('staff_check_name'), check['name']),
                  _check(context.t('staff_check_surname'), check['surname']),
                  _check(context.t('staff_check_birth'), check['birthDate']),
                  _check(context.t('staff_check_face'), check['face']),
                ],
                const SizedBox(height: 4),
                Text(context.t('staff_check_hint'), style: TextStyle(color: context.fgMuted, fontSize: 12)),
              ],
            ),
          ),
          if (files.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final f in files)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: PrivateImage(name: f),
                ),
              ),
          ],
          if (video.isNotEmpty)
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: PrivateVideo(name: video),
            )
          else if (!pending)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                context.t('staff_files_deleted'),
                textAlign: TextAlign.center,
                style: TextStyle(color: context.fgMuted, fontSize: 12.5),
              ),
            ),
          if (pending) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: GlassButton(label: context.t('staff_reject'), danger: true, primary: false, onTap: _busy ? null : () => _decide(false)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: GlassButton(
                    label: context.t('staff_approve'),
                    icon: Icons.verified_rounded,
                    loading: _busy,
                    onTap: _busy ? null : () => _decide(true),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Hujjat rasmi: ommaga ochiq emas — token bilan yuklanadi, keshlanmaydi
class PrivateImage extends StatefulWidget {
  const PrivateImage({super.key, required this.name});
  final String name;
  @override
  State<PrivateImage> createState() => _PrivateImageState();
}

class _PrivateImageState extends State<PrivateImage> {
  late final Future<Uint8List> _f = Api.instance.getBytes('/verify/file/${widget.name}');
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _f,
    builder: (context, s) {
      if (s.hasError) {
        return Container(
          height: 160,
          color: context.isDark ? Colors.white10 : Colors.black12,
          child: Icon(Icons.broken_image_outlined, color: context.fgMuted),
        );
      }
      if (!s.hasData) return Container(height: 200, color: context.isDark ? Colors.white10 : Colors.black12, child: const Loader());
      return GestureDetector(
        onTap: () => Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute(
            builder: (_) => Scaffold(
              backgroundColor: Colors.black,
              appBar: const GlassTopBar(),
              body: InteractiveViewer(maxScale: 6, child: Center(child: Image.memory(s.data!))),
            ),
          ),
        ),
        child: Image.memory(s.data!, fit: BoxFit.contain),
      );
    },
  );
}

/// Yuz videosi (faqat xodim ko'radi)
class PrivateVideo extends StatefulWidget {
  const PrivateVideo({super.key, required this.name});
  final String name;
  @override
  State<PrivateVideo> createState() => _PrivateVideoState();
}

class _PrivateVideoState extends State<PrivateVideo> {
  VideoPlayerController? _c;
  String? _error;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    try {
      final VideoPlayerController c;
      if (kIsWeb) {
        // brauzerdagi pleyer sarlavha qo'sha olmaydi — video avval token bilan yuklab olinadi
        final bytes = await Api.instance.getBytes('/verify/file/${widget.name}');
        final mime = widget.name.endsWith('.webm') ? 'video/webm' : (widget.name.endsWith('.mov') ? 'video/quicktime' : 'video/mp4');
        c = VideoPlayerController.networkUrl(Uri.dataFromBytes(bytes, mimeType: mime));
      } else {
        c = VideoPlayerController.networkUrl(Uri.parse('${Api.instance.baseUrl}/api/verify/file/${widget.name}'), httpHeaders: Api.instance.authHeaders);
      }
      await c.initialize();
      await c.setLooping(true);
      if (!mounted) {
        c.dispose();
        return;
      }
      setState(() => _c = c);
      c.play();
    } catch (e) {
      if (mounted) setState(() => _error = context.err(e));
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) {
      return Container(
        height: 260,
        color: Colors.black,
        alignment: Alignment.center,
        child: _error != null ? Text(_error!, style: const TextStyle(color: Colors.white70)) : const Loader(),
      );
    }
    return GestureDetector(
      onTap: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
      child: AspectRatio(
        aspectRatio: c.value.aspectRatio,
        child: Stack(
          fit: StackFit.expand,
          children: [
            VideoPlayer(c),
            ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: c,
              builder: (_, v, _) => v.isPlaying ? const SizedBox.shrink() : const Center(child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 64)),
            ),
          ],
        ),
      ),
    );
  }
}

// ======================= shikoyatlar (xodim) =======================

/// Javob yozish oynasi. true — yuborildi
Future<bool> showSupportReply(BuildContext context, int reportId) async {
  final c = TextEditingController();
  var resolve = true;
  final ok = await showGlassSheet<bool>(
    context,
    (ctx) => StatefulBuilder(
      builder: (ctx, set) => Padding(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              ctx.t('staff_reply'),
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ctx.fg),
            ),
            const SizedBox(height: 12),
            GlassField(controller: c, hint: ctx.t('staff_reply_hint'), maxLines: 5, maxLength: 2000, autofocus: true),
            KalitTile(
              contentPadding: EdgeInsets.zero,
              value: resolve,
              onChanged: (v) => set(() => resolve = v),
              title: Text(ctx.t('staff_mark_resolved'), style: TextStyle(color: ctx.fg, fontSize: 14.5)),
            ),
            GlassButton(label: ctx.t('send'), icon: Icons.send_rounded, onTap: () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    ),
  );
  final text = c.text.trim();
  // oyna yopilish animatsiyasi tugagach
  Future.delayed(const Duration(seconds: 1), c.dispose);
  if (ok != true || text.isEmpty) return false;
  try {
    await Api.instance.post('/support/staff/$reportId/reply', {'text': text, 'resolve': resolve});
    return true;
  } catch (e) {
    if (context.mounted) toast(context, context.err(e));
    return false;
  }
}

class StaffReportsScreen extends StatefulWidget {
  const StaffReportsScreen({super.key});
  @override
  State<StaffReportsScreen> createState() => _StaffReportsScreenState();
}

class _StaffReportsScreenState extends State<StaffReportsScreen> {
  String _status = 'open';
  List<Json>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Api.instance.get('/support/staff', {'status': _status, 'kind': 'reports'});
      if (mounted) {
        setState(() {
          _items = (r['tickets'] as List).cast<Json>();
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _items ??= [];
          _error = context.err(e);
        });
      }
    }
  }

  Future<void> _resolve(Json t) async {
    try {
      await Api.instance.post('/support/staff/${t['id']}/resolve');
      _load();
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _items;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('staff_reports')),
      body: RefreshIndicator(
        edgeOffset: topInset(context),
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
          children: [
            _Segments(
              items: [('open', context.t('st_open')), ('resolved', context.t('resolved'))],
              selected: _status,
              onSelect: (s) {
                setState(() {
                  _status = s;
                  _items = null;
                });
                _load();
              },
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_error!, style: const TextStyle(color: Brand.like)),
              ),
            if (list == null)
              const Padding(padding: EdgeInsets.only(top: 60), child: Loader())
            else if (list.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: EmptyState(icon: Icons.flag_outlined, title: context.t('staff_no_reports')),
              )
            else
              for (final t in list)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: TicketCard(
                    ticket: t,
                    staff: true,
                    actions: Row(
                      children: [
                        Expanded(
                          child: GlassButton(
                            label: context.t('staff_reply'),
                            icon: Icons.reply_rounded,
                            height: 36,
                            onTap: () async {
                              if (await showSupportReply(context, _n(t['id']))) _load();
                            },
                          ),
                        ),
                        if (t['resolved'] != true) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: GlassButton(label: context.t('resolve'), primary: false, height: 36, onTap: () => _resolve(t)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

/// Shikoyat kartasi: kim, nima haqida, sabab va javoblar (xodim va foydalanuvchi uchun bir xil)
class TicketCard extends StatelessWidget {
  const TicketCard({super.key, required this.ticket, this.staff = false, this.actions});
  final Json ticket;
  final bool staff;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final t = ticket;
    final target = (t['target'] as Json?) ?? const {};
    final tu = target['user'] == null ? null : User.fromJson(target['user'] as Json);
    final reporter = t['reporter'] == null ? null : User.fromJson(t['reporter'] as Json);
    final replies = ((t['replies'] as List?) ?? const []).cast<Json>();
    final media = '${target['media'] ?? ''}';
    final text = '${target['text'] ?? ''}';
    final type = '${target['type'] ?? ''}';
    if (type == 'support') return _supportCard(context, t, reporter, replies);
    return Glass(
      radius: 20,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.flag_rounded, size: 18, color: t['resolved'] == true ? context.fgMuted : Brand.like),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.t('report_on_$type'),
                  style: TextStyle(fontWeight: FontWeight.w800, color: context.fg),
                ),
              ),
              if (t['resolved'] == true) GlassChip(context.t('resolved')),
              const SizedBox(width: 6),
              Text(_date(_n(t['createdAt'])), style: TextStyle(fontSize: 11.5, color: context.fgMuted)),
            ],
          ),
          if (staff && reporter != null) ...[
            const SizedBox(height: 6),
            GestureDetector(
              onTap: () => openProfile(context, reporter.username),
              child: Text('${context.t('reporter')}: @${reporter.username}', style: TextStyle(color: context.fgMuted, fontSize: 13)),
            ),
          ],
          const SizedBox(height: 8),
          // shikoyat qilingan narsa
          GestureDetector(
            onTap: () {
              if (type == 'post') {
                push(context, PostByIdScreen(id: _n(target['id'])));
              } else if (tu != null) {
                openProfile(context, tu.username);
              }
            },
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (tu != null) Avatar(user: tu, size: 34),
                if (tu != null) const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tu == null ? '—' : '@${tu.username}',
                        style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                      if (text.isNotEmpty)
                        Text(
                          text,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: context.fgMuted, fontSize: 13),
                        ),
                    ],
                  ),
                ),
                if (media.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(width: 46, height: 46, child: NetImage(media)),
                  ),
              ],
            ),
          ),
          if ('${t['reason'] ?? ''}'.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${context.t('report_reason')}: ${t['reason']}', style: TextStyle(color: context.fg, fontSize: 13.5)),
          ],
          for (final r in replies) _reply(context, r),
          if (actions != null) ...[const SizedBox(height: 10), actions!],
        ],
      ),
    );
  }

  /// Supportga yozilgan xabar: kim yozgani (xodimga), xabarning o'zi va javoblar
  Widget _supportCard(BuildContext context, Json t, User? reporter, List<Json> replies) {
    final resolved = t['resolved'] == true;
    return Glass(
      radius: 20,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (staff && reporter != null) ...[
                GestureDetector(
                  onTap: () => openProfile(context, reporter.username),
                  child: Avatar(user: reporter, size: 34),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: () => openProfile(context, reporter.username),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        NameBadge(
                          reporter.username,
                          verified: reporter.verified,
                          style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        if (reporter.name.isNotEmpty) Text(reporter.name, style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
                      ],
                    ),
                  ),
                ),
              ] else ...[
                const Icon(Icons.support_agent_rounded, size: 19, color: Brand.verified),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.t('support_your_msg'),
                    style: TextStyle(fontWeight: FontWeight.w800, color: context.fg),
                  ),
                ),
              ],
              if (resolved) GlassChip(context.t('resolved')),
              const SizedBox(width: 6),
              Text(_date(_n(t['createdAt'])), style: TextStyle(fontSize: 11.5, color: context.fgMuted)),
            ],
          ),
          const SizedBox(height: 8),
          Text('${t['reason'] ?? ''}', style: TextStyle(color: context.fg, fontSize: 14.5, height: 1.3)),
          for (final r in replies) _reply(context, r),
          if (actions != null) ...[const SizedBox(height: 10), actions!],
        ],
      ),
    );
  }

  Widget _reply(BuildContext context, Json r) => Container(
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(color: Brand.verified.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(14)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.support_agent_rounded, size: 16, color: Brand.verified),
            const SizedBox(width: 5),
            Text(
              'mrgram Support',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: context.fg),
            ),
            const Spacer(),
            Text(_date(_n(r['createdAt'])), style: TextStyle(fontSize: 11, color: context.fgMuted)),
          ],
        ),
        const SizedBox(height: 4),
        Text('${r['text']}', style: TextStyle(color: context.fg, fontSize: 14, height: 1.3)),
      ],
    ),
  );
}

// ======================= foydalanuvchi: Support =======================

/// Foydalanuvchining shikoyatlari va Support javoblari (Xabarlar tepasidan ochiladi)
class SupportScreen extends StatefulWidget {
  const SupportScreen({super.key, this.tickets});
  final List<Json>? tickets;
  @override
  State<SupportScreen> createState() => _SupportScreenState();
}

class _SupportScreenState extends State<SupportScreen> {
  late List<Json>? _items = widget.tickets;
  late final StreamSubscription<RtEvent> _sub = Realtime.instance.on('support').listen((_) => _load());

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
      final r = await Api.instance.get('/support');
      final list = (r['tickets'] as List).cast<Json>();
      if (!mounted) return;
      // ochiq turganda yo'qolib qolmasin: o'qilgandan keyin ham shu oynada ko'rinib turadi
      setState(() {
        final old = _items ?? const <Json>[];
        final ids = list.map((t) => t['id']).toSet();
        _items = [...list, ...old.where((t) => !ids.contains(t['id']))]..sort((a, b) => _n(b['id']).compareTo(_n(a['id'])));
      });
      if (list.any((t) => t['unread'] == true)) await Api.instance.post('/support/read');
    } catch (_) {
      if (mounted) setState(() => _items ??= []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _items;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(
        titleWidget: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.support_agent_rounded, color: Brand.verified, size: 22),
            const SizedBox(width: 8),
            Text(
              'Support',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: context.fg),
            ),
          ],
        ),
      ),
      body: list == null
          ? const Loader()
          : RefreshIndicator(
              edgeOffset: topInset(context),
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(12, topInset(context) + 6, 12, bottomInset(context) + 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                    child: Text(context.t('support_hint'), style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: GlassButton(
                      label: context.t('write_support'),
                      icon: Icons.edit_rounded,
                      onTap: () async {
                        if (await showSupportCompose(context)) _load();
                      },
                    ),
                  ),
                  if (list.isEmpty) EmptyState(icon: Icons.support_agent_rounded, title: context.t('support_empty')),
                  for (final t in list)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: TicketCard(ticket: t),
                    ),
                ],
              ),
            ),
    );
  }
}

// ======================= Supportga yozish =======================

/// Supportga xabar yozish oynasi (sozlamalar, telefonni silkitish, Support oynasi). true — yuborildi
Future<bool> showSupportCompose(BuildContext context) async {
  final c = TextEditingController();
  final ok = await showGlassSheet<bool>(
    context,
    (ctx) => Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.viewInsetsOf(ctx).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.support_agent_rounded, color: Brand.verified, size: 24),
              const SizedBox(width: 8),
              Text(
                ctx.t('write_support'),
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ctx.fg),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(ctx.t('write_support_hint'), style: TextStyle(color: ctx.fgMuted, fontSize: 13)),
          const SizedBox(height: 12),
          GlassField(controller: c, hint: ctx.t('write_support_field'), maxLines: 6, maxLength: 2000, autofocus: true),
          const SizedBox(height: 8),
          GlassButton(label: ctx.t('send'), icon: Icons.send_rounded, onTap: () => Navigator.pop(ctx, true)),
        ],
      ),
    ),
  );
  final text = c.text.trim();
  // oyna yopilish animatsiyasi tugagach
  Future.delayed(const Duration(seconds: 1), c.dispose);
  if (ok != true || text.isEmpty) return false;
  try {
    await Api.instance.post('/support', {'text': text});
    if (context.mounted) toast(context, context.t('support_sent'));
    return true;
  } catch (e) {
    if (context.mounted) toast(context, context.err(e));
    return false;
  }
}

// ======================= Support (xodim) =======================

/// Supportga yozganlar ro'yxati (ochiq | hal qilingan), javob va "hal qilindi" tugmalari bilan.
/// O'zi aylantirilmaydi — @mrgram'ning Xabarlar ro'yxati ichida ham, alohida oynada ham ishlatiladi.
class StaffSupportPanel extends StatefulWidget {
  const StaffSupportPanel({super.key, this.onCount});

  /// ochiq xabarlar soni o'zgarganda (Xabarlar'dagi "Support" tabi uchun)
  final ValueChanged<int>? onCount;
  @override
  State<StaffSupportPanel> createState() => _StaffSupportPanelState();
}

class _StaffSupportPanelState extends State<StaffSupportPanel> {
  String _status = 'open';
  List<Json>? _items;
  String? _error;
  late final StreamSubscription<RtEvent> _sub = Realtime.instance.on('support_staff').listen((_) => _load());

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
      final r = await Api.instance.get('/support/staff', {'status': _status, 'kind': 'support'});
      final list = (r['tickets'] as List).cast<Json>();
      if (!mounted) return;
      setState(() {
        _items = list;
        _error = null;
      });
      if (_status == 'open') widget.onCount?.call(list.length);
    } catch (e) {
      if (mounted) {
        setState(() {
          _items ??= [];
          _error = context.err(e);
        });
      }
    }
  }

  Future<void> _resolve(Json t) async {
    try {
      await Api.instance.post('/support/staff/${t['id']}/resolve');
      _load();
    } catch (e) {
      if (mounted) toast(context, context.err(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _items;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Segments(
          items: [('open', context.t('st_open')), ('resolved', context.t('resolved'))],
          selected: _status,
          onSelect: (s) {
            setState(() {
              _status = s;
              _items = null;
            });
            _load();
          },
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_error!, style: const TextStyle(color: Brand.like)),
          ),
        if (list == null)
          const Padding(padding: EdgeInsets.only(top: 60), child: Loader())
        else if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: EmptyState(icon: Icons.support_agent_rounded, title: context.t('staff_no_support')),
          )
        else
          for (final t in list)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: TicketCard(
                ticket: t,
                staff: true,
                actions: Row(
                  children: [
                    Expanded(
                      child: GlassButton(
                        label: context.t('staff_reply'),
                        icon: Icons.reply_rounded,
                        height: 36,
                        onTap: () async {
                          if (await showSupportReply(context, _n(t['id']))) _load();
                        },
                      ),
                    ),
                    if (t['resolved'] != true) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassButton(label: context.t('resolve'), primary: false, height: 36, onTap: () => _resolve(t)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

/// Alohida oyna: admin ("o") bo'limi va bildirishnomadan ochilganda
class StaffSupportScreen extends StatelessWidget {
  const StaffSupportScreen({super.key, this.appBar});
  final PreferredSizeWidget? appBar;
  @override
  Widget build(BuildContext context) => Scaffold(
    extendBodyBehindAppBar: true,
    appBar: appBar ?? GlassTopBar(title: 'Support'),
    body: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(top: topInset(context), bottom: bottomInset(context)),
      children: const [StaffSupportPanel()],
    ),
  );
}
