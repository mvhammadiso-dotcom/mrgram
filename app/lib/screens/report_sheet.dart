import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/i18n.dart';
import '../core/updater.dart';
import '../ui/glass.dart';

/// Kamchiliklar shu repoga Issue bo'lib tushadi, .github/workflows/kamchilik.yml ularni xatolar.txt ga yozadi.
const _repo = 'mvhammadiso-dotcom/mrgram';
const _seenKey = 'seen_version';
const _draftKey = 'report_draft';

/// Telefon Android 17 ga o'tganda ham oyna bir marta chiqadi
String get _now => kAppVersion + (androidSdk >= 37 ? '+17' : '');

/// Yangi o'rnatilgan ilovada (hali kirilmagan) "yangilandi" oynasi chiqmasligi uchun joriy versiya belgilab qo'yiladi
Future<void> markFreshInstall() async {
  final p = await SharedPreferences.getInstance();
  if (p.getString(_seenKey) == null && p.getString('token') == null) await p.setString(_seenKey, _now);
}

/// Yangilangandan keyin birinchi kirishda bir marta: "Android 17 uchun yangilanish"
Future<void> maybeShowUpdated(BuildContext context) async {
  if (!Updater.supported || kAppVersion.isEmpty) return;
  final p = await SharedPreferences.getInstance();
  if (p.getString(_seenKey) == _now) return;
  await p.setString(_seenKey, _now);
  if (!context.mounted) return;
  final report = await showGlassSheet<bool>(
    context,
    (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Icon(Icons.system_update_rounded, size: 40, color: Brand.verified),
          const SizedBox(height: 10),
          Text(ctx.t('a17_title'), textAlign: TextAlign.center, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: ctx.fg)),
          const SizedBox(height: 4),
          Text('mrgram $appVersionLabel', textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: ctx.fg)),
          const SizedBox(height: 10),
          Text(ctx.t('a17_body'), textAlign: TextAlign.center, style: TextStyle(fontSize: 14, color: ctx.fgMuted)),
          const SizedBox(height: 16),
          GlassButton(label: ctx.t('a17_ok'), onTap: () => Navigator.pop(ctx, false)),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.t('report_problem'), style: TextStyle(color: ctx.fgMuted)),
          ),
        ],
      ),
    ),
  );
  if (report == true && context.mounted) await showReportSheet(context);
}

/// "Kamchilik yozish" oynasi
Future<void> showReportSheet(BuildContext context) async {
  final p = await SharedPreferences.getInstance();
  if (!context.mounted) return;
  await showGlassSheet<void>(context, (ctx) => _ReportSheet(p));
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet(this.prefs);
  final SharedPreferences prefs;
  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  late final _text = TextEditingController(text: widget.prefs.getString(_draftKey) ?? '');
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final s = _text.text.trim();
    if (s.length < 5) {
      setState(() => _error = context.t('report_empty'));
      return;
    }
    final line = s.replaceAll(RegExp(r'\s+'), ' ');
    final os = kIsWeb ? 'web' : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    final uri = Uri.https('github.com', '/$_repo/issues/new', {
      'title': '[Kamchilik] ${line.length > 60 ? '${line.characters.take(60)}…' : line}',
      'body': '$s\n\n---\nVersiya: $kAppVersion ($kBuildNumber)\nTizim: $os',
    });
    bool ok;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    if (!ok) {
      setState(() => _error = context.t('report_no_browser'));
      return;
    }
    await widget.prefs.remove(_draftKey);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(20, 14, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.t('report_problem'), textAlign: TextAlign.center, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: context.fg)),
          const SizedBox(height: 12),
          GlassField(
            controller: _text,
            hint: context.t('report_hint'),
            maxLines: 5,
            maxLength: 1200,
            onChanged: (v) => widget.prefs.setString(_draftKey, v),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontSize: 13, color: Colors.red)),
          ],
          const SizedBox(height: 10),
          Text(context.t('report_note'), style: TextStyle(fontSize: 13, color: context.fgMuted)),
          const SizedBox(height: 16),
          GlassButton(label: context.t('report_send'), onTap: _send),
        ],
      ),
    ),
  );
}
