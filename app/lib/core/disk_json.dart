import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:path_provider/path_provider.dart';

/// Oxirgi javoblarni diskda saqlash: ilova ochilganda ekran internetni kutmasdan darhol ko'rinadi.
class DiskJson {
  static Future<File?> _file(String name) async {
    if (kIsWeb) return null;
    final d = await getApplicationSupportDirectory();
    return File('${d.path}/cache_$name.json');
  }

  static Future<Map<String, dynamic>?> read(String name) async {
    try {
      final f = await _file(name);
      if (f == null || !await f.exists()) return null;
      return await compute(_decode, await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String name, Map<String, dynamic> data) async {
    try {
      final f = await _file(name);
      if (f == null) return;
      await f.writeAsString(await compute(jsonEncode, data));
    } catch (_) {}
  }
}

Map<String, dynamic> _decode(String s) => jsonDecode(s) as Map<String, dynamic>;
