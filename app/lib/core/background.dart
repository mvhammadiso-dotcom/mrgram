import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

import 'api.dart';
import 'models.dart';
import 'notifier.dart';
import 'updater.dart';

/// Ilova yopiq bo'lganda ham ishlaydigan fon vazifasi (Android WorkManager, ~15 daqiqada bir):
///  - yangi bildirishnoma va xabarlarni tekshirib, tizim bildirishnomasini ko'rsatadi
///  - har soatda yangi APK versiyasini tekshiradi
@pragma('vm:entry-point')
void backgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    try {
      await runBackgroundSync();
    } catch (_) {}
    return true;
  });
}

class Background {
  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> register() async {
    if (!supported) return;
    try {
      await Workmanager().initialize(backgroundDispatcher);
      await Workmanager().registerPeriodicTask(
        'mrgram-sync',
        'sync',
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
    } catch (_) {}
  }
}

/// Fon tekshiruvi (oldingi planda ham chaqirish mumkin — id'lar takrorlanmaydi)
Future<void> runBackgroundSync() async {
  final p = await SharedPreferences.getInstance();
  await p.reload();
  final lang = p.getString('lang') ?? 'uz';
  await Api.instance.load();

  // ---- har soatda: yangi versiya ----
  final lastUpd = p.getInt('bg_update_check') ?? 0;
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  if (nowMs - lastUpd > const Duration(minutes: 55).inMilliseconds) {
    await p.setInt('bg_update_check', nowMs);
    final info = await Updater.fetchLatest();
    if (info != null) await Updater.notifyOnce(info);
  }

  if (Api.instance.token == null || (p.getBool('is_admin') ?? false)) return;
  if (!(p.getBool('push_enabled') ?? true)) return;
  // haqiqiy push (Firebase) ishlayotgan bo'lsa — bildirishnoma va xabarlarni u o'zi darhol yetkazadi
  if (p.getBool('fcm_active') ?? false) return;

  // ---- bildirishnomalar ----
  final r = await Api.instance.get('/notifications');
  final list = (r['notifications'] as List).cast<Json>();
  final firstRun = p.getInt('notif_last_id') == null;
  final unread = list.where((n) => n['read'] != true).toList().reversed.toList();
  if (firstRun) {
    // birinchi marta — eski bildirishnomalarni ko'rsatmaymiz
    final maxId = list.isEmpty ? 0 : (list.first['id'] as num).toInt();
    await p.setInt('notif_last_id', maxId);
  } else {
    for (final n in unread.take(5)) {
      final id = (n['id'] as num).toInt();
      if (await Notifier.claim('notif_last_id', id)) {
        await Notifier.instance.show(id: id, title: 'mrgram', body: Notifier.notificationText(lang, n), payload: 'notifications', lang: lang);
      }
    }
  }

  // ---- xabarlar ----
  final me = await Api.instance.get('/auth/me');
  final myId = ((me['user'] as Json)['id'] as num).toInt();
  final d = await Api.instance.get('/dm');
  final convs = (d['conversations'] as List).cast<Json>();
  final msgFirstRun = p.getInt('msg_last_id') == null;
  var maxMsg = p.getInt('msg_last_id') ?? 0;
  for (final c in convs) {
    final m = c['lastMessage'] as Json?;
    if (m == null || c['muted'] == true) continue;
    final mid = (m['id'] as num).toInt();
    if (mid > maxMsg) maxMsg = mid;
    if (msgFirstRun || ((c['unread'] as num?)?.toInt() ?? 0) == 0 || (m['userId'] as num?)?.toInt() == myId) continue;
    if (await Notifier.claim('msg_last_id', mid)) {
      final members = (c['members'] as List? ?? const []).cast<Json>();
      final from = members.firstWhere((u) => (u['id'] as num).toInt() == (m['userId'] as num?)?.toInt(), orElse: () => <String, dynamic>{});
      final title = '${c['title'] ?? ''}'.isNotEmpty ? '${c['title']}' : '${from['username'] ?? 'mrgram'}';
      await Notifier.instance.showMessage(
        id: 500000 + (c['id'] as num).toInt() % 100000,
        chatTitle: title,
        sender: '${from['username'] ?? ''}',
        text: Notifier.messageText(lang, m),
        group: c['isGroup'] == true,
        payload: 'chat:${c['id']}',
        lang: lang,
      );
    }
  }
  if (msgFirstRun || maxMsg > (p.getInt('msg_last_id') ?? 0)) await p.setInt('msg_last_id', maxMsg);
}
