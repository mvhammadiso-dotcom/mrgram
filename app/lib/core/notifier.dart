import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n.dart';
import 'models.dart';

/// Tizim bildirishnomalari (Android). Ilova ochiq paytda real vaqt hodisalaridan,
/// yopiq paytda esa fon vazifasidan (background.dart) chaqiriladi.
class Notifier {
  Notifier._();
  static final Notifier instance = Notifier._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// Bildirishnoma bosilganda (payload: `notifications`, `chat:ID`, `update`)
  static void Function(String payload)? onTap;
  static String? pendingTap;

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> init() async {
    if (_ready || !supported) return;
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')),
      onDidReceiveNotificationResponse: (r) {
        final p = r.payload ?? '';
        if (onTap != null) {
          onTap!(p);
        } else {
          pendingTap = p;
        }
      },
    );
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) pendingTap = launch!.notificationResponse?.payload;
    _ready = true;
  }

  Future<void> show({required int id, required String title, required String body, String? payload, String lang = 'uz'}) async {
    if (!supported) return;
    await init();
    await _plugin.show(
      id: id,
      title: title,
      body: body,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'activity',
          tr(lang, 'notif_channel'),
          importance: Importance.high,
          priority: Priority.high,
          color: const Color(0xFF000000),
          category: AndroidNotificationCategory.social,
        ),
      ),
    );
  }

  // ----- matnlar -----

  static String notificationText(String lang, Json n) {
    final actor = '${(n['actor'] as Map?)?['username'] ?? ''}';
    final type = '${n['type']}';
    var s = '$actor ${tr(lang, 'n_$type')}';
    final text = '${n['text'] ?? ''}';
    if (text.isNotEmpty && (type == 'comment' || type == 'mention' || type == 'reply' || type == 'comment_like')) s += ' $text';
    return s;
  }

  static String messageText(String lang, Json m) {
    return switch ('${m['kind']}') {
      'image' => tr(lang, 'sent_photo'),
      'video' => tr(lang, 'sent_video'),
      'post' => tr(lang, 'sent_post'),
      'like' => '❤️',
      'story_reply' => '${tr(lang, 'replied_story')}: ${m['text'] ?? ''}',
      _ => '${m['text'] ?? ''}',
    };
  }

  /// Takrorlanmasligi uchun eng so'nggi ko'rsatilgan id'lar (fon va oldingi plan orasida umumiy)
  static Future<bool> claim(String key, int id) async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    final last = p.getInt(key) ?? 0;
    if (id <= last) return false;
    await p.setInt(key, id);
    return true;
  }
}
