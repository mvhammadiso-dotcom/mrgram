import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/physics.dart' show SpringDescription, SpringSimulation;
import 'package:flutter/services.dart' show HapticFeedback, TextInputFormatter;
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/models.dart';
import '../core/story_seen.dart';
import '../screens/story_viewer.dart' show openUserStories;
import 'liquid_glass.dart';

/// mrgram ranglari: monoxrom (AMOLED qora / toza oq). Rang faqat ma'no uchun:
/// like — qizil, tasdiqlangan — ko'k, yaqin do'stlar — yashil.
class Brand {
  static const like = Color(0xFFFF3040);
  static const verified = Color(0xFF0A84FF);
  static const online = Color(0xFF30D158);
  static const closeFriends = LinearGradient(colors: [Color(0xFF34D399), Color(0xFF10B981)]);
}

/// Mavzu bir marta quriladi va qayta ishlatiladi (har build'da yangi ThemeData yaratmaslik uchun)
final _themeCache = <Brightness, ThemeData>{};
ThemeData buildTheme(Brightness b) => _themeCache[b] ??= _buildTheme(b);

ThemeData _buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final fg = dark ? Colors.white : const Color(0xFF0A0A0A);
  final bg = dark ? Colors.black : Colors.white;
  final scheme = (dark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
    primary: fg,
    onPrimary: bg,
    secondary: fg,
    onSecondary: bg,
    surface: bg,
    onSurface: fg,
    surfaceContainerHighest: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7),
    outline: dark ? Colors.white24 : Colors.black26,
    error: Brand.like,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: b,
    // sahifa foni to'liq: o'tish paytida ostidagi sahifa ko'rinib qolmaydi
    scaffoldBackgroundColor: dark ? Colors.black : Colors.white,
    splashFactory: InkSparkle.splashFactory,
    splashColor: fg.withValues(alpha: 0.06),
    highlightColor: fg.withValues(alpha: 0.04),
    textTheme: Typography.material2021(platform: TargetPlatform.iOS).englishLike.apply(bodyColor: fg, displayColor: fg),
    // har bir ikonka ostida yumshoq soya — klassik 3D chuqurlik
    iconTheme: IconThemeData(
      color: fg,
      shadows: [
        Shadow(
          color: Colors.black.withValues(alpha: dark ? 0.6 : 0.2),
          offset: const Offset(0, 1.3),
          blurRadius: dark ? 3 : 2,
        ),
      ],
    ),
    dividerColor: dark ? Colors.white12 : Colors.black12,
    textSelectionTheme: TextSelectionThemeData(cursorColor: fg, selectionColor: fg.withValues(alpha: 0.25), selectionHandleColor: fg),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: fg),
    // oq-qora o'tkazgichlar: bosilganda/ustida turganda ham rang o'zgarmaydi (standart binafsha emas)
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? bg : (dark ? Colors.white60 : Colors.black45)),
      trackColor: WidgetStateProperty.resolveWith((st) => st.contains(WidgetState.selected) ? fg : Colors.transparent),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (st) => st.contains(WidgetState.selected) ? Colors.transparent : (dark ? Colors.white30 : Colors.black26),
      ),
      overlayColor: WidgetStatePropertyAll(fg.withValues(alpha: 0.06)),
    ),
    visualDensity: const VisualDensity(horizontal: -1, vertical: -2),
    listTileTheme: ListTileThemeData(
      dense: false,
      minTileHeight: 48,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      iconColor: fg,
      titleTextStyle: TextStyle(fontSize: 15, color: fg, fontWeight: FontWeight.w500),
      subtitleTextStyle: TextStyle(fontSize: 13, color: dark ? const Color(0xFF8E8E93) : const Color(0xFF6E6E73)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {TargetPlatform.android: CupertinoPageTransitionsBuilder(), TargetPlatform.iOS: CupertinoPageTransitionsBuilder()},
    ),
  );
}

extension GlassCtx on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color get fg => isDark ? Colors.white : const Color(0xFF0A0A0A);
  Color get fgMuted => isDark ? const Color(0xFF8E8E93) : const Color(0xFF6E6E73);
  Color get bg => isDark ? Colors.black : Colors.white;
  Color get hairline => isDark ? const Color(0x33FFFFFF) : const Color(0x1F000000);
  Color get fieldFill => isDark ? const Color(0xFF1C1C1E) : const Color(0xFFF0F0F3);

  /// Yuqori kontrastli 3D shisha (GlassPill) ustidagi matn rangi
  Color get onPill => isDark ? const Color(0xFF0A0A0A) : Colors.white;
  Color pillFg(bool selected) => selected ? onPill : fg;
}

/// Orqa fon: qorong'i rejimda AMOLED qora, yorug' rejimda toza oq
class GlassBackground extends StatelessWidget {
  const GlassBackground({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => ColoredBox(color: context.bg, child: child);
}

/// Shisha yuzasi: xira fon + yarim shaffof qatlam + 3D qirra (yuqorisi yorug', pasti xira)
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = 24,
    this.blur = 0,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.strength = 1,
    this.shadow = true,
    this.tint,
    this.grouped = false,
  });
  final Widget child;
  final double radius;

  /// Doimiy turadigan panellar (pastki menyu, yuqori panel) bitta umumiy fon nusxasidan foydalanadi
  final bool grouped;

  /// Orqa fonni xiralashtirish (BackdropFilter) — qimmat amal, faqat suzuvchi panellar
  /// (yuqori panel, menyu, oynalar, media ustidagi tugmalar) uchun yoqiladi.
  final double blur;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double strength;
  final bool shadow;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    // suzuvchi shisha sozlama o'zgarsa darhol qayta chiziladi
    if (blur <= 0) return _build(context, false);
    return ValueListenableBuilder<bool>(valueListenable: liquidGlassOn, builder: (context, on, _) => _build(context, on && !PlainGlassScope.of(context)));
  }

  /// [fx] — orqa fonni o'qiydigan haqiqiy shisha (sozlamada yoqilgan bo'lsa)
  Widget _build(BuildContext context, bool fx) {
    final dark = context.isDark;
    final br = BorderRadius.circular(radius);
    final s = strength.clamp(0.0, 2.0);
    final floating = blur > 0;
    if (fx && LiquidGlassShader.available) return _liquid(context, dark, s);
    // fx o'chiq: orqa fon o'qilmaydi, shuning uchun suzuvchi shisha zichroq (ostidagi kontent matnni buzmasin)
    final plainFloat = floating && !fx;
    final colors = tint != null
        ? [tint!.withValues(alpha: 0.55), tint!.withValues(alpha: 0.35)]
        : dark
        ? plainFloat
              ? [const Color(0xFF2E2E31).withValues(alpha: (0.90 * s).clamp(0.0, 0.97)), const Color(0xFF18181A).withValues(alpha: (0.88 * s).clamp(0.0, 0.96))]
              : floating
              // qorong'ida — tiniq suyuq shisha: orqadagi kontent ko'rinib turadi, qirralari yorug'
              ? [const Color(0xFF2C2C2E).withValues(alpha: (0.30 * s).clamp(0.0, 1.0)), const Color(0xFF1C1C1E).withValues(alpha: (0.24 * s).clamp(0.0, 1.0))]
              : [Colors.white.withValues(alpha: 0.105 * s), Colors.white.withValues(alpha: 0.045 * s)]
        : floating
        // yorug'da — oddiy oq klassik 3D: orqadagi rang shishani bo'yamaydi
        ? [
            Colors.white.withValues(alpha: ((plainFloat ? 0.96 : 0.90) * s).clamp(0.0, 1.0)),
            const Color(0xFFF1F1F4).withValues(alpha: ((plainFloat ? 0.93 : 0.84) * s).clamp(0.0, 1.0)),
          ]
        : [const Color(0xFFFFFFFF).withValues(alpha: (0.80 * s).clamp(0.0, 1.0)), const Color(0xFFF2F2F5).withValues(alpha: (0.72 * s).clamp(0.0, 1.0))];
    final surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: br,
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
      ),
      child: CustomPaint(
        foregroundPainter: _GlassRimPainter(radius: radius, dark: dark, liquid: floating),
        child: Padding(padding: padding, child: child),
      ),
    );
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: br,
          boxShadow: shadow
              ? dark
                    ? (floating ? [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 24, offset: const Offset(0, 8))] : null)
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: floating ? 0.12 : 0.07),
                          blurRadius: floating ? 28 : 22,
                          offset: const Offset(0, 8),
                        ),
                        BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 2, offset: const Offset(0, 1)),
                      ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: br,
          child: !floating || !fx
              ? surface
              : grouped
              ? BackdropFilter.grouped(filter: liquidFilter(blur), child: surface)
              : BackdropFilter(filter: liquidFilter(blur), child: surface),
        ),
      ),
    );
  }
}

