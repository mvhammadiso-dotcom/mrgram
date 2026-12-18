import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:video_player/video_player.dart';

import 'api.dart';

/// Videolar diskda saqlanadi: bir marta yuklangan video qayta yuklanmaydi.
/// Reels va story'larning keyingi 3 tasi navbat bilan oldindan yuklab qo'yiladi (ko'proq — server trafigini
/// keraksiz sarflaydi: foydalanuvchi ko'pincha hammasini ko'rmaydi).
class MediaCache {
  MediaCache._();
  static final MediaCache instance = MediaCache._();

  static final CacheManager _videos = CacheManager(Config('mrgram_videos', stalePeriod: const Duration(days: 4), maxNrOfCacheObjects: 160));

  /// shu sessiyada topilgan/yuklangan fayllar (sinxron olish uchun)
  final Map<String, File> _ready = {};
  final Map<String, Future<File?>> _jobs = {};

  /// oldindan yuklash navbati: yaqinroq turgani birinchi
  List<String> _queue = [];
  int _running = 0;
  static const _parallel = 2;

  String _abs(String url) => Api.instance.media(url);

  /// Diskdagi fayl (bor bo'lsa, darhol)
  File? fileNow(String url) {
    if (kIsWeb) return null;
    final u = _abs(url);
    final f = _ready[u];
    // kesh tozalanganda fayl o'chgan bo'lishi mumkin
    if (f != null && !f.existsSync()) {
      _ready.remove(u);
      return null;
    }
    return f;
  }

  Future<File?> _cached(String u) async {
    final f = _ready[u];
    if (f != null && await f.exists()) return f;
    try {
      final info = await _videos.getFileFromCache(u);
      if (info != null && await info.file.exists()) {
        _ready[u] = info.file;
        return info.file;
      }
    } catch (_) {}
    return null;
  }

  /// Pleyer: video diskda bo'lsa — fayldan (darhol, internetsiz), aks holda oqim bilan ochiladi.
  /// Oqim bilan ochilgan videoni fonda alohida yana yuklamaymiz — trafik ikki barobar bo'lardi.
  Future<VideoPlayerController> controller(String url, {VideoPlayerOptions? options}) async {
    final u = _abs(url);
    if (!kIsWeb && u.isNotEmpty) {
      var f = await _cached(u);
      // oldindan yuklash aynan shu videoni hozir yuklayotgan bo'lsa — biroz kutamiz (ikki marta yuklanmasin)
      final job = _jobs[u];
      if (f == null && job != null) f = await job.timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (f != null) return VideoPlayerController.file(f, videoPlayerOptions: options);
    }
    return VideoPlayerController.networkUrl(Uri.parse(u), videoPlayerOptions: options);
  }

  /// Sinxron variant: diskda bo'lsa fayldan, aks holda tarmoqdan (va fonda saqlash)
  /// [save] false — faqat ko'rsatish (masalan, muqova o'rniga birinchi kadr), diskka yuklanmaydi.
  VideoPlayerController controllerNow(String url, {VideoPlayerOptions? options, bool save = true}) {
    final u = _abs(url);
    final f = fileNow(url);
    if (f != null) return VideoPlayerController.file(f, videoPlayerOptions: options);
    if (save && !kIsWeb && u.isNotEmpty) _enqueue([u], urgent: false);
    return VideoPlayerController.networkUrl(Uri.parse(u), videoPlayerOptions: options);
  }

  /// Videolarni oldindan yuklash (tartib — muhimlik). Oldingi navbat yangisi bilan almashadi.
  void preloadVideos(Iterable<String> urls) {
    if (kIsWeb) return;
    _enqueue([for (final x in urls) _abs(x)], urgent: true);
  }

  /// Rasmlarni oldindan yuklash (diskka; CachedNetworkImage shu keshni ishlatadi)
  void preloadImages(Iterable<String> urls) {
    for (final x in urls) {
      final u = _abs(x);
      if (u.isEmpty) continue;
      DefaultCacheManager().getSingleFile(u).ignore();
    }
  }

  void _enqueue(List<String> urls, {required bool urgent}) {
    final fresh = [
      for (final u in urls)
        if (u.isNotEmpty && !_ready.containsKey(u) && !_jobs.containsKey(u)) u,
    ];
    if (urgent) {
      // yangi tartib: avval so'ralganlar, keyin eski navbatdagilar
      _queue = [...fresh, ..._queue.where((u) => !fresh.contains(u))];
    } else {
      _queue = [..._queue.where((u) => !fresh.contains(u)), ...fresh];
    }
    // navbat cheksiz o'smasin
    if (_queue.length > 60) _queue = _queue.sublist(0, 60);
    _pump();
  }

  void _pump() {
    while (_running < _parallel && _queue.isNotEmpty) {
      final u = _queue.removeAt(0);
      if (_ready.containsKey(u) || _jobs.containsKey(u)) continue;
      _running++;
      _jobs[u] = _fetch(u).whenComplete(() {
        _jobs.remove(u);
        _running--;
        _pump();
      });
    }
  }

  Future<File?> _fetch(String u) async {
    final have = await _cached(u);
    if (have != null) return have;
    try {
      final info = await _videos.downloadFile(u);
      _ready[u] = info.file;
      return info.file;
    } catch (_) {
      return null;
    }
  }
}
