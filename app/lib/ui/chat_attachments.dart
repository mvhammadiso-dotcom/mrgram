import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/i18n.dart';
import '../core/models.dart';
import 'glass.dart';

/// Chatda yuboriladigan fayl hajmi chegarasi
const kMaxChatFileMb = 100;

/// Hujjat MIME turi (server shu ro'yxatdagilarni qabul qiladi, qolgani — application/octet-stream)
String docMime(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'pdf' => 'application/pdf',
    'zip' => 'application/zip',
    'rar' => 'application/vnd.rar',
    '7z' => 'application/x-7z-compressed',
    'doc' => 'application/msword',
    'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt' => 'application/vnd.ms-powerpoint',
    'pptx' => 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'txt' => 'text/plain',
    'csv' => 'text/csv',
    'apk' => 'application/vnd.android.package-archive',
    _ => 'application/octet-stream',
  };
}

String fmtBytes(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(b < 10 * 1024 ? 1 : 0)} KB';
  if (b < 1024 * 1024 * 1024) return '${(b / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(b / 1024 / 1024 / 1024).toStringAsFixed(1)} GB';
}

IconData fileIcon(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'pdf' => Icons.picture_as_pdf_rounded,
    'doc' || 'docx' || 'txt' => Icons.description_rounded,
    'xls' || 'xlsx' || 'csv' => Icons.table_chart_rounded,
    'ppt' || 'pptx' => Icons.slideshow_rounded,
    'zip' || 'rar' || '7z' => Icons.folder_zip_rounded,
    'apk' => Icons.android_rounded,
    _ => Icons.insert_drive_file_rounded,
  };
}

/// Fayl tanlab serverga yuklash. Natija: {url, name, size} yoki null (bekor qilindi).
Future<Json?> pickAndUploadFile(BuildContext context) async {
  final f = await FilePicker.pickFile();
  if (f == null) return null;
  final size = await f.length() ?? 0;
  if (size > kMaxChatFileMb * 1024 * 1024) {
    if (context.mounted) toast(context, context.t('file_too_big', {'n': '$kMaxChatFileMb'}));
    return null;
  }
  final bytes = await f.xFile.readAsBytes();
  final up = await Api.instance.upload(bytes, docMime(f.name));
  return {'url': up['url'], 'name': f.name, 'size': bytes.length};
}

/// Joriy joylashuv (ruxsat so'raladi). Xato bo'lsa — foydalanuvchiga xabar, null.
Future<Position?> currentPosition(BuildContext context) async {
  try {
    if (!kIsWeb && !await Geolocator.isLocationServiceEnabled()) {
      if (context.mounted) toast(context, context.t('location_off'));
      if (!kIsWeb) await Geolocator.openLocationSettings();
      return null;
    }
    var p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) p = await Geolocator.requestPermission();
    if (p == LocationPermission.denied || p == LocationPermission.deniedForever) {
      if (context.mounted) toast(context, context.t('location_denied'));
      if (p == LocationPermission.deniedForever && !kIsWeb) await Geolocator.openAppSettings();
      return null;
    }
    return await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
    );
  } catch (_) {
    if (context.mounted) toast(context, context.t('location_failed'));
    return null;
  }
}

/// Xaritada ochish: Android'da o'rnatilgan xarita ilovasini tanlash oynasi, boshqa joyda — brauzer
Future<void> openMap(double lat, double lng) async {
  if (!kIsWeb && Platform.isAndroid) {
    final geo = Uri.parse('geo:$lat,$lng?q=$lat,$lng');
    if (await launchUrl(geo, mode: LaunchMode.externalApplication)) return;
  }
  await launchUrl(Uri.parse('https://www.google.com/maps/search/?api=1&query=$lat,$lng'), mode: LaunchMode.externalApplication);
}

/// Chatdagi fayl: bosilsa yuklab olinadi va telefondagi mos ilovada ochiladi
class FileBubble extends StatefulWidget {
  const FileBubble({super.key, required this.url, required this.name, required this.size, required this.mine, required this.maxWidth});
  final String url;
  final String name;
  final int size;
  final bool mine;
  final double maxWidth;
  @override
  State<FileBubble> createState() => _FileBubbleState();
}

class _FileBubbleState extends State<FileBubble> {
  double? _progress;

