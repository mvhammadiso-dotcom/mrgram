import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart' show MethodChannel;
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

  /// Ilovaning o'zi ko'rsatgan bildirishnoma bosilganda (Android, PushService)
  static const _taps = MethodChannel('mrgram/push');
  static bool _tapsReady = false;

  static Future<void> _listenTaps() async {
    if (_tapsReady) return;
    _tapsReady = true;
    try {
      _taps.setMethodCallHandler((c) async {
        if (c.method == 'open') Notifier.deliverTap('${c.arguments}');
      });
      final p = await _taps.invokeMethod<String>('initial');
      if (p != null && p.isNotEmpty) Notifier.deliverTap(p);
    } catch (_) {}
  }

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

  /// Telefondagi boshqa akkauntlarning sessiya tokenlari: ularga ham push keladi
  static List<String> _others = const [];

  /// Kirgandan keyin (va til yoki akkaunt almashganda) chaqiriladi.
  /// [others] — shu telefondagi boshqa akkauntlar: hozir ochiq bo'lmasa ham ularga bildirishnoma keladi.
  static Future<void> register(String lang, {List<String> others = const []}) async {
    _lang = lang;
    _others = others;
    if (Notifier.supported) _listenTaps().ignore();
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

  /// native: 2 — telefon push'ni o'zi ko'rsatadi (PushService), bir nechta akkaunt, javob/o'qildi tugmalari
  static const _nativeVersion = 2;

  static Future<void> _send(String t) async {
    final body = {'token': t, 'lang': _lang, 'native': _nativeVersion};
    final r = await Api.instance.post('/push/token', body);
    await _setActive(r['enabled'] == true);
    for (final other in _others) {
      Api.instance.postWithToken('/push/token', other, body).ignore();
    }
  }

  static Future<void> _setActive(bool v) async {
    active = v;
    final p = await SharedPreferences.getInstance();
    await p.setBool('fcm_active', v);
  }

  static void _open(RemoteMessage m) => Notifier.deliverTap('${m.data['payload'] ?? 'notifications'}');

  // ---------- telefonning o'zi ko'rsatadigan bildirishnomalar (Android) ----------

  static String _activeUid = '';
  static int? _openChat;

  static Future<void> _native(String method, [Object? args]) async {
    if (!Notifier.supported) return;
    try {
      await _taps.invokeMethod(method, args);
    } catch (_) {}
  }

  /// Telefondagi akkauntlar: bildirishnomadan javob shu akkaunt nomidan yuboriladi
  static Future<void> syncAccounts(List<Map<String, Object?>> accounts, int? active) {
    _activeUid = active == null ? '' : '$active';
    return _native('accounts', {'accounts': accounts, 'active': _activeUid, 'base': Api.instance.baseUrl});
  }

  /// Ilovada ochiq chat: uning bildirishnomasi olib tashlanadi, yangilari chiqmaydi
  static void setOpenChat(int? chatId) {
    _openChat = chatId;
    _native('state', {'active': _activeUid, 'chat': chatId == null ? '' : '$chatId'}).ignore();
  }

  static int? get openChat => _openChat;

  /// Ilova ichidagi ulanishdan kelgan bildirishnoma — push bilan bir xil ko'rinishda.
  /// Push ham kelsa, telefon uni ikkinchi marta ko'rsatmaydi. false — ko'rsatib bo'lmadi.
  static Future<bool> showNative(Map<String, String> data) async {
    if (!Notifier.supported) return false;
    try {
      await _taps.invokeMethod('show', data);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> cancelNative(String tag) => _native('cancel', {'tag': tag});

  /// Akkauntdan chiqishda: bu qurilmaga shu akkaunt uchun push to'xtaydi (boshqa akkauntlarga kelaveradi)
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
