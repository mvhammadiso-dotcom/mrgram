import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/models.dart';

/// mrgram ranglari: monoxrom (AMOLED qora / toza oq). Rang faqat ma'no uchun:
/// like — qizil, tasdiqlangan — ko'k, yaqin do'stlar — yashil.
class Brand {
  static const like = Color(0xFFFF3040);
  static const verified = Color(0xFF0A84FF);
  static const online = Color(0xFF30D158);
  static const closeFriends = LinearGradient(colors: [Color(0xFF34D399), Color(0xFF10B981)]);
}

ThemeData buildTheme(Brightness b) {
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
    scaffoldBackgroundColor: Colors.transparent,
    splashFactory: InkSparkle.splashFactory,
    splashColor: fg.withValues(alpha: 0.06),
    highlightColor: fg.withValues(alpha: 0.04),
    textTheme: Typography.material2021(platform: TargetPlatform.iOS).englishLike.apply(bodyColor: fg, displayColor: fg),
    iconTheme: IconThemeData(color: fg),
    dividerColor: dark ? Colors.white12 : Colors.black12,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: fg,
      selectionColor: fg.withValues(alpha: 0.25),
      selectionHandleColor: fg,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: fg),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    }),
  );
}

extension GlassCtx on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color get fg => isDark ? Colors.white : const Color(0xFF0A0A0A);
  Color get fgMuted => isDark ? const Color(0xFF8E8E93) : const Color(0xFF6E6E73);
  Color get bg => isDark ? Colors.black : Colors.white;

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
    this.blur = 22,
    this.padding = EdgeInsets.zero,
    this.margin = EdgeInsets.zero,
    this.strength = 1,
    this.shadow = true,
    this.tint,
  });
  final Widget child;
  final double radius;
  final double blur;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry margin;
  final double strength;
  final bool shadow;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final dark = context.isDark;
    final br = BorderRadius.circular(radius);
    final s = strength.clamp(0.0, 2.0);
    final colors = tint != null
        ? [tint!.withValues(alpha: 0.55), tint!.withValues(alpha: 0.35)]
        : dark
            ? [Colors.white.withValues(alpha: 0.105 * s), Colors.white.withValues(alpha: 0.045 * s)]
            : [
                const Color(0xFFFFFFFF).withValues(alpha: (0.80 * s).clamp(0.0, 1.0)),
                const Color(0xFFF2F2F5).withValues(alpha: (0.72 * s).clamp(0.0, 1.0)),
              ];
    return Padding(
      padding: margin,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: br,
          boxShadow: shadow && !dark
              ? [
                  BoxShadow(color: Colors.black.withValues(alpha: 0.07), blurRadius: 22, offset: const Offset(0, 8)),
                  BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 2, offset: const Offset(0, 1)),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: br,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: br,
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors),
              ),
              child: CustomPaint(
                foregroundPainter: _GlassRimPainter(radius: radius, dark: dark),
                child: Padding(padding: padding, child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shishaning 3D qirrasi: yuqori qismida yorug' aks, chegarasi yuqoridan pastga so'nadi
class _GlassRimPainter extends CustomPainter {
  _GlassRimPainter({required this.radius, required this.dark});
  final double radius;
  final bool dark;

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
          colors: [Colors.white.withValues(alpha: dark ? 0.07 : 0.55), Colors.white.withValues(alpha: 0)],
        ).createShader(Rect.fromLTWH(0, 0, size.width, glossH)),
    );
    canvas.restore();

    // qirra: yuqorisi yorqin, pasti xira
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? [Colors.white.withValues(alpha: 0.26), Colors.white.withValues(alpha: 0.08), Colors.white.withValues(alpha: 0.12)]
              : [Colors.white, Colors.black.withValues(alpha: 0.06), Colors.black.withValues(alpha: 0.10)],
          stops: const [0, 0.6, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_GlassRimPainter old) => old.dark != dark || old.radius != radius;
}

/// Yuqori kontrastli 3D shisha: qorong'ida "oq marvarid", yorug'da "tutunli qora" shisha.
/// Asosiy tugmalar, tanlangan tablar va yaratish tugmasi uchun.
class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    this.child,
    this.radius = 999,
    this.circle = false,
    this.padding = EdgeInsets.zero,
    this.width,
    this.height,
    this.shadow = true,
  });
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
          colors: dark
              ? const [Color(0xFFFFFFFF), Color(0xFFE6E6EA), Color(0xFFC4C4CA)]
              : const [Color(0xFF48484E), Color(0xFF1C1C1F), Color(0xFF050506)],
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
    final gloss = RRect.fromRectAndRadius(
      Rect.fromLTWH(1.5, 1.5, size.width - 3, size.height * 0.48),
      Radius.circular(math.max(0, r - 1.5)),
    );
    canvas.drawRRect(
      gloss,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.white.withValues(alpha: dark ? 0.85 : 0.22), Colors.white.withValues(alpha: 0)],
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
          colors: [Colors.white.withValues(alpha: dark ? 0.55 : 0.14), Colors.white.withValues(alpha: 0)],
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

