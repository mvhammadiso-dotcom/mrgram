import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:http/http.dart' as http;
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'i18n.dart';
import 'notifier.dart';

/// CI'da `--dart-define=BUILD_NUMBER=<run_number>` bilan beriladi (GitHub release: build-N)
const int kBuildNumber = int.fromEnvironment('BUILD_NUMBER');

/// Foydalanuvchiga ko'rsatiladigan versiya (masalan 8.8.6) — CI pubspec.yaml'dan hisoblab beradi
const String kAppVersion = String.fromEnvironment('APP_VERSION');

/// Ekranda ko'rsatiladigan joriy versiya
String get appVersionLabel => kAppVersion.isNotEmpty ? shownVersion(kAppVersion, kBuildNumber) : (kBuildNumber == 0 ? 'dev' : '$kBuildNumber');

/// Telefondagi Android (API) raqami; noma'lum bo'lsa — 0
int androidSdk = 0;

Future<void> loadAndroidSdk() async {
  if (!Updater.supported) return;
  try {
    final r = await const MethodChannel('mrgram/system').invokeMapMethod<String, dynamic>('info');
    androidSdk = (r?['sdk'] as int?) ?? 0;
  } catch (_) {}
}

/// Ko'rinadigan versiya: Android 17 da haqiqiysi (17.0.0), undan pastida "16.9.9 (yig'ish raqami)".
/// Telefon Android 17 ga o'tishi bilan o'zi almashadi. Solishtirishda ishlatilmaydi.
String shownVersion(String v, int build) => androidSdk > 0 && androidSdk < 37 ? '16.9.9 ($build)' : v;

class UpdateInfo {
  UpdateInfo({required this.build, required this.version, required this.name, required this.notes, required this.size, required this.url});
  final int build;
  final String version;
  final String name;
  final String notes;
  final int size;
  final String url;
}

/// Ilova yangilanishlari: server orqali GitHub'dagi so'nggi APK tekshiriladi (har soatda),
/// yangi versiya chiqsa bildirishnoma yuboriladi va menyuda qizil nuqta ko'rinadi.
class Updater {
  Updater._();
  static final Updater instance = Updater._();

  final available = ValueNotifier<UpdateInfo?>(null);
  final progress = ValueNotifier<double?>(null);
  Timer? _timer;
  DateTime? lastCheck;

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void start() {
    if (!supported) return;
    check();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(hours: 1), (_) => check());
  }

  /// [notify] — yangi versiya haqida (har bir versiya uchun bir marta) bildirishnoma
  Future<UpdateInfo?> check({bool notify = true}) async {
    if (!supported) return null;
    lastCheck = DateTime.now();
    final info = await fetchLatest();
    available.value = info;
    if (info != null && notify) await notifyOnce(info);
    return info;
  }

  static Future<UpdateInfo?> fetchLatest() async {
    try {
      final r = await Api.instance.get('/app/latest');
      final build = (r['build'] as num?)?.toInt() ?? 0;
      // mahalliy yig'ilgan nusxada (BUILD_NUMBER yo'q) taqqoslab bo'lmaydi
      if (kBuildNumber == 0 || build <= kBuildNumber) return null;
      return UpdateInfo(
        build: build,
        version: shownVersion('${r['version'] ?? build}', build),
        name: '${r['name'] ?? 'mrgram $build'}',
        notes: '${r['notes'] ?? ''}',
        size: (r['size'] as num?)?.toInt() ?? 0,
        url: Api.instance.media('${r['url'] ?? '/api/app/download'}'),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<void> notifyOnce(UpdateInfo info) async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    if ((p.getInt('notified_build') ?? 0) >= info.build) return;
    await p.setInt('notified_build', info.build);
    final lang = p.getString('lang') ?? 'uz';
    await Notifier.instance.show(
      id: 900000 + info.build % 1000,
      title: tr(lang, 'update_available'),
      body: tr(lang, 'update_body', {'v': info.version}),
      payload: 'update',
      lang: lang,
    );
  }

  /// APK'ni yuklab olib o'rnatish oynasini ochadi
  Future<String?> downloadAndInstall(UpdateInfo info) async {
    if (progress.value != null) return null;
    progress.value = 0;
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/mrgram-${info.build}.apk');
      final req = http.Request('GET', Uri.parse(info.url));
      final res = await http.Client().send(req);
      if (res.statusCode != 200) throw HttpException('status ${res.statusCode}');
      final total = res.contentLength ?? info.size;
      final sink = file.openWrite();
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) progress.value = got / total;
      }
      await sink.close();
      progress.value = null;
      final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
      return r.type == ResultType.done ? null : r.message;
    } catch (e) {
      progress.value = null;
      return '$e';
    }
  }
}