extension on Glass {
  /// Haqiqiy liquid glass: orqa fon qirralarda sinadi (Impeller shader)
  Widget _liquid(BuildContext context, bool dark, double s) {
    final base = radius <= 24 ? LiquidGlassStyle.button(dark, strength: s) : LiquidGlassStyle.panel(dark, strength: s);
    final style = tint == null
        ? base
        : LiquidGlassStyle(
            glassThickness: base.glassThickness,
            bezelWidth: base.bezelWidth,
            tint: tint!.withValues(alpha: 0.5),
            innerShadow: base.innerShadow,
            innerShadowBlur: base.innerShadowBlur,
            specularOpacity: base.specularOpacity,
          );
    final br = BorderRadius.circular(radius);
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: br,
          boxShadow: shadow
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
                    blurRadius: dark ? 22 : 24,
                    offset: const Offset(0, 8),
                  ),
                  if (!dark) BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 2, offset: const Offset(0, 1)),
                ]
              : null,
        ),
        child: LiquidGlassClip(
          radius: radius,
          style: style,
          backdropKey: grouped ? BackdropGroup.of(context)?.backdropKey : null,
          child: CustomPaint(
            foregroundPainter: _LiquidContourPainter(radius: radius, dark: dark),
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// Shisha chegarasi: bir xil rangli fon ustida ham shakl ko'rinib tursin (juda ingichka chiziq)
class _LiquidContourPainter extends CustomPainter {
  const _LiquidContourPainter({required this.radius, required this.dark});
  final double radius;
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final r = Radius.circular(math.min(radius, size.shortestSide / 2));
    canvas.drawRRect(
      RRect.fromRectAndRadius((Offset.zero & size).deflate(0.35), r),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = dark ? Colors.white.withValues(alpha: 0.14) : Colors.black.withValues(alpha: 0.09),
    );
  }

  @override
  bool shouldRepaint(_LiquidContourPainter old) => old.radius != radius || old.dark != dark;
}

/// Liquid glass filtri: orqa fon xiralashadi. Rang matritsasi qo'shilmaydi —
/// telefonlarda har kadrda ikkinchi o'tish qimmat (video ustida qotishga sabab bo'ladi).
ImageFilter liquidFilter(double sigma) => ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.mirror);

/// Shishaning 3D qirrasi: yuqori qismida yorug' aks, chegarasi yuqoridan pastga so'nadi
class _GlassRimPainter extends CustomPainter {
  _GlassRimPainter({required this.radius, required this.dark, this.liquid = false});
  final double radius;
  final bool dark;
  final bool liquid;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final r = Radius.circular(math.min(radius, size.shortestSide / 2));
    final rrect = RRect.fromRectAndRadius(rect.deflate(0.5), r);

    // yuqori yorug' aks (specular)
    final glossH = math.min(size.height * 0.5, 40.0);
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, glossH),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.07 : 0.55),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, glossH)),
    );
    if (liquid) {
      if (dark) {
        // shisha qalinligi: qirralar bo'ylab ichki yorug' halqa (bezel), markaz tiniq qoladi
        canvas.drawRRect(
          rrect,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 7
            ..color = Colors.white.withValues(alpha: 0.10)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      } else {
        // klassik 3D: pastki qismi biroz soyali — tugma qavariq ko'rinadi
        final lowH = math.min(size.height * 0.45, 26.0);
        final low = Rect.fromLTWH(0, size.height - lowH, size.width, lowH);
        canvas.drawRect(
          low,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Colors.black.withValues(alpha: 0.06), Colors.black.withValues(alpha: 0)],
            ).createShader(low),
        );
      }
    }
    canvas.restore();

    // qirra: yuqorisi yorqin, o'rtasi xira, pasti yana yorug'roq (yorug'lik shisha ichida aylanadi)
    if (liquid && dark) {
      // yorug'lik qirraga tushadi: chap-yuqori va o'ng-pastki burchaklarda yorqin aks (specular)
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..shader = SweepGradient(
            colors: [
              Colors.white.withValues(alpha: 0.55),
              Colors.white.withValues(alpha: 0.06),
              Colors.white.withValues(alpha: 0.70),
              Colors.white.withValues(alpha: 0.06),
              Colors.white.withValues(alpha: 0.55),
            ],
            stops: const [0.0, 0.25, 0.625, 0.875, 1.0],
            transform: const GradientRotation(-math.pi / 4),
          ).createShader(rect),
      );
      return;
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = liquid ? 1.2 : 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? [
                  Colors.white.withValues(alpha: liquid ? 0.38 : 0.26),
                  Colors.white.withValues(alpha: 0.06),
                  Colors.white.withValues(alpha: liquid ? 0.22 : 0.12),
                ]
              : liquid
              ? [Colors.white, Colors.black.withValues(alpha: 0.05), Colors.black.withValues(alpha: 0.12)]
              : [Colors.white, Colors.black.withValues(alpha: 0.06), Colors.black.withValues(alpha: 0.10)],
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );
    if (liquid && !dark) {
      // tashqi ingichka kontur — oq fonda ham shisha chegarasi ko'rinsin
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, r),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = Colors.black.withValues(alpha: 0.08),
      );
    }
  }

  @override
  bool shouldRepaint(_GlassRimPainter old) => old.dark != dark || old.radius != radius || old.liquid != liquid;
}