/// Tanlanadigan element (tab, rejim): tanlanganda ostida 3D shisha paydo bo'ladi
class SelectPill extends StatelessWidget {
  const SelectPill({
    super.key,
    required this.selected,
    required this.child,
    this.radius = 999,
    this.padding = EdgeInsets.zero,
    this.height,
    this.solid = true,
  });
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
      child: Stack(alignment: Alignment.center, children: [
        Positioned.fill(
          child: AnimatedOpacity(
            opacity: selected ? 1 : 0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            child: solid ? GlassPill(radius: radius) : Glass(radius: radius, shadow: false, strength: 1.7, blur: 0, child: const SizedBox.expand()),
          ),
        ),
        Padding(padding: padding, child: child),
      ]),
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
    final text = Row(mainAxisSize: MainAxisSize.min, children: [
      if (dot != null) ...[
        Container(width: 7, height: 7, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        const SizedBox(width: 5),
      ],
      Text(label,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: solid ? context.onPill : context.fg)),
    ]);
    const pad = EdgeInsets.symmetric(horizontal: 9, vertical: 4);
    if (solid) return GlassPill(radius: 10, padding: pad, shadow: false, child: text);
    return Glass(radius: 10, shadow: false, strength: 1.4, padding: pad, child: text);
  }
}

class GlassTopBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassTopBar({super.key, this.title, this.leading, this.actions = const [], this.titleWidget, this.back = true});
  final String? title;
  final Widget? titleWidget;
  final Widget? leading;
  final List<Widget> actions;
  final bool back;

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) {
    final canPop = back && Navigator.of(context).canPop();
    return SafeArea(
      bottom: false,
      child: Glass(
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 0),
        radius: 26,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: SizedBox(
          height: 52,
          child: Row(children: [
            if (leading != null)
              leading!
            else if (canPop)
              GlassIconButton(icon: Icons.arrow_back_ios_new_rounded, onTap: () => Navigator.of(context).maybePop())
            else
              const SizedBox(width: 10),
            const SizedBox(width: 4),
            Expanded(
              child: titleWidget ??
                  Text(title ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: context.fg)),
            ),
            ...actions,
          ]),
        ),
      ),
    );
  }
}

class GlassIconButton extends StatelessWidget {
  const GlassIconButton({super.key, required this.icon, this.onTap, this.color, this.size = 24, this.badge = 0});
  final IconData icon;
  final VoidCallback? onTap;
  final Color? color;
  final double size;
  final int badge;
  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 24,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
          Icon(icon, size: size, color: color ?? context.fg),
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
                child: Text(badge > 99 ? '99+' : '$badge',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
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
    this.height = 48,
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
  bool _down = false;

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
            child: Text(w.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, letterSpacing: -0.1, color: color)),
          ),
        ],
      ],
    );
    final body = SizedBox(
      height: w.height,
      child: Padding(padding: EdgeInsets.symmetric(horizontal: solid ? 18 : 16), child: content),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: w.label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: enabled ? w.onTap : null,
        child: AnimatedScale(
          scale: _down ? 0.97 : 1,
          duration: const Duration(milliseconds: 120),
          child: AnimatedOpacity(
            opacity: w.onTap == null ? 0.45 : (_down ? 0.85 : 1),
            duration: const Duration(milliseconds: 120),
            child: solid
                ? GlassPill(radius: w.height / 2, child: body)
                : Glass(radius: w.height / 2, shadow: false, strength: 1.3, child: body),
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
    this.radius = 18,
  });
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
      child: Row(children: [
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
            style: TextStyle(color: context.fg, fontSize: 15),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: context.fgMuted),
              border: InputBorder.none,
              counterText: '',
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              isDense: true,
            ),
          ),
        ),
        ?suffix,
      ]),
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
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.04 * size,
        color: context.fg,
        height: 1.1,
      ),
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
    return CachedNetworkImage(
      imageUrl: url,
      fit: fit,
      width: width,
      height: height,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, _) => ph,
      errorWidget: (_, _, _) => Container(
        width: width,
        height: height,
        color: context.isDark ? Colors.white10 : Colors.black12,
        child: Icon(Icons.broken_image_outlined, color: context.fgMuted),
      ),
    );
  }
}

