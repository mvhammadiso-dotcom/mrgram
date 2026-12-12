import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';
import '../core/permissions.dart';
import '../ui/common.dart';
import '../ui/glass.dart';

/// Sozlamalar → Ruxsatlar: kamera, mikrofon, galereya, bildirishnomalar, kontaktlar
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});
  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> with WidgetsBindingObserver {
  final Map<AppPermission, bool> _state = {};

  static const _info = {
    AppPermission.camera: (Icons.photo_camera_outlined, 'perm_camera', 'perm_camera_hint'),
    AppPermission.microphone: (Icons.mic_none_rounded, 'perm_microphone', 'perm_microphone_hint'),
    AppPermission.photos: (Icons.photo_library_outlined, 'perm_photos', 'perm_photos_hint'),
    AppPermission.notifications: (Icons.notifications_none_rounded, 'perm_notifications', 'perm_notifications_hint'),
    AppPermission.contacts: (Icons.contacts_outlined, 'perm_contacts', 'perm_contacts_hint'),
  };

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
    for (final p in AppPermission.values) {
      _state[p] = await Permissions.granted(p);
    }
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
          Glass(
            radius: 18,
            shadow: false,
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(children: [
              for (final p in AppPermission.values)
                ListTile(
                  leading: Icon(_info[p]!.$1, color: context.fg),
                  title: Text(context.t(_info[p]!.$2)),
                  subtitle: Text(context.t(_info[p]!.$3), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: _state[p] == true
                      ? Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.check_circle_rounded, size: 18, color: context.fg),
                          const SizedBox(width: 4),
                          Text(context.t('granted'), style: TextStyle(fontSize: 12.5, color: context.fgMuted)),
                        ])
                      : GlassButton(
                          label: context.t('allow'),
                          expand: false,
                          height: 32,
                          onTap: () async {
                            await Permissions.request(p, openSettingsIfDenied: true);
                            _refresh();
                          },
                        ),
                ),
            ]),
          ),
          const SizedBox(height: 14),
          Center(
            child: TextButton.icon(
              onPressed: Permissions.openSettings,
              icon: Icon(Icons.settings_outlined, size: 18, color: context.fg),
              label: Text(context.t('open_settings'), style: TextStyle(color: context.fg, fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}
