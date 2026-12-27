import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute, kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Server manzili. Web versiyada — sayt joylashgan serverning o'zi; sayt alohida statik hostingda
/// (Cloudflare Pages: bepul, cheksiz trafik, CDN) ochilgan bo'lsa — asosiy server.
/// Android uchun: build paytida --dart-define=API_URL=... berilsa o'sha, aks holda asosiy server.
const String kProductionApiUrl = String.fromEnvironment('PROD_API_URL', defaultValue: 'https://mrgram.onrender.com');
const String _envApiUrl = String.fromEnvironment('API_URL');
String get kDefaultApiUrl {
  if (kIsWeb) return isStaticWebHost(Uri.base.host) ? kProductionApiUrl : Uri.base.origin;
  if (_envApiUrl.isNotEmpty) return _envApiUrl;
  return kProductionApiUrl;
}

/// Sayt fayllarigina turadigan hosting (API u yerda yo'q)
bool isStaticWebHost(String host) => host == 'pages.dev' || host.endsWith('.pages.dev');

class ApiException implements Exception {
  ApiException(this.status, this.code, [this.detail]);
  final int status;
  final String code;

  /// Tarmoq xatosining sababi (dns, tls, reset, refused, offline, timeout, other) — foydalanuvchiga ko'rsatiladi
  final String? detail;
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

  /// Oxirgi tarmoq xatosining asl matni (muammoni aniqlash uchun ulanish oynasida kichik qilib ko'rsatiladi)
  String? lastNetError;

  /// Tarmoq xatosi turini aniqlash. dart:io web'da yo'q, shuning uchun xato matni bo'yicha.
  static String netReason(Object e) {
    final s = e.toString();
    if (s.contains('Failed host lookup') || s.contains('No address associated') || s.contains('nodename nor servname')) return 'dns';
    if (s.contains('Handshake') || s.contains('CERTIFICATE') || s.contains('TlsException') || s.contains('WRONG_VERSION')) return 'tls';
    if (s.contains('Network is unreachable') || s.contains('No route to host')) return 'offline';
    if (s.contains('Connection refused')) return 'refused';
    if (s.contains('Connection reset') || s.contains('Connection closed') || s.contains('Broken pipe')) return 'reset';
    if (s.contains('timed out') || s.contains('TimeoutException') || e is TimeoutException) return 'timeout';
    return 'other';
  }