/// Avatar: story bo'lsa atrofida gradient halqa (ko'rilmagan) yoki kulrang (ko'rilgan)
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.user, this.size = 40, this.ring, this.onTap, this.closeFriends = false});
  final User? user;
  final double size;

  /// null bo'lsa user.story dan olinadi
  final String? ring;
  final VoidCallback? onTap;
  final bool closeFriends;

  @override
  Widget build(BuildContext context) {
    final u = user;
    final ringState = ring ?? u?.story ?? 'none';
    final inner = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: (u != null && u.avatar.isNotEmpty)
            ? NetImage(u.avatar)
            : Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: context.isDark
                        ? const [Color(0xFF3A3A3C), Color(0xFF1C1C1E)]
                        : const [Color(0xFFEDEDF0), Color(0xFFD8D8DD)],
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  (u?.username.isNotEmpty ?? false) ? u!.username[0].toUpperCase() : '?',
                  style: TextStyle(
                    color: context.isDark ? Colors.white : const Color(0xFF3A3A3C),
                    fontWeight: FontWeight.w700,
                    fontSize: size * 0.42,
                  ),
                ),
              ),
      ),
    );
    Widget w = inner;
    if (ringState != 'none') {
      final gap = size * 0.06 + 1;
      final stroke = size * 0.05 + 1.2;
      w = Container(
        padding: EdgeInsets.all(stroke),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: ringState == 'unseen' ? (closeFriends ? Brand.closeFriends : storyRing(context)) : null,
          color: ringState == 'seen' ? (context.isDark ? Colors.white24 : Colors.black12) : null,
        ),
        child: Container(
          padding: EdgeInsets.all(gap),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: context.bg,
          ),
          child: inner,
        ),
      );
    }
    if (onTap == null) return w;
    return GestureDetector(onTap: onTap, child: w);
  }
}

class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key, this.size = 14});
  final double size;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 3),
        child: Icon(Icons.verified_rounded, size: size, color: Brand.verified),
      );
}

/// Ko'rilmagan story halqasi: xrom (metall) monoxrom gradient
Gradient storyRing(BuildContext context) => SweepGradient(
      colors: context.isDark
          ? const [Colors.white, Color(0xFF8E8E93), Colors.white, Color(0xFFB0B0B5), Colors.white]
          : const [Color(0xFF0A0A0A), Color(0xFF6E6E73), Color(0xFF0A0A0A), Color(0xFF48484A), Color(0xFF0A0A0A)],
    );

/// Pastdan chiqadigan shisha panel
Future<T?> showGlassSheet<T>(BuildContext context, Widget Function(BuildContext) builder, {bool full = false}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: context.isDark ? 0.6 : 0.25),
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * (full ? 0.92 : 0.85)),
        child: Glass(
          radius: 30,
          blur: 30,
          strength: 1.3,
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 5,
              decoration: BoxDecoration(
                color: ctx.isDark ? Colors.white30 : Colors.black26,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            Flexible(child: builder(ctx)),
          ]),
        ),
      ),
    ),
  );
}

/// Amallar ro'yxati (iOS action sheet uslubida)
class SheetAction {
  const SheetAction(this.label, this.icon, this.onTap, {this.danger = false});
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool danger;
}

Future<void> showActions(BuildContext context, List<SheetAction> actions) {
  return showGlassSheet(context, (ctx) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final a in actions)
            ListTile(
              leading: Icon(a.icon, color: a.danger ? Brand.like : ctx.fg),
              title: Text(a.label,
                  style: TextStyle(color: a.danger ? Brand.like : ctx.fg, fontWeight: FontWeight.w600)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              onTap: () {
                Navigator.pop(ctx);
                a.onTap();
              },
            ),
        ]),
      ),
    );
  });
}

Future<bool> confirmDialog(BuildContext context, String title, String ok, String cancel, {bool danger = true}) async {
  final r = await showGlassSheet<bool>(context, (ctx) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(title,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: ctx.fg)),
          const SizedBox(height: 18),
          GlassButton(label: ok, primary: !danger, danger: danger, onTap: () => Navigator.pop(ctx, true)),
          const SizedBox(height: 10),
          GlassButton(label: cancel, primary: false, onTap: () => Navigator.pop(ctx, false)),
        ]),
      ),
    );
  });
  return r ?? false;
}

void toast(BuildContext context, String text) {
  final m = ScaffoldMessenger.maybeOf(context);
  m?.hideCurrentSnackBar();
  m?.showSnackBar(SnackBar(
    behavior: SnackBarBehavior.floating,
    backgroundColor: Colors.transparent,
    elevation: 0,
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 100),
    content: Glass(
      radius: 18,
      strength: 1.4,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text(text, style: TextStyle(color: context.fg, fontWeight: FontWeight.w600)),
    ),
  ));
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
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Glass(
            radius: 40,
            padding: const EdgeInsets.all(20),
            child: Icon(icon, size: 40, color: context.fg),
          ),
          const SizedBox(height: 16),
          Text(title,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: context.fg)),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Text(subtitle!, textAlign: TextAlign.center, style: TextStyle(color: context.fgMuted)),
          ],
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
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
