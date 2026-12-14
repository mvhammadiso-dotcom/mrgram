import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Yuklash jarayoni telefonning "jonli" joyida: Android 16+ Live Update — status bar kapsulasi,
/// Samsung Now Bar va Live Update'ni qo'llaydigan boshqa telefonlarning orollari; Xiaomi'da focus.
/// Faqat Android. Xatolar e'tiborsiz qoldiriladi (yuklashning o'ziga ta'sir qilmaydi).
class LiveActivity {
  LiveActivity._();
  static const _ch = MethodChannel('mrgram/system');

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void _call(String m, Map<String, Object?> args) {
    if (!supported) return;
    _ch.invokeMethod<bool>(m, args).catchError((_) => false);
  }

  /// total <= 0 — qancha qolgani noma'lum
  static void progress(String title, String text, {int done = 0, int total = 0, String? chip}) =>
      _call('live', {'title': title, 'text': text, 'done': done, 'total': total, 'chip': chip});

  /// Tugadi — qisqa xabar, bir necha soniyada o'zi yo'qoladi
  static void done(String title, String text) => _call('liveEnd', {'title': title, 'text': text});

  static void cancel() => _call('liveEnd', {});

  /// Android 16+: "jonli bildirishnomalar" ruxsati sahifasi
  static Future<bool> openSettings() async {
    if (!supported) return false;
    try {
      return await _ch.invokeMethod<bool>('liveSettings') ?? false;
    } catch (_) {
      return false;
    }
  }
}
