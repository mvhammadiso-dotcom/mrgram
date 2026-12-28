import 'dart:math' as math;

import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

/// Shisha kalit (hamma MROS ilovalarida bir xil).
/// O'chiq: xira kapsula, oq tutqich, qizil chiziq. Yoqiq: tiniq shisha, yashil chiziq va pastida shu'la.
/// [night]: kunduz/tun (sariq/binafsha).
class ShishaKalit extends StatefulWidget {
  const ShishaKalit({super.key, required this.value, this.onChanged, this.night = false});
  final bool value;
  final bool night;
  final ValueChanged<bool>? onChanged;

  @override
  State<ShishaKalit> createState() => _ShishaKalitState();
}

class _ShishaKalitState extends State<ShishaKalit> with SingleTickerProviderStateMixin {
  static final _spring = SpringDescription.withDampingRatio(mass: 1, stiffness: 340, ratio: .66);
  late final AnimationController _c = AnimationController.unbounded(vsync: this, value: widget.value ? 1 : 0);

  @override
  void didUpdateWidget(ShishaKalit old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _c.animateWith(SpringSimulation(_spring, _c.value, widget.value ? 1 : 0, _c.velocity));
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _tap() {
    HapticFeedback.selectionClick();
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) => Semantics(
    toggled: widget.value,
    enabled: widget.onChanged != null,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onChanged == null ? null : _tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: CustomPaint(
          size: const Size(62, 30),
          painter: _KalitPainter(_c, Theme.of(context).brightness == Brightness.dark, widget.night),
        ),
      ),
    ),
  );
}

/// Matnli qator va shisha kalit (SwitchListTile o'rnida): qatorning istalgan joyi bosiladi.
class KalitTile extends StatelessWidget {
  const KalitTile({super.key, required this.title, required this.value, required this.onChanged, this.secondary, this.contentPadding, this.night = false});
  final Widget title;
  final Widget? secondary;
  final EdgeInsetsGeometry? contentPadding;
  final bool value;
  final bool night;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: ListTile(
      leading: secondary,
      title: title,
      contentPadding: contentPadding,
      trailing: ShishaKalit(value: value, night: night, onChanged: onChanged),
      onTap: () => onChanged(!value),
    ),
  );
}

class _KalitPainter extends CustomPainter {
  _KalitPainter(this.pos, this.dark, this.night) : super(repaint: pos);
  final Animation<double> pos;
  final bool dark, night;

  static Color _c(int rgb, double a) => Color(0xFF000000 | rgb).withValues(alpha: a.clamp(0.0, 1.0));
  static const _w = 0xFFFFFF, _b = 0x000000;

