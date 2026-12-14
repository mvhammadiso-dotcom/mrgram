import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/i18n.dart';
import '../core/live_activity.dart';
import '../core/permissions.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Ruxsatlar holati (sozlamalar sahifasi ham, kirgandan keyingi oyna ham shuni ishlatadi)
class _PermState {
  final Map<AppPermission, bool> granted = {};
  bool batteryFree = true;
  bool strictMaker = false;
  bool xiaomi = false;

  /// Android 16+: "jonli bildirishnomalar" (orol / Now Bar) ruxsati; eski Android'da null
  bool? liveUpdates;

  Future<void> refresh() async {
    for (final p in AppPermission.values) {
      granted[p] = await Permissions.granted(p);
    }
    if (SystemSettings.supported) {
      final info = await SystemSettings.info();
      batteryFree = info['batteryFree'] != false;
      final m = '${info['manufacturer'] ?? ''}';
      strictMaker = SystemSettings.strictMakers.contains(m);
      xiaomi = const ['xiaomi', 'redmi', 'poco'].contains(m);
      final live = info['liveUpdates'];
      liveUpdates = live is bool ? live : null;
    }
  }

  bool get allGranted => AppPermission.values.every((p) => granted[p] == true) && batteryFree;
}

const _info = {
  AppPermission.notifications: (Icons.notifications_none_rounded, 'perm_notifications', 'perm_notifications_hint'),
  AppPermission.camera: (Icons.photo_camera_outlined, 'perm_camera', 'perm_camera_hint'),
  AppPermission.microphone: (Icons.mic_none_rounded, 'perm_microphone', 'perm_microphone_hint'),
  AppPermission.photos: (Icons.photo_library_outlined, 'perm_photos', 'perm_photos_hint'),
  AppPermission.contacts: (Icons.contacts_outlined, 'perm_contacts', 'perm_contacts_hint'),
};

/// Ruxsatlar ro'yxati: har biri yonida holati yoki "Ruxsat berish" tugmasi
class _PermList extends StatelessWidget {
  const _PermList({required this.state, required this.onChanged});
  final _PermState state;
  final VoidCallback onChanged;

  Widget _status(BuildContext context, bool ok, Future<void> Function() onTap) {
    if (ok) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_circle_rounded, size: 18, color: context.fg),
          const SizedBox(width: 4),
          Text(context.t('granted'), style: TextStyle(fontSize: 12.5, color: context.fgMuted)),
        ],
      );
    }
    return GlassButton(
      label: context.t('allow'),
      expand: false,
      height: 32,
      onTap: () async {
        await onTap();
        onChanged();
      },
    );
  }

  Widget _row(BuildContext context, IconData icon, String title, String hint, Widget trailing) => ListTile(
    leading: Icon(icon, color: context.fg),
    title: Text(context.t(title)),
    subtitle: Text(context.t(hint), maxLines: 3, overflow: TextOverflow.ellipsis),
    trailing: trailing,
  );

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: 18,
      shadow: false,
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        children: [
          for (final p in _info.keys)
            _row(
              context,
              _info[p]!.$1,
              _info[p]!.$2,
              _info[p]!.$3,
              _status(context, state.granted[p] == true, () => Permissions.request(p, openSettingsIfDenied: true)),
            ),
          if (SystemSettings.supported) ...[
            _row(
              context,
              Icons.battery_charging_full_rounded,
              'perm_battery',
              'perm_battery_hint',
              _status(context, state.batteryFree, SystemSettings.requestBattery),
            ),
            // Xiaomi, vivo, OPPO va boshqalarda ilova yopilganda push kelishi uchun alohida ruxsat kerak
            if (state.strictMaker)
              _row(
                context,
                Icons.restart_alt_rounded,
                'perm_autostart',
                'perm_autostart_hint',
                GlassButton(label: context.t('set_up'), expand: false, height: 32, primary: false, onTap: SystemSettings.openAutostart),
              ),
            // Android 16+: yuklash jarayoni orol / Now Bar / status bar kapsulasida
            if (state.liveUpdates != null)
              _row(
                context,
                Icons.view_stream_rounded,
                'perm_live',
                'perm_live_hint',
                _status(context, state.liveUpdates == true, () async => LiveActivity.openSettings()),
              ),
            // Xiaomi'da ekran tepasidagi (va "orol"dagi) bildirishnoma alohida yoqiladi
            if (state.xiaomi)
              _row(
                context,
                Icons.picture_in_picture_alt_outlined,
                'perm_floating',
                'perm_floating_hint',
                GlassButton(label: context.t('set_up'), expand: false, height: 32, primary: false, onTap: SystemSettings.openChannel),
              ),
          ],
        ],
      ),
    );
  }
}