/// Yuqori kontrastli 3D shisha: qorong'ida "oq marvarid", yorug'da "tutunli qora" shisha.
/// Asosiy tugmalar, tanlangan tablar va yaratish tugmasi uchun.
class GlassPill extends StatelessWidget {
  const GlassPill({super.key, this.child, this.radius = 999, this.circle = false, this.padding = EdgeInsets.zero, this.width, this.height, this.shadow = true});
  final Widget? child;
  final double radius;
  final bool circle;
  final EdgeInsetsGeometry padding;
  final double? width;
  final double? height;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark ? const [Color(0xFFFFFFFF), Color(0xFFE6E6EA), Color(0xFFC4C4CA)] : const [Color(0xFF48484E), Color(0xFF1C1C1F), Color(0xFF050506)],
          stops: const [0, 0.55, 1],
        ),
        boxShadow: shadow
            ? dark
                  ? [BoxShadow(color: Colors.white.withValues(alpha: 0.10), blurRadius: 16, offset: const Offset(0, 2))]
                  : [
                      BoxShadow(color: Colors.black.withValues(alpha: 0.26), blurRadius: 14, offset: const Offset(0, 6)),
                      BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 2, offset: const Offset(0, 1)),
                    ]
            : null,
      ),
      child: CustomPaint(
        foregroundPainter: _PillPainter(radius: radius, circle: circle, dark: dark),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class _PillPainter extends CustomPainter {
  _PillPainter({required this.radius, required this.circle, required this.dark});
  final double radius;
  final bool circle;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final r = circle ? size.shortestSide / 2 : math.min(radius, size.shortestSide / 2);
    final rrect = RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(r));
    canvas.save();
    canvas.clipRRect(rrect);

    // yuqori yaltiroq qatlam (shishaning qalinligi)
    final gloss = RRect.fromRectAndRadius(Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height * 0.48), Radius.circular(math.max(0, r - 1.5)));
    canvas.drawRRect(
      gloss,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.85 : 0.22),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(gloss.outerRect),
    );

    // pastdagi yorug' sinishi (refraksiya)
    final low = Rect.fromLTWH(0, size.height * 0.55, size.width, size.height * 0.45);
    canvas.drawRect(
      low,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, 1),
          radius: 0.9,
          colors: [
            Colors.white.withValues(alpha: dark ? 0.55 : 0.14),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(low),
    );
    canvas.restore();

    // qirra
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [Colors.white, Colors.black.withValues(alpha: 0.08), Colors.black.withValues(alpha: 0.18)]
              : [Colors.white.withValues(alpha: 0.42), Colors.white.withValues(alpha: 0.06), Colors.white.withValues(alpha: 0.16)],
          stops: const [0, 0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_PillPainter old) => old.dark != dark || old.radius != radius || old.circle != circle;
}

/// Rasm/video ustidagi kichik tugma va belgilar uchun: mavzudan qat'i nazar qoramtir shisha, oq matn
class MediaGlass extends StatelessWidget {
  const MediaGlass({super.key, required this.child, this.radius = 16, this.padding = const EdgeInsets.all(6), this.circle = false});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final bool circle;
  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(radius);
    final deco = BoxDecoration(
      color: Colors.black.withValues(alpha: 0.46),
      shape: circle ? BoxShape.circle : BoxShape.rectangle,
      borderRadius: circle ? null : br,
      border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.8),
    );
    // Video ustida BackdropFilter ishlatilmaydi: u har video kadrida qayta hisoblanib, ijroni qotirardi
    return DecoratedBox(
      decoration: deco,
      child: Padding(
        padding: padding,
        child: IconTheme.merge(
          data: const IconThemeData(color: Colors.white),
          child: DefaultTextStyle.merge(
            style: const TextStyle(color: Colors.white),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Tanlanadigan element (tab, rejim): tanlanganda ostida 3D shisha paydo bo'ladi
class SelectPill extends StatelessWidget {
  const SelectPill({super.key, required this.selected, required this.child, this.radius = 999, this.padding = EdgeInsets.zero, this.height, this.solid = true});
  final bool selected;
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final double? height;

  /// true — yuqori kontrastli shisha; false — shaffof "linza" (menyu uchun)
  final bool solid;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: AnimatedOpacity(
              opacity: selected ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: solid ? GlassPill(radius: radius) : Glass(radius: radius, shadow: false, strength: 1.7, blur: 0, child: const SizedBox.expand()),
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }
}

/// Kichik belgi (chip): monoxrom shisha, ixtiyoriy rangli nuqta bilan
class GlassChip extends StatelessWidget {
  const GlassChip(this.label, {super.key, this.dot, this.solid = false});
  final String label;
  final Color? dot;
  final bool solid;
  @override
  Widget build(BuildContext context) {
    final text = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dot != null) ...[
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
        ],
        Text(
          label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: solid ? context.onPill : context.fg),
        ),
      ],
    );
    const pad = EdgeInsets.symmetric(horizontal: 9, vertical: 4);
    if (solid) return GlassPill(radius: 10, padding: pad, shadow: false, child: text);
    return Glass(radius: 10, shadow: false, strength: 1.4, padding: pad, child: text);
  }
}