  static Shader _v(double y0, double y1, List<Color> c, List<double> at) =>
      LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: c, stops: at).createShader(Rect.fromLTRB(0, y0, 1, y1));

  static RRect _pill(double l, double t, double r, double b) => RRect.fromLTRBR(l, t, r, b, Radius.circular((b - t) / 2));

  @override
  void paint(Canvas g, Size z) {
    final p = pos.value, k = p.clamp(0.0, 1.0), d = 1 - k;
    final w = z.width, h = z.height, cy = h / 2;
    final on = night ? 0x5856F5 : 0x00C408, off = night ? 0xFFAE00 : 0xFF261C;
    g.save();
    final sc = .92 + .08 * p;
    g.translate(w / 2, cy);
    g.scale(sc, sc);
    g.translate(-w / 2, -cy);
    final r = h * .39, gap = h * .11, kx = gap + r + (w - 2 * gap - 2 * r) * p;
    final bl = h * .29, br = w - h * .29, bt = cy - h * .215, bb = cy + h * .215;

    if (k > 0) {
      // pastdagi shu'la
      final a = (dark ? .62 : .5) * k;
      g.save();
      g.translate((bl + br) / 2, h * .86);
      g.scale((br - bl) * .62 / 100, h * .40 / 100);
      final q = Rect.fromCircle(center: Offset.zero, radius: 100);
      g.drawCircle(Offset.zero, 100, Paint()..shader = RadialGradient(colors: [_c(on, a), _c(on, a * .55), _c(on, 0)], stops: const [0, .45, 1]).createShader(q));
      g.restore();
    }
    if (d > 0) {
      // xira kapsula: ichkariga bosilgan
      g.drawRRect(_pill(0, 0, w, h), Paint()..color = _c(dark ? 0x26282E : 0xE5E6E9, d));
      final e = h * .05;
      g.drawRRect(
        _pill(e / 2, e / 2, w - e / 2, h - e / 2),
        _stroke(e)..shader = _v(0, h, [_c(_b, (dark ? .5 : .17) * d), _c(_b, 0), _c(_w, 0), _c(_w, (dark ? .16 : .95) * d)], const [0, .45, .6, 1]),
      );
    }
    if (k > 0) {
      // shisha kapsula
      g.drawRRect(
        _pill(0, 0, w, h),
        Paint()..shader = _v(0, h, [_c(_w, (dark ? .20 : .42) * k), _c(_w, (dark ? .06 : .12) * k), _c(_w, (dark ? .15 : .36) * k)], const [0, .5, 1]),
      );
      final e = h * .01;
      g.drawRRect(_pill(e, e, w - e, h - e), _stroke(h * .02)..color = _c(dark ? _w : 0x282E3C, (dark ? .22 : .20) * k));
    }
    // chiziq: tutqichning chapi yoqiq, o'ngi o'chiq rangda
    g.drawRRect(_pill(bl, bt, br, bb), Paint()..shader = _bar(kx, r, p, on, off, 1, 0));
    g.drawRRect(
      _pill(bl + h * .02, bt + h * .015, br - h * .02, bb - h * .015),
      _stroke(h * .03)..shader = _v(bt, bb, [_c(_w, .55 * k), _c(_w, 0), _c(_w, 0), _c(_w, .35)], const [0, .3, .75, 1]),
    );
    if (k > 0) {
      // shisha chetidagi yaltirash
      final a = (dark ? .6 : 1.0) * k, e = h * .035;
      g.drawRRect(_pill(e, e, w - e, h - e), _stroke(e)..shader = _v(0, h, [_c(_w, a), _c(_w, a * .12), _c(_w, a * .12), _c(_w, a)], const [0, .28, .7, 1]));
    }
    // tutqich soyasi (tutqich ichiga tushmaydi)
    final knob = Offset(kx, cy), sh = Rect.fromCircle(center: Offset(kx, cy + h * .05), radius: r * 1.28);
    final disc = Rect.fromCircle(center: knob, radius: r);
    final sa = .30 - .12 * k;
    g.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(sh)
        ..addOval(disc),
      Paint()..shader = RadialGradient(colors: [_c(_b, sa), _c(_b, sa), _c(_b, 0)], stops: const [0, .625, 1]).createShader(sh),
    );
    // tutqich
    if (k > 0) {
      g.drawCircle(knob, r, Paint()..color = _c(dark ? 0x464A54 : 0xE2E4E7, k));
      g.save();
      g.clipPath(Path()..addOval(disc));
      g.drawPath(_lens(kx - r, cy, r, bt, bb, math.min(br, kx + r * 1.2), h), Paint()..shader = _bar(kx, r, p, on, off, k, .27));
      g.restore();
      g.drawCircle(knob, r, Paint()..shader = _v(cy - r, cy + r, [_c(_w, .34 * k), _c(_w, 0), _c(_w, 0), _c(_w, .26 * k)], const [0, .4, .7, 1]));
    }
    if (d > 0) g.drawCircle(knob, r, Paint()..shader = _v(cy - r, cy + r, [_c(dark ? 0xECEDF1 : _w, d), _c(dark ? 0xC4C7CF : 0xF1F2F4, d)], const [0, 1]));
    g.drawCircle(knob, r - h * .015, _stroke(h * .03)..shader = _v(cy - r, cy + r, [_c(_w, .95), _c(_w, .35), _c(_w, .95)], const [0, .5, 1]));
    if (k > 0) g.drawCircle(knob, r, _stroke(h * .012)..color = _c(dark ? _b : 0x1E2832, .28 * k));
    g.restore();
  }

  static Paint _stroke(double w) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = w;

  static Shader _bar(double kx, double r, double p, int on, int off, double a, double lift) {
    Color c(int v) => Color.lerp(_c(v, 1), const Color(0xFFFFFFFF), lift)!.withValues(alpha: a);
    return LinearGradient(colors: [c(p < .005 ? off : on), c(p > .995 ? on : off)]).createShader(Rect.fromLTRB(kx - r * .6, 0, kx + r * .6, 1));
  }

  /// Linzadan ko'ringan chiziq: tutqichning chap chetida egilib kengayadi.
  static Path _lens(double l, double cy, double r, double bt, double bb, double e, double h) {
    final q = (bb - bt) / 2, c = h * .01;
    return Path()
      ..moveTo(l - 1, cy - r * .75)
      ..quadraticBezierTo(l + r * .36, cy - r * .75, l + r * .30, bt - c)
      ..quadraticBezierTo(l + r * .36, bt + c, l + r * .62, bt)
      ..lineTo(e - q, bt)
      ..arcTo(Rect.fromLTRB(e - 2 * q, bt, e, bb), -math.pi / 2, math.pi, false)
      ..lineTo(l + r * .62, bb)
      ..quadraticBezierTo(l + r * .36, bb - c, l + r * .30, bb + c)
      ..quadraticBezierTo(l + r * .36, cy + r * .75, l - 1, cy + r * .75)
      ..close();
  }

  @override
  bool shouldRepaint(_KalitPainter o) => o.dark != dark || o.night != night || o.pos != pos;
}
