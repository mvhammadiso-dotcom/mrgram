import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n.dart';
import 'models.dart' show Json;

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

  /// Bildirishnoma bosilganda (ilova ichidan yoki push'dan) — ekran ochiladi
  static void deliverTap(String payload) {
    if (onTap != null) {
      onTap!(payload);
    } else {
      pendingTap = payload;
    }
  }

  static const _icon = 'ic_stat_mrgram';
  static const _accent = Color(0xFF7A7A80);

  Future<void> init() async {
    if (_ready || !supported) return;
    await _plugin.initialize(
      settings: const InitializationSettings(android: AndroidInitializationSettings(_icon)),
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
    // kanallar oldindan yaratiladi — ilova yopiq paytda kelgan push ham shu kanallarga tushadi
    // (yuqori daraja: ekran tepasida chiqadi, OriginOS/HyperOS "island"lari ham shularni ko'rsatadi)
    try {
      final p = await SharedPreferences.getInstance();
      final lang = p.getString('lang') ?? 'uz';
      final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      await android?.createNotificationChannel(AndroidNotificationChannel('activity', tr(lang, 'notif_channel'), importance: Importance.high));
      await android?.createNotificationChannel(AndroidNotificationChannel('messages', tr(lang, 'messages'), importance: Importance.high));
    } catch (_) {}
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
          icon: _icon,
          importance: Importance.high,
          priority: Priority.high,
          color: _accent,
          category: AndroidNotificationCategory.social,
        ),
      ),
    );
  }

  /// Chat xabari: suhbat ko'rinishida (yuboruvchi ismi bilan), bir chatning xabarlari bitta bildirishnomada
  Future<void> showMessage({
    required int id,
    required String chatTitle,
    required String sender,
    required String text,
    required bool group,
    String? payload,
    String lang = 'uz',
  }) async {
    if (!supported) return;
    await init();
    final from = Person(name: sender.isEmpty ? chatTitle : sender, key: sender);
    await _plugin.show(
      id: id,
      title: chatTitle,
      body: text,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'messages',
          tr(lang, 'messages'),
          icon: _icon,
          importance: Importance.high,
          priority: Priority.high,
          color: _accent,
          category: AndroidNotificationCategory.message,
          styleInformation: MessagingStyleInformation(
            const Person(name: 'mrgram', key: 'me'),
            conversationTitle: group ? chatTitle : null,
            groupConversation: group,
            messages: [Message(text, DateTime.now(), from)],
          ),
        ),
      ),
    );
  }

  // ----- matnlar -----

  static String notificationText(String lang, Json n) {
    final a = n['actor'] as Map?;
    // tasdiqlangan akkaunt — ism yonida ✓
    final actor = '${a?['username'] ?? ''}${a?['verified'] == true ? ' ✓' : ''}';
    final type = '${n['type']}';
    var s = '$actor ${tr(lang, 'n_$type')}';
    final text = '${n['text'] ?? ''}';
    if (text.isNotEmpty && (type == 'comment' || type == 'mention' || type == 'reply' || type == 'comment_like' || type == 'story_answer')) s += ' $text';
    return s;
  }

  static String messageText(String lang, Json m) {
    return switch ('${m['kind']}') {
      'image' => tr(lang, 'sent_photo'),
      'video' => tr(lang, 'sent_video'),
      'post' => tr(lang, 'sent_post'),
      'file' => '📎 ${(m['meta'] is Map ? m['meta']['name'] : null) ?? tr(lang, 'file')}',
      'location' => '📍 ${tr(lang, 'location')}',
      'gif' => '🎞️ GIF',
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
