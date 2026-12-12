import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/updater.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Sozlamalar → Ilovani yangilash
class UpdateScreen extends StatefulWidget {
  const UpdateScreen({super.key});
  @override
  State<UpdateScreen> createState() => _UpdateScreenState();
}

class _UpdateScreenState extends State<UpdateScreen> {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    await Updater.instance.check(notify: false);
    if (mounted) setState(() => _checking = false);
  }

  Future<void> _install(UpdateInfo info) async {
    final err = await Updater.instance.downloadAndInstall(info);
    if (err != null && mounted) toast(context, err);
  }

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('update_app')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(16, topInset(context) + 24, 16, bottomInset(context)),
        children: [
          const Center(child: MrgramMark(size: 72)),
          const SizedBox(height: 14),
          Center(
            child: Text(context.t('current_version', {'v': kBuildNumber == 0 ? 'dev' : '$kBuildNumber'}),
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: context.fg)),
          ),
          const SizedBox(height: 22),
          ValueListenableBuilder<UpdateInfo?>(
            valueListenable: u.available,
            builder: (context, info, _) {
              if (_checking) return const Loader();
              if (info == null) {
                return Column(children: [
                  Icon(Icons.check_circle_outline_rounded, size: 36, color: context.fg),
                  const SizedBox(height: 8),
                  Text(context.t('up_to_date'), style: TextStyle(color: context.fgMuted)),
                  const SizedBox(height: 18),
                  GlassButton(label: context.t('check_updates'), primary: false, expand: false, icon: Icons.refresh_rounded, onTap: _check),
                ]);
              }
              return Glass(
                radius: 20,
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Container(width: 9, height: 9, decoration: const BoxDecoration(color: Brand.like, shape: BoxShape.circle)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(context.t('new_version', {'v': '${info.build}'}),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: context.fg)),
                    ),
                    if (info.size > 0) Text('${(info.size / 1048576).toStringAsFixed(1)} MB', style: TextStyle(color: context.fgMuted, fontSize: 13)),
                  ]),
                  if (info.notes.trim().isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(info.notes.trim(), maxLines: 8, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.fgMuted, fontSize: 13)),
                  ],
                  const SizedBox(height: 14),
                  ValueListenableBuilder<double?>(
                    valueListenable: u.progress,
                    builder: (context, p, _) => p == null
                        ? GlassButton(label: context.t('download_install'), icon: Icons.download_rounded, onTap: () => _install(info))
                        : Column(children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(value: p, minHeight: 6, backgroundColor: context.hairline),
                            ),
                            const SizedBox(height: 8),
                            Text(context.t('downloading', {'p': '${(p * 100).round()}'}), style: TextStyle(color: context.fgMuted, fontSize: 13)),
                          ]),
                  ),
                ]),
              );
            },
          ),
          const SizedBox(height: 22),
          Text(context.t('auto_check_hint'), textAlign: TextAlign.center, style: TextStyle(color: context.fgMuted, fontSize: 12.5)),
        ],
      ),
    );
  }
}
