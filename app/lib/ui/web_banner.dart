import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import '../core/i18n.dart';

const _aurora = [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF)];

/// Web versiyada eng tepada doim turadigan tasma: "Android uçun ilovani yuklab oling!".
/// Tugma serverdagi `/api/app/download` orqali har doim eng so'nggi APK'ni yuklaydi,
/// yonida eng so'nggi versiya raqami ko'rinadi. Yangi web joylansa, ochiq sahifa
/// buni sezadi: fondan qaytganda o'zi yangilanadi, aks holda "Yangilaş" tugmasi chiqadi.
/// Android/iOS ilovada hech narsa qo'shmaydi.
class WebAppBanner extends StatefulWidget {
  const WebAppBanner({super.key, required this.child});
  final Widget child;

  static const double height = 50;

  @override
  State<WebAppBanner> createState() => _WebAppBannerState();
}

class _WebAppBannerState extends State<WebAppBanner> {
  String? _version;
  String? _webV; // sahifa ochilgandagi web nusxa belgisi
  String? _newWebV; // serverda turgan yangiroq nusxa
  Timer? _timer;
  AppLifecycleListener? _life;
  DateTime? _hiddenAt;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) return;
    _check();
    _timer = Timer.periodic(const Duration(minutes: 3), (_) => _check());
    _life = AppLifecycleListener(
      onHide: () => _hiddenAt ??= DateTime.now(),
      onShow: () {
        final away = _hiddenAt == null ? Duration.zero : DateTime.now().difference(_hiddenAt!);
        _hiddenAt = null;
        // sahifa fonda turgan bo'lsa, qaytganda yangi nusxa bo'lsa darhol yuklanadi
        _check(reloadIfNew: away > const Duration(seconds: 15));
      },
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _life?.dispose();
    super.dispose();
  }

  Future<void> _check({bool reloadIfNew = false}) async {
    try {
      final r = await Api.instance.get('/app/latest');
      final v = r['version'];
      if (mounted && v is String && v.isNotEmpty && (r['build'] ?? 0) != 0 && v != _version) setState(() => _version = v);
    } catch (_) {}
    try {
      final r = await Api.instance.get('/app/web');
      final v = r['v'];
      if (v is! String || v.isEmpty) return;
      if (_webV == null) {
        _webV = v;
        return;
      }
      if (v == _webV) return;
      _newWebV = v;
      if (reloadIfNew) return _reload();
      if (mounted) setState(() {});
    } catch (_) {}
  }

  void _reload() {
    // boshqa manzil (?v=...) — brauzer sahifani to'liq qayta yuklaydi va yangi fayllarni oladi
    final u = Uri.base.removeFragment().replace(queryParameters: {...Uri.base.queryParameters, 'v': _newWebV ?? '${DateTime.now().millisecondsSinceEpoch}'});
    launchUrl(u, webOnlyWindowName: '_self');
  }

  void _download() {
    // javob "attachment" — sahifa joyida qoladi, faqat yuklab olish boshlanadi
    launchUrl(Uri.parse(Api.instance.media('/api/app/download')), webOnlyWindowName: '_self');
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return widget.child;
    final mq = MediaQuery.of(context);
    final top = mq.padding.top;
    final h = top + WebAppBanner.height;
    final inner = mq.copyWith(
      size: Size(mq.size.width, (mq.size.height - h).clamp(0, double.infinity)),
      padding: mq.padding.copyWith(top: 0),
      viewPadding: mq.viewPadding.copyWith(top: 0),
    );
    return Column(
      children: [
        // fokus tizimiga kirmaydi: aks holda sahifa fokus olganda Flutter hali joylashtirilmagan
        // elementlarni o'lçab xato beradi (RenderBox was not laid out)
        SizedBox(
          height: h,
          child: ExcludeFocus(child: _bar(context, top)),
        ),
        Expanded(
          child: MediaQuery(data: inner, child: widget.child),
        ),
      ],
    );
  }

  Widget _bar(BuildContext context, double top) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? Colors.white : Colors.black;
    final narrow = MediaQuery.sizeOf(context).width < 380;
    return Material(
      color: dark ? const Color(0xFF0A0A0C) : const Color(0xFFF6F6F8),
      child: InkWell(
        onTap: _download,
        child: Container(
          padding: EdgeInsets.fromLTRB(12, top, 10, 0),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: fg.withValues(alpha: 0.08), width: 0.6)),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: _aurora),
                ),
                child: const Icon(Icons.android_rounded, color: Colors.white, size: 21),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.t('get_android_app'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg, fontSize: 13.5, fontWeight: FontWeight.w700, height: 1.15),
                    ),
                    if (_version != null)
                      Text(
                        context.t('android_app_latest', {'v': _version!}),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: fg.withValues(alpha: 0.55), fontSize: 11.5, height: 1.25),
                      ),
                  ],
                ),
              ),
              if (_newWebV != null) ...[
                _pill(icon: Icons.refresh_rounded, label: narrow ? null : context.t('web_refresh'), onTap: _reload, fg: fg, filled: false),
                const SizedBox(width: 6),
              ],
              _pill(icon: Icons.download_rounded, label: narrow && _newWebV != null ? null : context.t('download'), onTap: _download, fg: fg, filled: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill({required IconData icon, String? label, required VoidCallback onTap, required Color fg, required bool filled}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 32,
        padding: EdgeInsets.symmetric(horizontal: label == null ? 8 : 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: filled ? const LinearGradient(colors: [Color(0xFF00B8FF), Color(0xFF3A63FF)]) : null,
          border: filled ? null : Border.all(color: fg.withValues(alpha: 0.25), width: 0.8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: filled ? Colors.white : fg),
            if (label != null) ...[
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(color: filled ? Colors.white : fg, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
