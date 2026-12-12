import 'package:flutter/services.dart';

/// Telefonning ovoz tugmalari (Android: MainActivity.kt → "mrgram/volume" kanali).
/// Hodisa tizimga ham o'tadi — ovoz balandligi odatdagidek o'zgaradi.
class VolumeKeys {
  static const _ch = MethodChannel('mrgram/volume');

  static void init({required VoidCallback onUp}) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'up') onUp();
    });
    // ba'zi qurilmalarda hodisa Flutter'ga klaviatura orqali ham keladi — ikkalasi ham bir xil natija beradi
    HardwareKeyboard.instance.addHandler((e) {
      if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.audioVolumeUp) onUp();
      return false;
    });
  }
}
