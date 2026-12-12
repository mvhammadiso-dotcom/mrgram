import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Server manzili: build paytida --dart-define=API_URL=... orqali beriladi,
/// ilova ichida "Server manzili" sozlamasidan ham o'zgartirsa bo'ladi.
/// Web versiyada sukut bo'yicha sayt joylashgan serverning o'zi ishlatiladi.
const String _envApiUrl = String.fromEnvironment('API_URL');
String get kDefaultApiUrl {
  if (_envApiUrl.isNotEmpty) return _envApiUrl;
  if (kIsWeb) return Uri.base.origin;
  return 'http://10.0.2.2:3000';
}

class ApiException implements Exception {
  ApiException(this.status, this.code);
  final int status;
  final String code;
  @override
  String toString() => 'ApiException($status, $code)';
}

class Api {
  Api._();
  static final Api instance = Api._();

  String baseUrl = kDefaultApiUrl;
  String? token;
  final http.Client _client = http.Client();

  /// Sessiya tugaganda (401) chaqiriladi
  void Function()? onUnauthorized;

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    baseUrl = p.getString('api_url') ?? kDefaultApiUrl;
    token = p.getString('token');
  }

  Future<void> setBaseUrl(String url) async {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.startsWith('http')) u = 'https://$u';
    baseUrl = u;
    final p = await SharedPreferences.getInstance();
    await p.setString('api_url', u);
  }

  Future<void> setToken(String? t) async {
    token = t;
    final p = await SharedPreferences.getInstance();
    if (t == null) {
      await p.remove('token');
    } else {
      await p.setString('token', t);
    }
  }

  /// "/media/abc.jpg" -> to'liq manzil
  String media(String? path) {
    if (path == null || path.isEmpty) return '';
    if (path.startsWith('http')) return path;
    return '$baseUrl$path';
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  Future<Map<String, dynamic>> _handle(http.Response r) async {
    Map<String, dynamic> data;
    try {
      data = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException(r.statusCode, 'bad_response');
    }
    if (r.statusCode >= 400) {
      if (r.statusCode == 401 && token != null) onUnauthorized?.call();
      throw ApiException(r.statusCode, (data['error'] ?? 'error').toString());
    }
    return data;
  }

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final u = Uri.parse('$baseUrl/api$path');
    if (query == null || query.isEmpty) return u;
    return u.replace(queryParameters: {
      ...u.queryParameters,
      for (final e in query.entries)
        if (e.value != null) e.key: '${e.value}',
    });
  }

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() fn) async {
    try {
      final r = await fn().timeout(const Duration(seconds: 30));
      return await _handle(r);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException(0, 'timeout');
    } catch (_) {
      throw ApiException(0, 'network');
    }
  }

  Future<Map<String, dynamic>> get(String path, [Map<String, dynamic>? query]) =>
      _send(() => _client.get(_uri(path, query), headers: _headers));
  Future<Map<String, dynamic>> post(String path, [Object? body]) =>
      _send(() => _client.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));
  Future<Map<String, dynamic>> patch(String path, [Object? body]) =>
      _send(() => _client.patch(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));
  Future<Map<String, dynamic>> delete(String path, [Object? body]) =>
      _send(() => _client.delete(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  /// Faylni serverga yuklaydi: {url, kind}
  Future<Map<String, dynamic>> upload(Uint8List bytes, String mime) async {
    try {
      final r = await _client
          .post(_uri('/media'),
              headers: {'Content-Type': mime, if (token != null) 'Authorization': 'Bearer $token'}, body: bytes)
          .timeout(const Duration(minutes: 5));
      return await _handle(r);
    } on ApiException {
      rethrow;
    } catch (_) {
      throw ApiException(0, 'network');
    }
  }

  Uri wsUri() {
    final u = Uri.parse(baseUrl);
    return u.replace(scheme: u.scheme == 'https' ? 'wss' : 'ws', path: '/ws', queryParameters: {'token': token ?? ''});
  }
}

/// Fayl nomidan MIME turini aniqlash
String mimeFromName(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.webp')) return 'image/webp';
  if (n.endsWith('.gif')) return 'image/gif';
  if (n.endsWith('.heic') || n.endsWith('.heif')) return 'image/heic';
  if (n.endsWith('.mp4') || n.endsWith('.m4v')) return 'video/mp4';
  if (n.endsWith('.mov')) return 'video/quicktime';
  if (n.endsWith('.webm')) return 'video/webm';
  if (n.endsWith('.m4a')) return 'audio/mp4';
  if (n.endsWith('.aac')) return 'audio/aac';
  if (n.endsWith('.mp3')) return 'audio/mpeg';
  return 'image/jpeg';
}