/// Klassik 3D ikonka: yuqoridan pastga gradient (hajm) va ostida yumshoq soya.
/// Qorong'ida — oq, yorug'da — grafit rang.
class Glyph3D extends StatelessWidget {
  const Glyph3D(this.icon, {super.key, this.size = 26, this.color});
  final IconData icon;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    final base = color ?? context.fg;
    final white = base.computeLuminance() > 0.6;
    final top = white ? Colors.white : Color.lerp(base, Colors.white, 0.38)!;
    final bottom = white ? const Color(0xFFBDBDC2) : base;
    // Gradient to'g'ridan-to'g'ri belgi harfiga beriladi (ShaderMask kabi alohida qatlam ochilmaydi — tez)
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Text(
          String.fromCharCode(icon.codePoint),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            inherit: false,
            fontSize: size,
            height: 1,
            fontFamily: icon.fontFamily,
            package: icon.fontPackage,
            fontFamilyFallback: icon.fontFamilyFallback,
            foreground: Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [top, bottom],
              ).createShader(Rect.fromLTWH(0, 0, size, size)),
            // tiniq soya (xiralashtirishsiz): har kadrda qo'shimcha xiralash o'tishi bo'lmaydi
            shadows: [
              Shadow(
                color: Colors.black.withValues(alpha: dark || white ? 0.5 : 0.16),
                offset: const Offset(0, 1.2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bosh sahifa yuqori qismi: umumiy fon yo'q — chapdagi tugma, o'rtadagi logotip va o'ngdagi tugma
/// alohida-alohida suzuvchi liquid glass bo'laklari. Ular orasidan kontent ko'rinib turadi.
class FloatingTopBar extends StatelessWidget {
  const FloatingTopBar({super.key, required this.leading, required this.title, required this.trailing});
  final Widget leading;
  final Widget title;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(10, MediaQuery.paddingOf(context).top + 3, 10, 0),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            leading,
            const Spacer(),
            FloatingGlass(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Center(child: title),
              ),
            ),
            const Spacer(),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// Bitta suzuvchi shisha bo'lak (doira yoki kapsula)
class FloatingGlass extends StatelessWidget {
  const FloatingGlass({super.key, required this.child, this.circle = false});
  final Widget child;
  final bool circle;
  @override
  Widget build(BuildContext context) => Glass(
    radius: 22,
    blur: 16,
    grouped: true,
    strength: 1.15,
    child: SizedBox(width: circle ? 44 : null, height: 44, child: child),
  );
}

/// Suzuvchi doira shaklidagi tugma; nishon (badge) shishadan tashqarida, kesilib qolmaydi
class FloatingIconButton extends StatelessWidget {
  const FloatingIconButton({super.key, required this.icon, this.onTap, this.badge = 0, this.size = 25});
  final IconData icon;
  final VoidCallback? onTap;
  final int badge;
  final double size;
  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: LiquidPress(
            enabled: onTap != null,
            child: FloatingGlass(
              circle: true,
              child: Center(child: Glyph3D(icon, size: size)),
            ),
          ),
        ),
        if (badge > 0)
          Positioned(
            right: -3,
            top: -3,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                constraints: const BoxConstraints(minWidth: 18),
                decoration: BoxDecoration(
                  color: Brand.like,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: context.bg, width: 1.5),
                ),
                child: Text(
                  badge > 99 ? '99+' : '$badge',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Yuqori panel: umumiy fon yo'q (shaffof). Orqaga tugmasi, sarlavha va har bir amal tugmasi
/// alohida-alohida suzuvchi liquid glass bo'laklari — ular orasidan kontent ko'rinib turadi.
class GlassTopBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassTopBar({
    super.key,
    this.title,
    this.leading,
    this.actions = const [],
    this.titleWidget,
    this.back = true,
    this.large,
    this.titlePadding = const EdgeInsets.symmetric(horizontal: 16),
    this.center,
    this.titleVerified = false,
  });
  final String? title;

  /// sarlavha — tasdiqlangan akkaunt nomi (yonida belgi)
  final bool titleVerified;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget> actions;
  final bool back;

  /// Katta sarlavha (asosiy bo'limlar). null — orqaga tugmasi bo'lmasa katta
  final bool? large;

  /// Sarlavha kapsulasining ichki chekkalari (masalan, avatar bilan boshlansa — chapda kichikroq)
  final EdgeInsetsGeometry titlePadding;

  /// Sarlavha o'rtada turadimi. null — chapda tugma bor asosiy bo'limlarda o'rtada
  final bool? center;

  static const double height = 50;

  @override
  Size get preferredSize => const Size.fromHeight(height);

  /// Amal tugmasini alohida shisha bo'lakka joylaydi (tugma o'zi shisha bo'lsa — o'zgarishsiz)
  static Widget _piece(Widget a) {
    if (a is GlassButton) return Center(child: a);
    if (a is Padding && a.child is GlassButton) return Center(child: a.child);
    return FloatingGlass(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44),
        child: Center(widthFactor: 1, child: a),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canPop = back && Navigator.of(context).canPop();
    final big = large ?? !canPop;
    final top = MediaQuery.paddingOf(context).top;
    final lead = leading != null
        ? _piece(leading!)
        : canPop
        ? FloatingIconButton(icon: Icons.arrow_back_rounded, size: 24, onTap: () => Navigator.of(context).maybePop())
        : null;
    final hasTitle = titleWidget != null || (title?.isNotEmpty ?? false);
    final centered = center ?? (big && leading != null);
    Widget? pill;
    if (hasTitle) {
      pill = FloatingGlass(
        child: Padding(
          padding: titlePadding,
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            child:
                titleWidget ??
                NameBadge(
                  title!,
                  verified: titleVerified,
                  style: TextStyle(
                    fontSize: big ? 20 : 17,
                    fontWeight: big ? FontWeight.w800 : FontWeight.w700,
                    letterSpacing: big ? -0.4 : -0.2,
                    color: context.fg,
                  ),
                ),
          ),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(10, top + 3, 10, 0),
      child: SizedBox(
        height: 44,
        child: Row(
          children: [
            if (lead != null) ...[lead, const SizedBox(width: 8)],
            Expanded(
              child: pill == null ? const SizedBox.shrink() : Align(alignment: centered ? Alignment.center : Alignment.centerLeft, child: pill),
            ),
            for (final a in actions) ...[const SizedBox(width: 8), _piece(a)],
            // o'rtadagi sarlavha haqiqatan o'rtada turishi uchun: chapda tugma bo'lib, o'ngda bo'lmasa
            if (centered && actions.isEmpty && lead != null) const SizedBox(width: 52),
          ],
        ),
      ),
    );
  }
}

/// Prujina egri chizig'i: oxirida biroz o'tib ketib, tebranib to'xtaydi (suyuqlik harakati)
class SpringCurve extends Curve {
  SpringCurve({double stiffness = 320, double damping = 19, this.seconds = 0.62})
    : _sim = SpringSimulation(SpringDescription(mass: 1, stiffness: stiffness, damping: damping), 0, 1, 0);
  final SpringSimulation _sim;
  final double seconds;
  @override
  double transformInternal(double t) => _sim.x(t * seconds);
}

/// Liquid glass bosilish effekti: barmoq tekkanda shisha suv tomchisidek bo'rtadi (kattalashadi),
/// barmoq tomonga ozgina cho'ziladi va barmoq ostida yorug' dog' yuradi; qo'yib yuborilganda
/// prujinadek tebranib joyiga qaytadi. Listener ishlatadi — mavjud bosish ishlovchilariga xalaqit bermaydi.
class LiquidPress extends StatefulWidget {
  const LiquidPress({super.key, required this.child, this.enabled = true, this.grow = 0.12, this.glow = true, this.radius});
  final Widget child;
  final bool enabled;

  /// bosilganda qancha kattalashadi (0.12 — 12%)
  final double grow;
  final bool glow;

  /// yorug' dog' kesiladigan burchak radiusi (null — kapsula/doira)
  final double? radius;

  @override
  State<LiquidPress> createState() => _LiquidPressState();
}

class _LiquidPressState extends State<LiquidPress> with SingleTickerProviderStateMixin {
  static const _in = SpringDescription(mass: 1, stiffness: 560, damping: 26);
  static const _out = SpringDescription(mass: 1, stiffness: 340, damping: 13); // jele kabi tebranadi
  late final AnimationController _c = AnimationController.unbounded(vsync: this);
  Offset? _start;
  Offset _touch = Offset.zero;
  Offset _pull = Offset.zero; // -1..1: markazdan barmoqqacha
  bool _pressed = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _set(Offset p) {
    final box = context.findRenderObject() as RenderBox?;
    final sz = box?.hasSize == true ? box!.size : Size.zero;
    _touch = p;
    if (sz.isEmpty) return;
    _pull = Offset(((p.dx - sz.width / 2) / (sz.width / 2)).clamp(-1.4, 1.4), ((p.dy - sz.height / 2) / (sz.height / 2)).clamp(-1.4, 1.4));
  }

  void _down(PointerDownEvent e) {
    if (!widget.enabled) return;
    _start = e.localPosition;
    _pressed = true;
    _set(e.localPosition);
    _c.animateWith(SpringSimulation(_in, _c.value, 1, _c.velocity));
  }

  void _move(PointerMoveEvent e) {
    if (!_pressed || _start == null) return;
    // ro'yxat aylantirilsa — bosish bekor
    if ((e.localPosition - _start!).distance > 14 && widget.grow < 0.05) return _release();
    setState(() => _set(e.localPosition));
  }

  void _release() {
    if (!_pressed) return;
    _pressed = false;
    _c.animateWith(SpringSimulation(_out, _c.value, 0, _c.velocity));
  }

  @override
  Widget build(BuildContext context) {
    // Daraxt tuzilishi doim bir xil: bosilganda ichidagi tugma (shishasi bilan) qayta yaratilmaydi —
    // faqat o'lcham matritsasi va yorug' dog' o'zgaradi. Shu sababli bosish darhol seziladi.
    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: AnimatedBuilder(
        animation: _c,
        child: widget.child,
        builder: (context, child) {
          final v = _c.value;
          final active = v.abs() >= 0.002;
          final g = widget.grow;
          final sx = active ? 1 + g * v + 0.035 * v * _pull.dx.abs() : 1.0;
          final sy = active ? 1 + g * v + 0.035 * v * _pull.dy.abs() : 1.0;
          final m = Matrix4.translationValues(active ? _pull.dx * 2.2 * v : 0, active ? _pull.dy * 2.2 * v : 0, 0)
            ..multiply(Matrix4.diagonal3Values(sx, sy, 1));
          return Transform(
            alignment: Alignment.center,
            transform: m,
            child: CustomPaint(
              foregroundPainter: widget.glow ? _PressGlow(_touch, active ? v.clamp(0.0, 1.0) : 0, widget.radius, context.isDark) : null,
              child: child,
            ),
          );
        },
      ),
    );
  }
}

/// Barmoq ostidagi yorug' dog' (shisha ichida yorug'lik yig'ilgandek)
class _PressGlow extends CustomPainter {
  _PressGlow(this.at, this.k, this.radius, this.dark);
  final Offset at;
  final double k;
  final double? radius;
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    if (k <= 0.01 || size.isEmpty) return;
    final r = radius ?? size.shortestSide / 2;
    canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(r)));
    final reach = math.max(size.width, size.height) * 0.75;
    canvas.drawCircle(
      at,
      reach,
      Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: (dark ? 0.22 : 0.42) * k),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: at, radius: reach)),
    );
  }

  @override
  bool shouldRepaint(_PressGlow o) => o.at != at || o.k != k || o.radius != radius || o.dark != dark;
}

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.icon, this.onTap, this.color, this.size = 25, this.badge = 0, this.dot = false, this.onLongPress});
  final IconData icon;
  final VoidCallback? onTap;
  final Color? color;
  final double size;
  final int badge;

  /// Raqamsiz qizil nuqta (masalan, yangi versiya bor)
  final bool dot;
  final VoidCallback? onLongPress;
  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: LiquidPress(
        enabled: onTap != null || onLongPress != null,
        grow: 0.16,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Glyph3D(icon, size: size, color: color),
              if (dot && badge == 0)
                Positioned(
                  right: 7,
                  top: 8,
                  child: Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: Brand.like,
                      shape: BoxShape.circle,
                      border: Border.all(color: context.bg, width: 1.5),
                    ),
                  ),
                ),
              if (badge > 0)
                Positioned(
                  right: 4,
                  top: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    constraints: const BoxConstraints(minWidth: 18),
                    decoration: BoxDecoration(
                      color: Brand.like,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: context.bg, width: 1.5),
                    ),
                    child: Text(
                      badge > 99 ? '99+' : '$badge',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Asosiy tugma: 3D shisha. primary — yuqori kontrastli (GlassPill), aks holda shaffof shisha
class GlassButton extends StatefulWidget {
  const GlassButton({
    super.key,
    required this.label,
    this.onTap,
    this.primary = true,
    this.loading = false,
    this.icon,
    this.expand = true,
    this.height = 42,
    this.danger = false,
  });
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool loading;
  final IconData? icon;
  final bool expand;
  final double height;
  final bool danger;

  @override
  State<GlassButton> createState() => _GlassButtonState();
}

class _GlassButtonState extends State<GlassButton> {
  @override
  Widget build(BuildContext context) {
    final w = widget;
    final enabled = w.onTap != null && !w.loading;
    final solid = w.primary && !w.danger;
    final color = w.danger ? Brand.like : (solid ? context.onPill : context.fg);
    final content = Row(
      mainAxisSize: w.expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (w.loading)
          SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: color))
        else ...[
          if (w.icon != null) ...[Icon(w.icon, size: 18, color: color), const SizedBox(width: 6)],
          Flexible(
            child: Text(
              w.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: w.height < 38 ? 13.5 : 14.5, letterSpacing: -0.1, color: color),
            ),
          ),
        ],
      ],
    );
    final body = SizedBox(
      height: w.height,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: w.height < 38 ? 12 : 16),
        child: content,
      ),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: w.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? w.onTap : null,
        child: LiquidPress(
          enabled: enabled,
          grow: w.expand ? 0.035 : 0.08,
          // bosilganda shaffoflik qatlami qo'shilmaydi (qimmat) — bo'rtish effekti yetarli
          child: Opacity(
            opacity: w.onTap == null ? 0.45 : 1,
            child: solid ? GlassPill(radius: w.height / 2, child: body) : Glass(radius: w.height / 2, shadow: false, strength: 1.3, child: body),
          ),
        ),
      ),
    );
  }
}

