import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:permission_handler/permission_handler.dart';
import 'package:photo_manager/photo_manager.dart';

/// Telefon ruxsatlari (kamera, mikrofon, galereya, bildirishnomalar, kontaktlar).
/// Web'da brauzer ruxsatlarni o'zi so'raydi — bu yerda doim "bor" deb qaytariladi.
enum AppPermission { camera, microphone, photos, notifications, contacts }

class Permissions {
  static Permission _of(AppPermission p) => switch (p) {
        AppPermission.camera => Permission.camera,
        AppPermission.microphone => Permission.microphone,
        AppPermission.photos => Permission.photos,
        AppPermission.notifications => Permission.notification,
        AppPermission.contacts => Permission.contacts,
      };

  static bool get supported => !kIsWeb;

  static Future<bool> granted(AppPermission p) async {
    if (!supported) return true;
    if (p == AppPermission.photos) {
      final s = await PhotoManager.getPermissionState(requestOption: const PermissionRequestOption());
      return s.hasAccess;
    }
    final s = await _of(p).status;
    return s.isGranted || s.isLimited;
  }

  /// Ruxsat so'raydi. Avval butunlay rad etilgan bo'lsa — telefon sozlamalarini ochadi.
  static Future<bool> request(AppPermission p, {bool openSettingsIfDenied = false}) async {
    if (!supported) return true;
    if (p == AppPermission.photos) {
      final s = await PhotoManager.requestPermissionExtend();
      if (s.hasAccess) return true;
      if (openSettingsIfDenied) await PhotoManager.openSetting();
      return false;
    }
    final perm = _of(p);
    var s = await perm.status;
    if (s.isGranted || s.isLimited) return true;
    if (s.isPermanentlyDenied) {
      if (openSettingsIfDenied) await openAppSettings();
      return false;
    }
    s = await perm.request();
    if (s.isPermanentlyDenied && openSettingsIfDenied) await openAppSettings();
    return s.isGranted || s.isLimited;
  }

  /// Kamera uchun: kamera + mikrofon (video ovozi uchun)
  static Future<bool> camera() async {
    final cam = await request(AppPermission.camera, openSettingsIfDenied: true);
    if (!cam) return false;
    await request(AppPermission.microphone);
    return true;
  }

  static Future<void> openSettings() => openAppSettings();
}
