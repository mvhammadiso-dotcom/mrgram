import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../core/i18n.dart';
import '../core/links.dart';
import '../core/models.dart';
import '../ui/glass.dart';
import 'scan_screen.dart';

/// Profil QR kodi: telefon kamerasi bilan skanerlansa — profil ochiladi (ilova bo'lsa ilovada)
class ProfileQrScreen extends StatefulWidget {
  const ProfileQrScreen({super.key, required this.user, this.fromScanner = false});
  final User user;

  /// skanerdan ochilgan: "Skanerlash" shunchaki orqaga (skanerga) qaytaradi
  final bool fromScanner;
  @override
  State<ProfileQrScreen> createState() => _ProfileQrScreenState();
}

class _ProfileQrScreenState extends State<ProfileQrScreen> with SingleTickerProviderStateMixin {
  final _card = GlobalKey();
  late final _spin = AnimationController(vsync: this, duration: const Duration(seconds: 16))..repeat();

  /// fonni bosish — ranglar almashadi (aurora / oq-qora)
  int _palette = 0;
  static const _palettes = [
    [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF)],
    [Color(0xFF0A0A0A), Color(0xFF3A3A3C), Color(0xFF0A0A0A), Color(0xFF636366)],
  ];

  String get _link => profileLink(widget.user.username);

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  Future<Uint8List?> _png() async {
    final b = _card.currentContext?.findRenderObject();
    if (b is! RenderRepaintBoundary) return null;
    final img = await b.toImage(pixelRatio: 3);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  Future<void> _share() async {
    try {
      final bytes = await _png();
      if (bytes == null) return;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: 'image/png', name: 'mrgram-${widget.user.username}.png')],
          text: _link,
          subject: 'mrgram',
        ),
      );
    } catch (_) {
      await SharePlus.instance.share(ShareParams(text: _link, subject: 'mrgram'));
    }
  }

  Future<void> _save() async {
    try {
      final perm = await PhotoManager.requestPermissionExtend();
      if (!perm.hasAccess) throw Exception();
      final bytes = await _png();
      if (bytes == null) throw Exception();
      await PhotoManager.editor.saveImage(bytes, filename: 'mrgram-qr-${widget.user.username}.png');
      if (mounted) toast(context, context.t('saved_to_gallery'));
    } catch (_) {
      if (mounted) toast(context, context.t('error'));
    }
  }

  void _copy() {
    Clipboard.setData(ClipboardData(text: _link));
    toast(context, context.t('link_copied'));
  }

  @override
  Widget build(BuildContext context) {
    final colors = _palettes[_palette];
    final u = widget.user;
    return Theme(
      data: buildTheme(Brightness.dark),
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        appBar: GlassTopBar(title: context.t('qr_code')),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _palette = (_palette + 1) % _palettes.length);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // sekin aylanadigan rangli fon
              AnimatedBuilder(
                animation: _spin,
                builder: (_, _) => DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: SweepGradient(
                      center: const Alignment(0, -0.2),
                      transform: GradientRotation(_spin.value * 2 * math.pi),
                      colors: [...colors, colors.first],
                    ),
                  ),
                ),
              ),
              const DecoratedBox(decoration: BoxDecoration(color: Color(0x33000000))),
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(28, 70, 28, 24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RepaintBoundary(
                          key: _card,
                          child: _QrCard(user: u, link: _link, colors: colors),
                        ),
                        const SizedBox(height: 26),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _action(Icons.ios_share_rounded, context.t('share'), _share),
                            _action(Icons.link_rounded, context.t('link'), _copy),
                            if (!kIsWeb) _action(Icons.download_rounded, context.t('save'), _save),
                            if (!kIsWeb)
                              _action(
                                Icons.qr_code_scanner_rounded,
                                context.t('scan'),
                                () => widget.fromScanner ? Navigator.pop(context) : openQrScanner(context, fromQr: true),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text(
                          context.t('qr_hint'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.35),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 10),
    child: SizedBox(
      width: 76,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: LiquidPress(
          child: Column(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.2),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.45), width: 1),
                  boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 14, offset: Offset(0, 5))],
                ),
                child: Icon(icon, size: 24, color: Colors.white),
              ),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _QrCard extends StatelessWidget {
  const _QrCard({required this.user, required this.link, required this.colors});
  final User user;
  final String link;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    const qrSize = 230.0;
    final ink = Color.lerp(colors[2], Colors.black, 0.35)!;
    return Container(
      width: 290,
      padding: const EdgeInsets.fromLTRB(26, 28, 26, 22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(30),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 30, offset: Offset(0, 12))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              QrImageView(
                data: link,
                size: qrSize,
                padding: EdgeInsets.zero,
                backgroundColor: Colors.white,
                // markazdagi avatar ostidagi qism ham o'qilishi uchun — eng yuqori xato tuzatish darajasi
                errorCorrectionLevel: QrErrorCorrectLevel.H,
                eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.circle, color: ink),
                dataModuleStyle: QrDataModuleStyle(dataModuleShape: QrDataModuleShape.circle, color: ink),
              ),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                child: Avatar(user: user, size: 52, ring: 'none'),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: ShaderMask(
                  blendMode: BlendMode.srcIn,
                  shaderCallback: (r) => LinearGradient(colors: [colors[0], colors[2], colors[3]]).createShader(r),
                  child: Text(
                    '@${user.username}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.3),
                  ),
                ),
              ),
              if (user.verified) const VerifiedBadge(size: 20),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            'mrgram',
            style: TextStyle(color: Color(0xFF8E8E93), fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 1.2),
          ),
        ],
      ),
    );
  }
}