class GlassField extends StatelessWidget {
  const GlassField({
    super.key,
    required this.controller,
    this.hint,
    this.obscure = false,
    this.keyboard,
    this.maxLines = 1,
    this.prefix,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.maxLength,
    this.focusNode,
    this.radius = 14,
    this.textInputAction,
    this.autofill,
    this.inputFormatters,
  });
  final List<TextInputFormatter>? inputFormatters;
  final TextInputAction? textInputAction;
  final Iterable<String>? autofill;
  final TextEditingController controller;
  final String? hint;
  final bool obscure;
  final TextInputType? keyboard;
  final int? maxLines;
  final Widget? prefix;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final bool autofocus;
  final int? maxLength;
  final FocusNode? focusNode;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Glass(
      radius: radius,
      shadow: false,
      strength: 0.9,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          if (prefix != null) ...[prefix!, const SizedBox(width: 8)],
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              obscureText: obscure,
              keyboardType: keyboard,
              maxLines: obscure ? 1 : maxLines,
              minLines: 1,
              maxLength: maxLength,
              autofocus: autofocus,
              onChanged: onChanged,
              onSubmitted: onSubmitted,
              textInputAction: textInputAction,
              autofillHints: autofill,
              inputFormatters: inputFormatters,
              style: TextStyle(color: context.fg, fontSize: 15),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: TextStyle(color: context.fgMuted),
                border: InputBorder.none,
                counterText: '',
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
                isDense: true,
              ),
            ),
          ),
          ?suffix,
        ],
      ),
    );
  }
}

