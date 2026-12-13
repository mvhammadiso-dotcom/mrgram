// ignore_for_file: prefer_initializing_formals

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Liquid glass parametrlari (namunadagi bilan bir xil nomlar).
/// O'lchamlar mantiqiy px'da (dp), shaderga yuborishda fizik px'ga o'tkaziladi.
@immutable
class LiquidGlassStyle {
  const LiquidGlassStyle({
    this.glassThickness = 26,
    this.bezelWidth = 18,
    this.ior = 1.5,
    this.scaleRatio = 1,
    this.blur = 1.2,
    this.specularOpacity = 0.75,
    this.specularSat = 1.6,
    this.tint = const Color(0x00000000),
    this.innerShadow = const Color(0x00000000),
    this.innerShadowBlur = 10,
    this.innerShadowSpread = 0,
    this.rimWidth = 1.2,
  });

  final double glassThickness;
  final double bezelWidth;
  final double ior;
  final double scaleRatio;
  final double blur;
  final double specularOpacity;
  final double specularSat;

  /// tintColor + tintOpacity (alpha)
  final Color tint;

  /// innerShadow rangi va shaffofligi
  final Color innerShadow;
  final double innerShadowBlur;
  final double innerShadowSpread;

  /// qirradagi yorqin chiziq kengligi
  final double rimWidth;

  /// Suzuvchi panellar: pastki menyu, tugmalar, oynalar
  static LiquidGlassStyle panel(bool dark, {double strength = 1}) => dark
      // qora (AMOLED) fonda ham shisha ko'rinsin: yengil oq tus, yorug' ichki qirra va yaltiroq chet
      ? LiquidGlassStyle(
          tint: Colors.white.withValues(alpha: (0.075 * strength).clamp(0.0, 0.3)),
          innerShadow: Colors.white.withValues(alpha: 0.16),
          innerShadowBlur: 9,
          specularOpacity: 1,
          rimWidth: 1.4,
        )
      : LiquidGlassStyle(
          tint: Colors.white.withValues(alpha: (0.30 * strength).clamp(0.0, 0.95)),
          innerShadow: Colors.black.withValues(alpha: 0.05),
          specularOpacity: 0.9,
        );

  /// Kichik shisha (yuqoridagi tugmalar)
  static LiquidGlassStyle button(bool dark, {double strength = 1}) {
    final s = panel(dark, strength: strength);
    return LiquidGlassStyle(
      glassThickness: 22,
      bezelWidth: 12,
      blur: 0.9,
      tint: dark ? Colors.white.withValues(alpha: (0.10 * strength).clamp(0.0, 0.35)) : s.tint,
      innerShadow: s.innerShadow,
      innerShadowBlur: 7,
      specularOpacity: s.specularOpacity,
      rimWidth: s.rimWidth,
    );
  }

  /// Pastki menyudagi tanlangan bo'lim "linzasi" (Switcher Glass)
  static LiquidGlassStyle switcher(bool dark) => LiquidGlassStyle(
    glassThickness: 16,
    bezelWidth: 12,
    blur: 0,
    tint: dark ? Colors.white.withValues(alpha: 0.12) : Colors.black.withValues(alpha: 0.05),
    innerShadow: dark ? Colors.white.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.5),
    innerShadowBlur: 6,
    specularOpacity: 1,
  );

  /// Menyuda bosib ko'tarilgan "tomchi": tiniq, qalin qirrali linza (ostidagi belgilar qirrada sinadi)
  static LiquidGlassStyle droplet(bool dark) => LiquidGlassStyle(
    glassThickness: 30,
    bezelWidth: 16,
    ior: 1.6,
    blur: 0,
    tint: dark ? Colors.white.withValues(alpha: 0.05) : Colors.white.withValues(alpha: 0.14),
    innerShadow: Colors.white.withValues(alpha: dark ? 0.16 : 0.55),
    innerShadowBlur: 8,
    specularOpacity: 1,
    rimWidth: 1.6,
  );

  @override
  bool operator ==(Object other) =>
      other is LiquidGlassStyle &&
      other.glassThickness == glassThickness &&
      other.bezelWidth == bezelWidth &&
      other.ior == ior &&
      other.scaleRatio == scaleRatio &&
      other.blur == blur &&
      other.specularOpacity == specularOpacity &&
      other.specularSat == specularSat &&
      other.tint == tint &&
      other.innerShadow == innerShadow &&
      other.innerShadowBlur == innerShadowBlur &&
      other.innerShadowSpread == innerShadowSpread &&
      other.rimWidth == rimWidth;

  @override
  int get hashCode => Object.hash(
    glassThickness,
    bezelWidth,
    ior,
    scaleRatio,
    blur,
    specularOpacity,
    specularSat,
    tint,
    innerShadow,
    innerShadowBlur,
    innerShadowSpread,
    rimWidth,
  );
}

