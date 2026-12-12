import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'notifier.dart';

/// Haqiqiy push bildirishnomalar (Firebase Cloud Messaging): ilova yopiq bo'lsa ham
/// like, izoh, obuna va xabarlar darhol telefonga keladi.
///
/// Firebase sozlanmagan (APK'da kalitlar yo'q yoki serverda FCM yo'q) bo'lsa — hech narsa buzilmaydi:
/// bildirishnomalar avvalgidek real vaqt ulanishi va fon tekshiruvi orqali ko'rsatiladi.
class Push {
  Push._();

  /// Server shu qurilmaga push yubora oladi (unda ilova fondaligida mahalliy nusxa ko'rsatilmaydi)
  static bool active = false;

  static bool _listening = false;
  static String? _token;
  static String _lang = 'uz';
  static StreamSubscription<String>? _refresh;

  static Future<bool> _firebase() async {
    if (!Notifier.supported) return false;
    if (Firebase.apps.isNotEmpty) return true;
    try {
      await Firebase.initializeApp();
      return true;
    } catch (_) {
      return false; // APK'da Firebase sozlamalari yo'q
    }
  }

  /// Kirgandan keyin (va til yoki akkaunt almashganda) chaqiriladi
  static Future<void> register(String lang) async {
    _lang = lang;
    if (!await _firebase()) return _setActive(false);
    try {
      final fm = FirebaseMessaging.instance;
      if (!_listening) {
        _listening = true;
        // push bosilib ilova ochilganda — tegishli ekran
        FirebaseMessaging.onMessageOpenedApp.listen(_open);
        final first = await fm.getInitialMessage();
        if (first != null) _open(first);
        // Oddiy FCM tokeni: server HTTP v1 API orqali shu tokenga yuboradi (yangi FID usuli hali barqaror emas)
        // ignore: deprecated_member_use
        _refresh = fm.onTokenRefresh.listen((t) {
          _token = t;
          _send(t).ignore();
        });
      }
      // ignore: deprecated_member_use
      final t = await fm.getToken();
      if (t == null) {
        await _setActive(false);
        return;
      }
      _token = t;
      await _send(t);
    } catch (_) {
      await _setActive(false);
    }
  }

  static Future<void> _send(String t) async {
    final r = await Api.instance.post('/push/token', {'token': t, 'lang': _lang});
    await _setActive(r['enabled'] == true);
  }

  static Future<void> _setActive(bool v) async {
    active = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool('fcm_active', v);
  }

  static void _open(RemoteMessage m) => Notifier.deliverTap('${m.data['payload'] ?? 'notifications'}');

  /// Akkauntdan chiqishda: bu qurilmaga push to'xtaydi
  static Future<void> unregister() async {
    final t = _token;
    await _setActive(false);
    if (t == null) return;
    try {
      await Api.instance.post('/push/unregister', {'token': t});
    } catch (_) {}
  }

  static Future<void> dispose() async {
    await _refresh?.cancel();
    _refresh = null;
    _listening = false;
  }
}