/// "mrgram" yozuvi — monoxrom
class MrgramLogo extends StatelessWidget {
  const MrgramLogo({super.key, this.size = 28});
  final double size;
  @override
  Widget build(BuildContext context) {
    return Text(
      'mrgram',
      style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, letterSpacing: -0.04 * size, color: context.fg, height: 1.1),
    );
  }
}

/// Ilova belgisi (assets/icon.png — Android va web ikonkasi bilan bir xil)
class MrgramMark extends StatelessWidget {
  const MrgramMark({super.key, this.size = 72});
  final double size;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.27),
        boxShadow: [
          BoxShadow(
            color: context.isDark ? Colors.white.withValues(alpha: 0.08) : Colors.black.withValues(alpha: 0.22),
            blurRadius: size * 0.35,
            offset: Offset(0, size * 0.08),
          ),
        ],
      ),
      child: Image.asset('assets/icon.png', width: size, height: size, filterQuality: FilterQuality.medium),
    );
  }
}

/// Tarmoqdagi rasm (keshlanadi)
class NetImage extends StatelessWidget {
  const NetImage(this.path, {super.key, this.fit = BoxFit.cover, this.width, this.height});
  final String? path;
  final BoxFit fit;
  final double? width;
  final double? height;
  @override
  Widget build(BuildContext context) {
    final url = Api.instance.media(path);
    final ph = Container(width: width, height: height, color: context.isDark ? Colors.white10 : Colors.black12);
    if (url.isEmpty) return ph;
    // Rasmni ko'rinadigan o'lchamda dekodlash (to'r ko'rinishida xotira va tezlik uchun muhim)
    return LayoutBuilder(
      builder: (context, c) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final w = width ?? (c.maxWidth.isFinite ? c.maxWidth : null);
        final cacheW = w == null ? null : (w * dpr).clamp(64, 1440).round();
        return CachedNetworkImage(
          imageUrl: url,
          fit: fit,
          width: width,
          height: height,
          memCacheWidth: cacheW,
          fadeInDuration: const Duration(milliseconds: 120),
          placeholder: (_, _) => ph,
          errorWidget: (_, _, _) => Container(
            width: width,
            height: height,
            color: context.isDark ? Colors.white10 : Colors.black12,
            child: Icon(Icons.broken_image_outlined, color: context.fgMuted),
          ),
        );
      },
    );
  }
}

/// Avatar: story bo'lsa atrofida gradient halqa (ko'rilmagan) yoki kulrang (ko'rilgan).
/// Halqa bo'lsa, avatar bosilganda shu odamning story'lari ochiladi (izoh, reels, chat, ro'yxatlar — hamma joyda);
/// halqa bo'lmasa — [onTap] (odatda profil).
/// Profil rasmi qo'yilmagan akkauntlar uchun standart avatar (shisha odamcha)
const defaultAvatar = AssetImage('assets/default_avatar.webp');

/// Profil rasmini kattalashtirib ko'rsatish (rasm bosib turilganda) — o'zimniki ham, boshqalarniki ham
Future<void> showAvatarZoom(BuildContext context, User u) {
  HapticFeedback.mediumImpact();
  return Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      transitionDuration: const Duration(milliseconds: 260),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, _, _) => _AvatarZoom(user: u),
      transitionsBuilder: (_, a, _, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
        return FadeTransition(
          opacity: a,
          child: ScaleTransition(scale: Tween(begin: 0.55, end: 1.0).animate(c), child: child),
        );
      },
    ),
  );
}