/// Haqiqiy suyuq shisha: orqa fon shishada sinadi. Tez ishlashi uchun suzuvchi bo'laklar (menyu,
/// yuqori tugmalar) bitta umumiy orqa fon nusxasidan foydalanadi — kadrda bir marta o'qiladi.
/// Katta oynalar (pastdan chiqadigan) va kamera ustidagilar oddiy shisha bo'ladi.
/// Sozlamalardan o'chirsa bo'ladi: unda shisha orqa fonni umuman o'qimaydi.
final liquidGlassOn = ValueNotifier<bool>(true);

/// Shu ostidagi shishalar doim oddiy: kamera yoki video ustida har kadrda qayta hisoblanmasin
class PlainGlassScope extends InheritedWidget {
  const PlainGlassScope({super.key, required super.child, this.plain = true});

  /// false — bu qism ichida yana haqiqiy liquid glass (yuqoridagi oddiy shisha bekor qilinadi)
  final bool plain;
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<PlainGlassScope>()?.plain ?? false;
  @override
  bool updateShouldNotify(PlainGlassScope oldWidget) => oldWidget.plain != plain;
}

/// Shader faqat Impeller'da ishlaydi (Android/iOS). Webda oddiy xira shisha qoladi.
class LiquidGlassShader {
  LiquidGlassShader._();
  static ui.FragmentProgram? _program;
  static bool get available => _program != null;

  static Future<void> init() async {
    if (_program != null || !ui.ImageFilter.isShaderFilterSupported) return;
    try {
      _program = await ui.FragmentProgram.fromAsset('assets/shaders/liquid_glass.frag');
    } catch (e) {
      debugPrint('liquid glass shader yuklanmadi: $e');
    }
  }
}

/// Bolasini haqiqiy liquid glass ichiga joylaydi: orqa fon qirralarda sinadi.
/// Shisha shakli — yumaloq burchakli to'rtburchak (radius).
class LiquidGlassClip extends SingleChildRenderObjectWidget {
  const LiquidGlassClip({super.key, required this.radius, required this.style, this.backdropKey, super.child});
  final double radius;
  final LiquidGlassStyle style;
  final BackdropKey? backdropKey;

  @override
  RenderLiquidGlass createRenderObject(BuildContext context) =>
      RenderLiquidGlass(radius: radius, style: style, devicePixelRatio: MediaQuery.devicePixelRatioOf(context), backdropKey: backdropKey);

  @override
  void updateRenderObject(BuildContext context, RenderLiquidGlass renderObject) {
    renderObject
      ..radius = radius
      ..style = style
      ..devicePixelRatio = MediaQuery.devicePixelRatioOf(context)
      ..backdropKey = backdropKey;
  }
}

class RenderLiquidGlass extends RenderProxyBox {
  RenderLiquidGlass({required double radius, required LiquidGlassStyle style, required double devicePixelRatio, BackdropKey? backdropKey})
    : _radius = radius,
      _style = style,
      _dpr = devicePixelRatio,
      _backdropKey = backdropKey;

  final ui.FragmentShader _shader = LiquidGlassShader._program!.fragmentShader();
  final _clipHandle = LayerHandle<ClipRRectLayer>();
  Matrix4? _paintedTransform;
  bool _paintedFallback = false;