  ApiException _netError(Object e) {
    final reason = netReason(e);
    final raw = e.toString().replaceAll(RegExp(r'\s+'), ' ');
    lastNetError = raw.length > 180 ? '${raw.substring(0, 180)}…' : raw;
    return ApiException(0, reason == 'timeout' ? 'timeout' : 'network', reason);
  }

  Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    baseUrl = kDefaultApiUrl;
    await p.remove('api_url'); // eski versiyalardagi qo'lda kiritilgan manzil
    token = p.getString('token');
  }

  Future<void> setToken(String? t) async {
    if (t != token) _memo.clear();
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
    // Webda: server avval bir vaqtdagi so'rovlarda chala fayl berib yuborgan bo'lishi mumkin edi va brauzer uni
    // 30 kunga saqlab qo'ygan — yangi manzil bilan o'sha eski kesh chetlab o'tiladi
    if (kIsWeb && path.startsWith('/media/') && !path.contains('?')) return '$baseUrl$path?v=2';
    return '$baseUrl$path';
  }

  /// "Kirilgan qurilmalar" ro'yxati uchun: "Android - mrgram 8.9.4" / "Web".
  /// Faqat ASCII: Android'da (dart:io) sarlavhada boshqa belgi bo'lsa, so'rov umuman yuborilmaydi.
  static String get deviceLabel => _device;
  static final String _device = () {
    const v = String.fromEnvironment('APP_VERSION');
    final os = kIsWeb
        ? 'Web'
        : switch (defaultTargetPlatform) {
            TargetPlatform.android => 'Android',
            TargetPlatform.iOS => 'iOS',
            TargetPlatform.windows => 'Windows',
            TargetPlatform.macOS => 'Mac',
            _ => 'Linux',
          };
    return asciiHeader(v.isEmpty ? os : '$os - mrgram $v');
  }();

  /// HTTP sarlavha qiymati: faqat ko'rinadigan ASCII belgilar qoladi
  static String asciiHeader(String v) => v.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();

  Map<String, String> get _headers => {'Content-Type': 'application/json', 'X-Mrgram-Device': _device, if (token != null) 'Authorization': 'Bearer $token'};

  Future<Map<String, dynamic>> _handle(http.Response r) async {
    Map<String, dynamic> data;
    try {
      final body = r.body;
      // katta javob (lenta, reels) fon oqimida o'qiladi — ekran qotmasin
      data = body.isEmpty
          ? <String, dynamic>{}
          : body.length > 60000
          ? await compute(_decodeJson, body)
          : jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException(r.statusCode, 'bad_response');
    }
    if (r.statusCode >= 400) {
      if (r.statusCode == 401 && token != null) onUnauthorized?.call();
      throw ApiException(r.statusCode, (data['error'] ?? 'error').toString());
    }
    return data;
  }

  /// Boshqa akkaunt tokeni bilan so'rov (barcha akkauntlardan chiqish, boshqa akkauntlarga push yoqish).
  /// Javob: server qabul qildimi.
  Future<bool> postWithToken(String path, String t, [Map<String, dynamic>? body]) async {
    try {
      final r = await http
          .post(
            _uri(path),
            headers: {'Content-Type': 'application/json', 'X-Mrgram-Device': _device, 'Authorization': 'Bearer $t'},
            body: body == null ? null : jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
      return r.statusCode >= 200 && r.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final u = Uri.parse('$baseUrl/api$path');
    if (query == null || query.isEmpty) return u;
    return u.replace(
      queryParameters: {
        ...u.queryParameters,
        for (final e in query.entries)
          if (e.value != null) e.key: '${e.value}',
      },
    );
  }

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() fn, {bool retry = false}) async {
    try {
      final r = await fn().timeout(const Duration(seconds: 30));
      final data = await _handle(r);
      lastNetError = null;
      return data;
    } on ApiException {
      rethrow;
    } catch (e) {
      // o'qish so'rovlari (GET) mobil internet bir zum uzilganda bir marta qayta yuboriladi
      if (retry && e is! TimeoutException) {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        return _send(fn);
      }
      throw _netError(e);
    }
  }

  Future<Map<String, dynamic>> get(String path, [Map<String, dynamic>? query]) async {
    final uri = _uri(path, query);
    final r = await _send(() => _client.get(uri, headers: _headers), retry: true);
    final key = uri.toString();
    _memo
      ..remove(key)
      ..[key] = r;
    if (_memo.length > 80) _memo.remove(_memo.keys.first);
    return r;
  }

  /// Oxirgi GET javoblari: ekran qayta ochilganda internetni kutmasdan darhol ko'rsatiladi, so'ng yangilanadi
  final Map<String, Map<String, dynamic>> _memo = {};

  /// Shu so'rovning oxirgi javobi (bo'lsa)
  Map<String, dynamic>? peek(String path, [Map<String, dynamic>? query]) => _memo[_uri(path, query).toString()];
  Future<Map<String, dynamic>> post(String path, [Object? body]) => _send(() => _client.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));
  Future<Map<String, dynamic>> patch(String path, [Object? body]) => _send(() => _client.patch(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));
  Future<Map<String, dynamic>> delete(String path, [Object? body]) => _send(() => _client.delete(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  /// Himoyalangan faylni (masalan, tasdiqlash hujjati) token bilan yuklab olish
  Future<Uint8List> getBytes(String path) async {
    try {
      final r = await _client.get(_uri(path), headers: _headers).timeout(const Duration(minutes: 3));
      if (r.statusCode != 200) throw ApiException(r.statusCode, r.statusCode == 404 ? 'not_found' : 'error');
      return r.bodyBytes;
    } on ApiException {
      rethrow;
    } catch (e) {
      throw _netError(e);
    }
  }

  /// Token sarlavhasi (video pleyer kabi o'zi yuklaydigan vidjetlar uchun)
  Map<String, String> get authHeaders => {if (token != null) 'Authorization': 'Bearer $token'};

  /// Faylni serverga yuklaydi: {url, kind}
  Future<Map<String, dynamic>> upload(Uint8List bytes, String mime, {String path = '/media'}) async {
    try {
      final r = await _client
          .post(_uri(path), headers: {'Content-Type': mime, if (token != null) 'Authorization': 'Bearer $token'}, body: bytes)
          .timeout(const Duration(minutes: 5));
      return await _handle(r);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw _netError(e);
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

Map<String, dynamic> _decodeJson(String body) => jsonDecode(body) as Map<String, dynamic>;