class _AvatarZoom extends StatelessWidget {
  const _AvatarZoom({required this.user});
  final User user;
  @override
  Widget build(BuildContext context) {
    final side = math.min(MediaQuery.sizeOf(context).width * 0.78, 360.0);
    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.pop(context),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: side,
                  height: side,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: Color(0x66000000), blurRadius: 30, offset: Offset(0, 12))],
                  ),
                  child: ClipOval(
                    child: user.avatar.isNotEmpty ? NetImage(user.avatar) : const Image(image: defaultAvatar, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 16),
                NameBadge(
                  user.username,
                  verified: user.verified,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    shadows: [Shadow(color: Color(0x99000000), blurRadius: 8)],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class Avatar extends StatelessWidget {
  const Avatar({
    super.key,
    required this.user,
    this.size = 40,
    this.ring,
    this.onTap,
    this.closeFriends = false,
    this.reserveRing = false,
    this.openStory = true,
  });

  /// false — bosilganda story ochilmaydi, faqat [onTap] (story qatori, profil sarlavhasi o'zi boshqaradi)
  final bool openStory;
  final User? user;
  final double size;

  /// Halqa bo'lmasa ham uning o'rni bo'sh qoldiriladi (storis qatorida hamma doiralar teng bo'lishi uchun)
  final bool reserveRing;

  /// null bo'lsa user.story dan olinadi
  final String? ring;
  final VoidCallback? onTap;
  final bool closeFriends;

  @override
  Widget build(BuildContext context) {
    final u = user;
    final given = ring ?? u?.story ?? 'none';
    // ko'rilmagan halqa: shu yerda ko'rilishi bilan kulrangga o'tadi
    if (given == 'unseen' && u != null) {
      return ValueListenableBuilder<int>(valueListenable: StorySeen.version, builder: (context, _, _) => _build(context, StorySeen.ring(u, given)));
    }
    return _build(context, given);
  }

  Widget _build(BuildContext context, String ringState) {
    final u = user;
    // halqa avatar o'lchami ichida chiziladi: story bor-yo'qligidan qat'i nazar tashqi o'lcham — [size]
    final gap = math.max(1.5, size * 0.03);
    final stroke = math.max(1.5, size * 0.032);
    final ringed = ringState != 'none' || reserveRing;
    final photo = ringed ? size - 2 * (gap + stroke) : size;
    final inner = ClipOval(
      child: SizedBox(
        width: photo,
        height: photo,
        // rasm qo'ymaganlar uchun — mrgram'ning shisha avatari
        child: (u != null && u.avatar.isNotEmpty) ? NetImage(u.avatar) : const Image(image: defaultAvatar, fit: BoxFit.cover, gaplessPlayback: true),
      ),
    );
    Widget w = inner;
    if (ringState == 'none' && reserveRing) w = Padding(padding: EdgeInsets.all(gap + stroke), child: inner);
    if (ringState != 'none') {
      w = Container(
        padding: EdgeInsets.all(stroke),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: ringState == 'unseen' ? (closeFriends ? Brand.closeFriends : storyRing(context)) : null,
          color: ringState == 'seen' ? (context.isDark ? Colors.white24 : Colors.black12) : null,
        ),
        child: Container(
          padding: EdgeInsets.all(gap),
          decoration: BoxDecoration(shape: BoxShape.circle, color: context.bg),
          child: inner,
        ),
      );
    }
    final story = openStory && ringState != 'none' && u != null && u.id > 0;
    if (story) {
      return GestureDetector(
        onTap: () => openUserStories(context, u, orElse: onTap),
        child: w,
      );
    }
    if (onTap == null) return w;
    return GestureDetector(onTap: onTap, child: w);
  }
}

class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key, this.size = 14, this.onTap});
  final double size;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final icon = Padding(
      padding: const EdgeInsets.only(left: 3),
      child: Icon(Icons.verified_rounded, size: size, color: Brand.verified),
    );
    if (onTap == null) return icon;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6), child: icon),
    );
  }
}

/// Ism yonida tasdiqlangan belgisi — hamma joyda bir xil. Ism uzun bo'lsa qisqaradi, belgi doim ko'rinadi.
class NameBadge extends StatelessWidget {
  const NameBadge(this.text, {super.key, required this.verified, this.style, this.badgeSize, this.maxLines = 1, this.textAlign});
  final String text;
  final TextAlign? textAlign;
  final bool verified;
  final TextStyle? style;
  final double? badgeSize;
  final int maxLines;
  @override
  Widget build(BuildContext context) {
    final t = Text(text, maxLines: maxLines, overflow: TextOverflow.ellipsis, style: style, textAlign: textAlign);
    if (!verified) return t;
    final fs = style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: t),
        VerifiedBadge(size: badgeSize ?? (fs * 0.95).clamp(10.0, 22.0)),
      ],
    );
  }
}

/// Matn ichida (RichText) ismdan keyin qo'yiladigan tasdiqlangan belgisi
InlineSpan verifiedSpan({double size = 13}) => WidgetSpan(
  alignment: PlaceholderAlignment.middle,
  child: Padding(
    padding: const EdgeInsets.only(right: 1),
    child: VerifiedBadge(size: size),
  ),
);

/// Ko'rilmagan story halqasi: aralash rangli — mrgram'ning o'z sovuq "aurora" ranglari
/// (zumrad → moviy → ko'k → binafsha). Ko'rilgani — rangsiz kulrang halqa.
Gradient storyRing(BuildContext context) => const SweepGradient(
  transform: GradientRotation(-0.9),
  colors: [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF), Color(0xFF00E5B0)],
  stops: [0.0, 0.27, 0.52, 0.78, 1.0],
);

/// Pastdan chiqadigan liquid glass panel
///
/// [plain] — ichida doim o'ynaydigan GIF/video ko'p bo'lsa (GIF tanlash), orqa fonni o'qimaydigan
/// oddiy shisha ishlatiladi; qolgan barcha oynalar — haqiqiy liquid glass.
Future<T?> showGlassSheet<T>(BuildContext context, Widget Function(BuildContext) builder, {bool full = false, String? title, bool plain = false}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: context.isDark ? 0.45 : 0.18),
    useSafeArea: true,
    // tez ko'tariladi, so'ng tomchidek cho'zilib-qisqarib joyiga o'tiradi (_Jelly)
    sheetAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 520),
      reverseDuration: Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ),
    builder: (ctx) => PlainGlassScope(
      plain: plain,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: _Jelly(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * (full ? 0.92 : 0.85)),
            child: Glass(
              radius: 28,
              blur: 26,
              strength: 1.45,
              margin: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 7),
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(color: ctx.isDark ? Colors.white30 : Colors.black26, borderRadius: BorderRadius.circular(2)),
                  ),
                  if (title != null) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                      child: Text(
                        title,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: ctx.fg),
                      ),
                    ),
                    Divider(height: 0.5, thickness: 0.5, color: ctx.hairline),
                  ],
                  Flexible(child: builder(ctx)),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Pastdan chiqqan oyna joyiga tomchidek o'tiradi: avval yuqoriga cho'ziladi (ingichkalashib),
/// keyin biroz yassilanib, tebranib to'xtaydi. Yopilishda — oddiy.
class _Jelly extends StatelessWidget {
  const _Jelly({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final anim = ModalRoute.of(context)?.animation;
    if (anim == null) return child;
    return AnimatedBuilder(
      animation: anim,
      child: child,
      builder: (context, child) {
        if (anim.status != AnimationStatus.forward) return child!;
        final t = anim.value;
        final d = 1 - t;
        final j = 0.07 * math.sin(t * math.pi * 2.4) * d * d;
        return Transform(alignment: Alignment.bottomCenter, transform: Matrix4.diagonal3Values(1 - j * 0.55, 1 + j, 1), child: child);
      },
    );
  }
}

/// Amallar ro'yxatidagi bitta qator. Ro'yxatda `null` — guruhlar orasidagi chiziq.
class SheetAction {
  const SheetAction(this.label, this.icon, this.onTap, {this.danger = false, this.subtitle, this.trailing, this.leading, this.verified = false});
  final String label;

  /// nom — tasdiqlangan akkaunt (yonida belgi)
  final bool verified;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
  final String? subtitle;
  final Widget? trailing;

