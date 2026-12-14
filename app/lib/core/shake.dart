import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

/// Telefon qattiq silkitilganini aniqlash (Android). Bir soniya ichida bir necha kuchli
/// tebranish bo'lsa — [onShake] chaqiriladi; ketma-ket ikki marta chiqib ketmasligi uchun tanaffus bor.
class ShakeDetector {
  ShakeDetector({required this.onShake});
  final VoidCallback onShake;

  /// m/s² — og'irlik kuchisiz tezlanish (oddiy yurish ~3–6, qattiq silkitish 20+)
  static const double _threshold = 21;
  static const _window = Duration(milliseconds: 900);
  static const _cooldown = Duration(seconds: 6);

  StreamSubscription<UserAccelerometerEvent>? _sub;
  final List<DateTime> _peaks = [];
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  void start() {
    if (!supported || _sub != null) return;
    try {
      _sub = userAccelerometerEventStream(samplingPeriod: const Duration(milliseconds: 40)).listen(_onEvent, onError: (_) => stop());
    } catch (_) {
      _sub = null;
    }
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _peaks.clear();
  }

  void _onEvent(UserAccelerometerEvent e) {
    final g = math.sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
    if (g < _threshold) return;
    final now = DateTime.now();
    if (now.difference(_last) < _cooldown) return;
    // bitta zarba bir necha o'lchovda ko'rinadi — 120 ms ichidagilar bitta hisoblanadi
    if (_peaks.isNotEmpty && now.difference(_peaks.last) < const Duration(milliseconds: 120)) return;
    _peaks
      ..add(now)
      ..removeWhere((t) => now.difference(t) > _window);
    if (_peaks.length >= 3) {
      _peaks.clear();
      _last = now;
      onShake();
    }
  }
}