  double _radius;
  set radius(double v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  LiquidGlassStyle _style;
  set style(LiquidGlassStyle v) {
    if (v == _style) return;
    _style = v;
    markNeedsPaint();
  }

  double _dpr;
  set devicePixelRatio(double v) {
    if (v == _dpr) return;
    _dpr = v;
    markNeedsPaint();
  }

  BackdropKey? _backdropKey;
  set backdropKey(BackdropKey? v) {
    if (v == _backdropKey) return;
    _backdropKey = v;
    markNeedsPaint();
  }

  // --- joy o'zgarishini kuzatish ---
  // Ota-ona qatlami (sahifa o'tishi, oyna chiqishi) shishani qayta chizmasdan siljitishi mumkin.
  // Shunda shader eski joyni sindirib qolmasligi uchun har kadrdan keyin joy tekshiriladi.
  static final _active = <RenderLiquidGlass>{};
  static bool _callbackAdded = false;

  static void _afterFrame(Duration _) {
    for (final r in _active) {
      r._checkMoved();
    }
  }

  void _checkMoved() {
    if (!attached || _paintedTransform == null) return;
    // har kadrda arzon tekshiruv: joy o'zgardimi. Daraxt bo'ylab yurish faqat effekt tugashini kutayotganda.
    if (getTransformTo(null) != _paintedTransform) {
      markNeedsPaint();
    } else if (_paintedFallback && !_insideLayerEffect()) {
      markNeedsPaint();
    }
  }

  /// Shaffoflik animatsiyasi (oyna paydo bo'lishi) yoki niqob ichida shader orqa fonni
  /// ko'ra olmaydi (Impeller cheklovi) — o'sha qisqa vaqtda oddiy xira shisha chiziladi.
  bool _insideLayerEffect() {
    RenderObject? p = parent;
    while (p != null) {
      if (p is RenderOpacity && p.opacity < 1) return true;
      if (p is RenderAnimatedOpacityMixin && p.opacity.value < 1) return true;
      if (p is RenderShaderMask || p is RenderSliverOpacity) return true;
      p = p.parent;
    }
    return false;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _active.add(this);
    if (!_callbackAdded) {
      _callbackAdded = true;
      SchedulerBinding.instance.addPersistentFrameCallback(_afterFrame);
    }
  }

  @override
  void detach() {
    _active.remove(this);
    super.detach();
  }

  @override
  void dispose() {
    _clipHandle.layer = null;
    _shader.dispose();
    super.dispose();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final m = getTransformTo(null);
    _paintedTransform = m;
    _paintedFallback = _insideLayerEffect();
    if (_paintedFallback) return _paintFallback(context, offset);
    final tl = MatrixUtils.transformPoint(m, Offset.zero);
    final br = MatrixUtils.transformPoint(m, size.bottomRight(Offset.zero));
    final scale = size.width > 0 ? (br.dx - tl.dx) / size.width : 1.0;
    final px = _dpr * scale;
    final s = _style;
    var i = 2; // 0-1: uSize (dvigatel beradi)
    void f(double v) => _shader.setFloat(i++, v);
    // uRect
    f(tl.dx * _dpr);
    f(tl.dy * _dpr);
    f((br.dx - tl.dx) * _dpr);
    f((br.dy - tl.dy) * _dpr);
    // uShape
    f(_radius * px);
    f(s.bezelWidth * px);
    f(s.glassThickness * px);
    f(s.ior);
    // uOptics
    f(s.scaleRatio);
    f(s.blur * px);
    f(s.specularOpacity);
    f(s.specularSat);
    // uTint
    f(s.tint.r);
    f(s.tint.g);
    f(s.tint.b);
    f(s.tint.a);
    // uInner
    f(s.innerShadow.r);
    f(s.innerShadow.g);
    f(s.innerShadow.b);
    f(s.innerShadow.a);
    // uInnerGeo
    f(s.innerShadowBlur * px);
    f(s.innerShadowSpread * px);
    f(s.rimWidth * px);
    f(_dpr);

    // har chizishda yangi qatlam: forma qiymatlari yangilangani dvigatelga albatta yetib boradi
    final filterLayer = BackdropFilterLayer(filter: ui.ImageFilter.shader(_shader))..backdropKey = _backdropKey;
    final r = Radius.circular(_radius);
    _clipHandle.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      RRect.fromRectAndRadius(Offset.zero & size, r),
      (context, offset) => context.pushLayer(filterLayer, super.paint, offset),
      oldLayer: _clipHandle.layer,
    );
  }

  void _paintFallback(PaintingContext context, Offset offset) {
    final s = _style;
    final layer = BackdropFilterLayer(filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14, tileMode: TileMode.mirror))..backdropKey = _backdropKey;
    final rrect = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(_radius));
    _clipHandle.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      rrect,
      (context, offset) => context.pushLayer(layer, (context, offset) {
        final dark = s.tint.computeLuminance() < 0.5;
        context.canvas.drawRect(offset & size, Paint()..color = dark ? const Color(0x4D1C1C1E) : const Color(0x99FFFFFF));
        super.paint(context, offset);
      }, offset),
      oldLayer: _clipHandle.layer,
    );
  }
}
