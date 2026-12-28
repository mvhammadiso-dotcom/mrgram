import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/liquid_glass.dart';

/// Ilova qotmasligi uchun nazoratchi: kadr chizilishi telefonda ulgurmayotgan bo'lsa, suyuq shisha
/// effekti o'chadi va shu holat eslab qolinadi. Foydalanuvchi uni sozlamadan o'zi yoqsa, boshqa tegilmaydi.
class Tezlik {
  Tezlik._();
  static const window = 90;
  static const slow = Duration(milliseconds: 20);
  static int _all = 0, _slow = 0;
  static DateTime? _from;

  static void start(SharedPreferences p) {
    if (kIsWeb || _from != null || !liquidGlassOn.value || p.containsKey('liquid_glass')) return;
    // Emulator har doim sekin, u yerda o'lchov ma'nosiz
    if (Platform.operatingSystemVersion.contains('sdk_gphone')) return;
    // Ochilishdagi birinchi kadrlar har qanday telefonda sekin
    _from = DateTime.now().add(const Duration(seconds: 3));
    late final TimingsCallback cb;
    cb = (list) {
      if (!liquidGlassOn.value || p.containsKey('liquid_glass')) {
        SchedulerBinding.instance.removeTimingsCallback(cb);
        return;
      }
      if (DateTime.now().isBefore(_from!)) return;
      if (tooSlow(list.map((f) => f.rasterDuration))) {
        SchedulerBinding.instance.removeTimingsCallback(cb);
        liquidGlassOn.value = false;
        p.setBool('liquid_glass', false);
      }
    };
    SchedulerBinding.instance.addTimingsCallback(cb);
  }

  /// Har [window] kadrda to'rtdan biridan ko'pi sekin bo'lsa — true
  @visibleForTesting
  static bool tooSlow(Iterable<Duration> frames) {
    for (final d in frames) {
      _all++;
      if (d > slow) _slow++;
      if (_all < window) continue;
      final bad = _slow * 4 > _all;
      _all = _slow = 0;
      if (bad) return true;
    }
    return false;
  }
}