  /// Ikonka o'rniga (masalan, avatar)
  final Widget? leading;
}

class _ActionRow extends StatelessWidget {
  const _ActionRow(this.a, this.onTap);
  final SheetAction a;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final c = a.danger ? Brand.like : context.fg;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: LiquidPress(
        grow: 0.025,
        radius: 14,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: Row(
              children: [
                a.leading ?? Icon(a.icon, size: 24, color: c),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      NameBadge(
                        a.label,
                        verified: a.verified,
                        maxLines: 2,
                        style: TextStyle(fontSize: 15, color: c, fontWeight: FontWeight.w500),
                      ),
                      if (a.subtitle != null)
                        Text(
                          a.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12.5, color: context.fgMuted),
                        ),
                    ],
                  ),
                ),
                ?a.trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _actionList(BuildContext ctx, List<SheetAction?> actions) {
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final a in actions)
        if (a == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Divider(height: 0.5, thickness: 0.5, indent: 18, endIndent: 18, color: ctx.hairline),
          )
        else
          _ActionRow(a, () {
            Navigator.pop(ctx);
            a.onTap();
          }),
    ],
  );
}

/// Pastdan chiqadigan amallar menyusi
Future<void> showActions(BuildContext context, List<SheetAction?> actions, {String? title}) {
  return showGlassSheet(context, title: title, (ctx) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(padding: const EdgeInsets.symmetric(vertical: 6), child: _actionList(ctx, actions)),
    );
  });
}

final _menuX = SpringCurve(stiffness: 360, damping: 20, seconds: 0.56);
final _menuY = Interval(0.08, 1, curve: SpringCurve(stiffness: 300, damping: 17, seconds: 0.6));

/// Tugma yonida ochiladigan suzuvchi liquid glass menyu (⋮ menyusi)
Future<void> showGlassMenu(BuildContext anchor, List<SheetAction?> actions) {
  final box = anchor.findRenderObject() as RenderBox?;
  final screen = MediaQuery.sizeOf(anchor);
  final pos = box == null ? Offset(screen.width - 16, 80) : box.localToGlobal(Offset(box.size.width, box.size.height));
  final fromRight = (screen.width - pos.dx).clamp(8.0, screen.width);
  final openUp = pos.dy > screen.height * 0.6;
  final top = openUp ? null : pos.dy + 4;
  final bottom = openUp ? screen.height - pos.dy + (box?.size.height ?? 0) + 4 : null;
  final align = openUp ? Alignment.bottomRight : Alignment.topRight;
  return showGeneralDialog(
    context: anchor,
    barrierDismissible: true,
    barrierLabel: 'menu',
    barrierColor: Colors.black.withValues(alpha: anchor.isDark ? 0.25 : 0.06),
    transitionDuration: const Duration(milliseconds: 560),
    // butun ekran emas — faqat menyuning o'zi tugma burchagidan tomchidek oqib chiqadi:
    // avval eniga, keyin bo'yiga yoyiladi va tebranib to'xtaydi. Shishaga shaffoflik berilmaydi
    // (aks holda liquid glass kulrang qutiga aylanadi) — faqat ichidagi yozuvlar asta paydo bo'ladi.
    transitionBuilder: (ctx, anim, _, child) => child,
    pageBuilder: (ctx, anim, _) => Stack(
      children: [
        Positioned(
          top: top,
          bottom: bottom,
          right: fromRight,
          child: AnimatedBuilder(
            animation: anim,
            builder: (context, child) {
              final opening = anim.status == AnimationStatus.forward || anim.status == AnimationStatus.completed;
              final double sx, sy;
              if (opening) {
                sx = _menuX.transform(anim.value);
                sy = _menuY.transform(anim.value);
              } else {
                sx = sy = Curves.easeInCubic.transform(anim.value);
              }
              if (anim.value <= 0.001) return const SizedBox.shrink();
              return Transform(alignment: align, transform: Matrix4.diagonal3Values(0.18 + 0.82 * sx, 0.1 + 0.9 * sy, 1), child: child);
            },
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.min(280, screen.width - 32), maxHeight: screen.height * 0.7),
              child: Material(
                type: MaterialType.transparency,
                child: Glass(
                  radius: 22,
                  blur: 24,
                  strength: 1.5,
                  child: IntrinsicWidth(
                    child: FadeTransition(
                      opacity: CurvedAnimation(
                        parent: anim,
                        curve: const Interval(0.2, 0.6, curve: Curves.easeOut),
                        reverseCurve: const Interval(0.5, 1, curve: Curves.easeIn),
                      ),
                      child: SingleChildScrollView(padding: const EdgeInsets.symmetric(vertical: 6), child: _actionList(ctx, actions)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

Future<bool> confirmDialog(BuildContext context, String title, String ok, String cancel, {bool danger = true}) async {
  final r = await showGlassSheet<bool>(context, (ctx) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ctx.fg),
            ),
            const SizedBox(height: 18),
            GlassButton(label: ok, primary: !danger, danger: danger, onTap: () => Navigator.pop(ctx, true)),
            const SizedBox(height: 10),
            GlassButton(label: cancel, primary: false, onTap: () => Navigator.pop(ctx, false)),
          ],
        ),
      ),
    );
  });
  return r ?? false;
}

/// Qisqa xabar. Ilova ustidagi umumiy qatlamda o'z taymeri bilan ko'rsatiladi —
/// qaysi menyu yoki oyna ochiq bo'lishidan qat'i nazar 2 soniyada yo'qoladi.
OverlayEntry? _toastEntry;
Timer? _toastTimer;

void toast(BuildContext context, String text) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _toastTimer?.cancel();
  _toastEntry?.remove();
  final entry = OverlayEntry(builder: (_) => _Toast(text: text));
  _toastEntry = entry;
  overlay.insert(entry);
  _toastTimer = Timer(const Duration(milliseconds: 2300), () {
    if (_toastEntry == entry) _toastEntry = null;
    if (entry.mounted) entry.remove();
  });
}

class _Toast extends StatefulWidget {
  const _Toast({required this.text});
  final String text;
  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> {
  bool _shown = false;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _shown = true);
    });
    _hide = Timer(const Duration(milliseconds: 2000), () {
      if (mounted) setState(() => _shown = false);
    });
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom + MediaQuery.viewInsetsOf(context).bottom + 92;
    return Positioned(
      left: 16,
      right: 16,
      bottom: bottom,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _shown ? 1 : 0,
          duration: const Duration(milliseconds: 180),
          child: AnimatedSlide(
            offset: _shown ? Offset.zero : const Offset(0, 0.3),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: Center(
              child: Material(
                type: MaterialType.transparency,
                child: Glass(
                  radius: 18,
                  blur: 18,
                  strength: 1.5,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  child: Text(
                    widget.text,
                    style: TextStyle(color: context.fg, fontWeight: FontWeight.w600, fontSize: 14),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bo'sh holat / xato ko'rsatkichi
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.subtitle, this.action});
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? action;
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: context.fg, width: 1.6),
              ),
              child: Icon(icon, size: 34, color: context.fg),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: context.fg),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 6),
              Text(
                subtitle!,
                textAlign: TextAlign.center,
                style: TextStyle(color: context.fgMuted),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class Loader extends StatelessWidget {
  const Loader({super.key});
  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(24),
      child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 2.5)),
    ),
  );
}