/// Sozlamalar → Ruxsatlar
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});
  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> with WidgetsBindingObserver {
  final _s = _PermState();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    await _s.refresh();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: GlassTopBar(title: context.t('permissions')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(12, topInset(context) + 8, 12, bottomInset(context)),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
            child: Text(context.t('permissions_hint'), style: TextStyle(color: context.fgMuted, fontSize: 13)),
          ),
          _PermList(state: _s, onChanged: _refresh),
          const SizedBox(height: 14),
          Center(
            child: TextButton.icon(
              onPressed: Permissions.openSettings,
              icon: Icon(Icons.settings_outlined, size: 18, color: context.fg),
              label: Text(
                context.t('open_settings'),
                style: TextStyle(color: context.fg, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ro'yxatdan o'tgandan (yoki shu telefonda birinchi kirgandan) keyin darhol chiqadi:
/// ochilishi bilan barcha ruxsatlar ketma-ket so'raladi, so'ng holati ko'rsatiladi.
class PermissionsIntroScreen extends StatefulWidget {
  const PermissionsIntroScreen({super.key});

  /// Shu telefonda bir marta ko'rsatiladi
  static Future<void> maybeShow(BuildContext context) async {
    if (!Permissions.supported) return;
    final p = await SharedPreferences.getInstance();
    if (p.getBool('perm_intro_done') ?? false) return;
    await p.setBool('perm_intro_done', true);
    if (!context.mounted) return;
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const PermissionsIntroScreen()));
  }

  @override
  State<PermissionsIntroScreen> createState() => _PermissionsIntroScreenState();
}

class _PermissionsIntroScreenState extends State<PermissionsIntroScreen> with WidgetsBindingObserver {
  final _s = _PermState();
  bool _asking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh().then((_) {
      // oyna ochilishi bilan so'rash boshlanadi
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted) _allowAll();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_asking) _refresh();
  }

  Future<void> _refresh() async {
    await _s.refresh();
    if (mounted) setState(() {});
  }

  /// Tizim oynalari ketma-ket chiqadi; rad etilganlari keyin "Ruxsat berish" tugmasi bilan qoladi
  Future<void> _allowAll() async {
    if (_asking) return;
    setState(() => _asking = true);
    for (final p in _info.keys) {
      if (!await Permissions.granted(p)) await Permissions.request(p);
    }
    if (SystemSettings.supported && !await SystemSettings.batteryFree()) {
      await SystemSettings.requestBattery();
      // tizim oynasidan ilovaga qaytguncha biroz kutiladi
      await Future.delayed(const Duration(milliseconds: 600));
    }
    _asking = false;
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Scaffold(
      body: ListView(
        padding: EdgeInsets.fromLTRB(14, mq.padding.top + 28, 14, mq.padding.bottom + 20),
        children: [
          const Center(child: MrgramMark(size: 64)),
          const SizedBox(height: 16),
          Text(
            context.t('perm_intro_title'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: context.fg),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              context.t('perm_intro_hint'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: context.fgMuted, height: 1.35),
            ),
          ),
          const SizedBox(height: 20),
          _PermList(state: _s, onChanged: _refresh),
          const SizedBox(height: 20),
          if (!_s.allGranted) ...[GlassButton(label: context.t('allow_all'), loading: _asking, onTap: _allowAll), const SizedBox(height: 10)],
          GlassButton(label: context.t('continue'), primary: _s.allGranted, onTap: () => Navigator.pop(context)),
        ],
      ),
    );
  }
}
