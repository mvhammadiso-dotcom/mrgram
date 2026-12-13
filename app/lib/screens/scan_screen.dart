import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart' show openAppSettings;
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/app_state.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../core/notifier.dart';
import '../ui/glass.dart';
import '../ui/liquid_glass.dart';
import 'qr_screen.dart';

/// QR skanerni ochish. mrgram havolasi topilsa — o'sha profil/post ilova ichida ochiladi.
Future<void> openQrScanner(BuildContext context, {bool fromQr = false}) async {
  // butun ekranda (pastki menyu kamera ustida turmaydi)
  final payload = await Navigator.of(context, rootNavigator: true).push<String>(MaterialPageRoute(builder: (_) => QrScanScreen(fromQr: fromQr)));
  if (payload != null) Notifier.deliverTap(payload);
}

class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key, this.fromQr = false});

  /// QR kod ekranidan ochilgan: "Mening QR kodim" shunchaki orqaga qaytaradi
  final bool fromQr;
  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> with SingleTickerProviderStateMixin {
  // kamera sahifa ochilib bo'lgach yoqiladi; kadrlar sekundiga ~4 marta tekshiriladi (protsessor qiynalmaydi)
  final _ctl = MobileScannerController(formats: const [BarcodeFormat.qrCode], detectionSpeed: DetectionSpeed.normal, detectionTimeoutMs: 250, autoStart: false);
  late final _line = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900))..repeat(reverse: true);

  /// bitta natija ustida ishlanayotganda yangi skanerlar e'tiborsiz qoldiriladi
  bool _busy = false;
  Animation<double>? _route;

  @override
  void initState() {
    super.initState();
    // sahifa ochilish animatsiyasi va kamera ishga tushishi bir vaqtga to'g'ri kelmasin (telefon qotmasin)
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final a = ModalRoute.of(context)?.animation;
      if (a == null || a.isCompleted) {
        _start();
      } else {
        _route = a..addStatusListener(_onRoute);
      }
    });
  }

  void _onRoute(AnimationStatus st) {
    if (st != AnimationStatus.completed) return;
    _route?.removeStatusListener(_onRoute);
    _route = null;
    _start();
  }

  Future<void> _start() async {
    if (!mounted) return;
    try {
      await _ctl.start();
    } catch (_) {
      // xato errorBuilder orqali ko'rsatiladi
    }
  }

  @override
  void dispose() {
    _route?.removeStatusListener(_onRoute);
    _line.dispose();
    _ctl.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture c) {
    if (_busy) return;
    for (final b in c.barcodes) {
      final raw = b.rawValue;
      if (raw != null && raw.trim().isNotEmpty) {
        _handle(raw.trim());
        return;
      }
    }
  }

  bool _isOurs(Uri u) {
    final own = Uri.tryParse(Api.instance.baseUrl)?.host;
    return u.host == 'mrgram.onrender.com' || (own != null && own.isNotEmpty && u.host == own);
  }

  Future<void> _handle(String raw) async {
    _busy = true;
    HapticFeedback.mediumImpact();
    final u = Uri.tryParse(raw);
    final payload = u != null && (u.scheme == 'https' || u.scheme == 'http') && _isOurs(u) ? linkPayload(u) : null;
    if (payload != null) {
      Navigator.pop(context, payload);
      return;
    }
    // begona QR: matn yoki boshqa sayt havolasi — foydalanuvchi o'zi tanlaydi
    final web = u != null && (u.scheme == 'https' || u.scheme == 'http') && u.host.isNotEmpty;
    await showGlassSheet<void>(
      context,
      (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                ctx.t(web ? 'qr_found_link' : 'qr_found_text'),
                textAlign: TextAlign.center,
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: ctx.fg),
              ),
              const SizedBox(height: 10),
              SelectableText(
                raw,
                textAlign: TextAlign.center,
                maxLines: 6,
                style: TextStyle(color: ctx.fgMuted, fontSize: 13.5),
              ),
              const SizedBox(height: 14),
              if (web) ...[
                GlassButton(
                  label: ctx.t('open_in_browser'),
                  icon: Icons.open_in_new_rounded,
                  onTap: () {
                    Navigator.pop(ctx);
                    launchUrl(u, mode: LaunchMode.externalApplication);
                  },
                ),
                const SizedBox(height: 8),
              ],
              GlassButton(
                label: ctx.t('copy'),
                icon: Icons.copy_rounded,
                primary: !web,
                onTap: () {
                  Clipboard.setData(ClipboardData(text: raw));
                  Navigator.pop(ctx);
                  toast(context, context.t('copied'));
                },
              ),
            ],
          ),
        ),
      ),
    );
    // biroz kutib, keyingi skanerlashga ruxsat
    await Future<void>.delayed(const Duration(milliseconds: 600));
    _busy = false;
  }

  Future<void> _fromGallery() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x == null || !mounted) return;
    try {
      final r = await _ctl.analyzeImage(x.path);
      final raw = r?.barcodes.map((b) => b.rawValue).whereType<String>().firstWhere((s) => s.trim().isNotEmpty, orElse: () => '');
      if (!mounted) return;
      if (raw == null || raw.isEmpty) {
        toast(context, context.t('qr_not_found'));
      } else {
        _handle(raw.trim());
      }
    } catch (_) {
      if (mounted) toast(context, context.t('qr_not_found'));
    }
  }

  Widget _error(BuildContext context, MobileScannerException e) {
    final denied = e.errorCode == MobileScannerErrorCode.permissionDenied;
    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.no_photography_outlined, color: Colors.white, size: 48),
              const SizedBox(height: 12),
              Text(
                context.t(denied ? 'camera_denied' : 'camera_error'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
              ),
              if (denied && !kIsWeb) ...[const SizedBox(height: 16), GlassButton(label: context.t('open_settings'), expand: false, onTap: openAppSettings)],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = AppScope.read(context).me;
    // kamera ustidagi shisha orqa fonni o'qimaydi (aks holda har kadrda qayta hisoblanadi)
    return PlainGlassScope(
      child: Theme(
        data: buildTheme(Brightness.dark),
        child: Scaffold(
          backgroundColor: Colors.black,
          extendBodyBehindAppBar: true,
          appBar: GlassTopBar(
            title: context.t('scan'),
            actions: [
              ValueListenableBuilder<MobileScannerState>(
                valueListenable: _ctl,
                builder: (_, st, _) => st.torchState == TorchState.unavailable
                    ? const SizedBox.shrink()
                    : GlassIconButton(
                        icon: st.torchState == TorchState.on ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                        size: 23,
                        onTap: () => _ctl.toggleTorch(),
                      ),
              ),
            ],
          ),
          body: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: MobileScanner(controller: _ctl, onDetect: _onDetect, errorBuilder: _error),
              ),
              IgnorePointer(
                child: RepaintBoundary(child: CustomPaint(painter: _ScanOverlay(_line))),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.of(context).padding.bottom + 28,
                child: Column(
                  children: [
                    Text(
                      context.t('scan_hint'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!kIsWeb) _action(Icons.photo_library_outlined, context.t('from_gallery'), _fromGallery),
                        if (me != null)
                          _action(
                            Icons.qr_code_2_rounded,
                            context.t('my_qr'),
                            () => widget.fromQr
                                ? Navigator.pop(context)
                                : Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileQrScreen(user: me, fromScanner: true))),
                          ),
                      ],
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

  Widget _action(IconData icon, String label, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14),
    child: GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: LiquidPress(
        child: SizedBox(
          width: 84,
          child: Column(
            children: [
              const SizedBox(height: 2),
              MediaGlass(
                circle: true,
                padding: const EdgeInsets.all(15),
                child: Icon(icon, size: 24, color: Colors.white),
              ),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  shadows: [Shadow(color: Color(0x99000000), offset: Offset(0, 1))],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Qorong'i fon, o'rtada shaffof oyna, burchaklar va yurib turuvchi "aurora" chiziq
class _ScanOverlay extends CustomPainter {
  _ScanOverlay(this.anim) : super(repaint: anim);
  final Animation<double> anim;

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.value;
    final side = (size.shortestSide * 0.68).clamp(200.0, 300.0);
    final center = Offset(size.width / 2, size.height * 0.44);
    final rect = Rect.fromCenter(center: center, width: side, height: side);
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(28));
    final scrim = Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), Path()..addRRect(rr));
    canvas.drawPath(scrim, Paint()..color = const Color(0x99000000));

    // burchaklar
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    const len = 34.0, r = 28.0;
    final l = rect.left, tp = rect.top, rg = rect.right, b = rect.bottom;
    canvas.drawPath(
      Path()
        ..moveTo(l, tp + len)
        ..lineTo(l, tp + r)
        ..arcToPoint(Offset(l + r, tp), radius: const Radius.circular(r))
        ..lineTo(l + len, tp),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(rg - len, tp)
        ..lineTo(rg - r, tp)
        ..arcToPoint(Offset(rg, tp + r), radius: const Radius.circular(r))
        ..lineTo(rg, tp + len),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(rg, b - len)
        ..lineTo(rg, b - r)
        ..arcToPoint(Offset(rg - r, b), radius: const Radius.circular(r))
        ..lineTo(rg - len, b),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(l + len, b)
        ..lineTo(l + r, b)
        ..arcToPoint(Offset(l, b - r), radius: const Radius.circular(r))
        ..lineTo(l, b - len),
      p,
    );

    // yuradigan chiziq
    final y = rect.top + 18 + (rect.height - 36) * Curves.easeInOut.transform(t);
    final line = Rect.fromLTWH(rect.left + 18, y - 1.5, rect.width - 36, 3);
    canvas.drawRRect(
      RRect.fromRectAndRadius(line, const Radius.circular(2)),
      Paint()
        ..shader = const LinearGradient(colors: [Color(0x0000E5B0), Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF8A3DFF), Color(0x008A3DFF)])
            .createShader(line),
    );
    canvas.drawRect(
      Rect.fromLTWH(line.left, y - 14, line.width, 14),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [const Color(0x0000B8FF), const Color(0xFF00B8FF).withValues(alpha: 0.18)],
        ).createShader(Rect.fromLTWH(line.left, y - 14, line.width, 14)),
    );
  }

  @override
  bool shouldRepaint(_ScanOverlay old) => old.anim != anim;
}