  Future<void> _open() async {
    final url = Api.instance.media(widget.url);
    if (kIsWeb) {
      await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      return;
    }
    if (_progress != null) return;
    try {
      final dir = Directory('${(await getApplicationDocumentsDirectory()).path}/files');
      await dir.create(recursive: true);
      // bir xil nomli turli fayllar aralashmasin: server nomining boshidan prefiks
      final key = widget.url.split('/').last.split('.').first;
      final safe = widget.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final file = File('${dir.path}/${key.substring(0, math.min(8, key.length))}_$safe');
      if (!await file.exists() || await file.length() == 0) {
        setState(() => _progress = 0);
        final res = await http.Client().send(http.Request('GET', Uri.parse(url)));
        if (res.statusCode != 200) throw HttpException('${res.statusCode}');
        final total = res.contentLength ?? widget.size;
        final tmp = File('${file.path}.part');
        final sink = tmp.openWrite();
        var got = 0;
        await for (final chunk in res.stream) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0 && mounted) setState(() => _progress = got / total);
        }
        await sink.close();
        await tmp.rename(file.path);
      }
      if (mounted) setState(() => _progress = null);
      final r = await OpenFilex.open(file.path, type: docMime(widget.name));
      if (r.type != ResultType.done && mounted) toast(context, context.t('no_app_to_open'));
    } catch (_) {
      if (mounted) {
        setState(() => _progress = null);
        toast(context, context.t('error'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final ext = widget.name.contains('.') ? widget.name.split('.').last.toUpperCase() : 'FILE';
    return GestureDetector(
      onTap: _open,
      child: Glass(
        radius: 20,
        padding: const EdgeInsets.fromLTRB(10, 10, 14, 10),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF)]),
                ),
                child: _progress == null
                    ? Icon(fileIcon(widget.name), color: Colors.white, size: 22)
                    : Padding(
                        padding: const EdgeInsets.all(10),
                        child: CircularProgressIndicator(value: _progress == 0 ? null : _progress, strokeWidth: 2.4, color: Colors.white),
                      ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _progress != null && _progress! > 0 ? '${(_progress! * 100).round()}% · ${fmtBytes(widget.size)}' : '${fmtBytes(widget.size)} · $ext',
                      style: TextStyle(color: context.fgMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Chatdagi joylashuv: chizilgan xarita uslubidagi kartochka, bosilsa xarita ilovasida ochiladi
class LocationBubble extends StatelessWidget {
  const LocationBubble({super.key, required this.lat, required this.lng, this.label = '', required this.width});
  final double lat;
  final double lng;
  final String label;
  final double width;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => openMap(lat, lng),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: SizedBox(
          width: width,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: width * 0.56,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      painter: _MapPainter(seed: (lat * 1000).round() ^ (lng * 1000).round(), dark: context.isDark),
                    ),
                    const Center(child: _Pin()),
                  ],
                ),
              ),
              Container(
                color: context.isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7),
                padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
                child: Row(
                  children: [
                    Icon(Icons.place_rounded, size: 18, color: context.fg),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label.isNotEmpty ? label : context.t('location'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: context.fg, fontWeight: FontWeight.w700, fontSize: 14),
                          ),
                          Text('${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}', style: TextStyle(color: context.fgMuted, fontSize: 11.5)),
                        ],
                      ),
                    ),
                    Icon(Icons.open_in_new_rounded, size: 16, color: context.fgMuted),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin();
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(colors: [Color(0xFF00E5B0), Color(0xFF3A63FF), Color(0xFF8A3DFF)]),
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 10, offset: Offset(0, 3))],
        ),
      ),
      Container(width: 3, height: 10, color: Colors.white),
      const SizedBox(height: 18),
    ],
  );
}

/// Xarita uslubidagi fon: koordinatadan kelib chiqqan "ko'chalar" (har joylashuvda boshqacha, lekin barqaror)
class _MapPainter extends CustomPainter {
  _MapPainter({required this.seed, required this.dark});
  final int seed;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(seed);
    canvas.drawRect(Offset.zero & size, Paint()..color = dark ? const Color(0xFF15181E) : const Color(0xFFE9EEF3));
    // bog'lar va suv
    for (var i = 0; i < 3; i++) {
      final c = Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height);
      final r = 18 + rnd.nextDouble() * 40;
      canvas.drawCircle(c, r, Paint()..color = (i == 0 ? const Color(0xFF00B8FF) : const Color(0xFF00E5B0)).withValues(alpha: dark ? 0.16 : 0.22));
    }
    final minor = Paint()
      ..color = dark ? Colors.white.withValues(alpha: 0.07) : Colors.white
      ..strokeWidth = 5;
    final major = Paint()
      ..color = dark ? Colors.white.withValues(alpha: 0.13) : Colors.white
      ..strokeWidth = 10;
    for (var i = 0; i < 7; i++) {
      final x = rnd.nextDouble() * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x + (rnd.nextDouble() - 0.5) * 60, size.height), i < 2 ? major : minor);
      final y = rnd.nextDouble() * size.height;
      canvas.drawLine(Offset(0, y), Offset(size.width, y + (rnd.nextDouble() - 0.5) * 40), i < 2 ? major : minor);
    }
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.seed != seed || old.dark != dark;
}
