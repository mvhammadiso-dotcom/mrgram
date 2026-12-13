import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/i18n.dart';

/// Story qatlamlari: matn, chizma, @mention, havola, so'rovnoma, savol.
/// Hammasi 9:16 "kanvas"ga nisbatan saqlanadi (x, y — 0..1), shuning uchun
/// har qanday telefonda media bilan bir xil joyda turadi.
class StoryLayer {
  StoryLayer(this.j);
  StoryLayer.text(String text, {String color = '#FFFFFF', int bg = 0, int font = 0})
    : j = {'t': 'text', 'text': text, 'color': color, 'bg': bg, 'font': font, 'align': 0, 'x': 0.5, 'y': 0.42, 's': 1.0, 'r': 0.0};
  StoryLayer.mention(String username) : j = {'t': 'mention', 'username': username, 'x': 0.5, 'y': 0.55, 's': 1.0, 'r': 0.0};
  StoryLayer.link(String url, String label) : j = {'t': 'link', 'url': url, 'label': label, 'x': 0.5, 'y': 0.62, 's': 1.0, 'r': 0.0};
  StoryLayer.poll(String q, List<String> opts) : j = {'t': 'poll', 'q': q, 'opts': opts, 'x': 0.5, 'y': 0.6, 's': 1.0, 'r': 0.0};
  StoryLayer.question(String q) : j = {'t': 'question', 'q': q, 'x': 0.5, 'y': 0.6, 's': 1.0, 'r': 0.0};
  StoryLayer.draw(String color, double w, {bool neon = false}) : j = {'t': 'draw', 'color': color, 'w': w, 'neon': neon, 'pts': <double>[]};

  final Map<String, dynamic> j;

  String get t => '${j['t']}';
  double _d(String k, double d) => (j[k] as num?)?.toDouble() ?? d;
  double get x => _d('x', 0.5);
  double get y => _d('y', 0.5);
  double get s => _d('s', 1);
  double get r => _d('r', 0);
  set x(double v) => j['x'] = v.clamp(0.0, 1.0);
  set y(double v) => j['y'] = v.clamp(0.0, 1.0);
  set s(double v) => j['s'] = v.clamp(0.25, 5.5);
  set r(double v) => j['r'] = v;
  String get text => '${j['text'] ?? ''}';
  set text(String v) => j['text'] = v;
  Color get color => parseHex('${j['color'] ?? '#FFFFFF'}');
  String get colorHex => '${j['color'] ?? '#FFFFFF'}';
  set colorHex(String v) => j['color'] = v;
  int get bg => (j['bg'] as num?)?.toInt() ?? 0;
  set bg(int v) => j['bg'] = v;
  int get font => (j['font'] as num?)?.toInt() ?? 0;
  set font(int v) => j['font'] = v;
  int get align => (j['align'] as num?)?.toInt() ?? 0;
  set align(int v) => j['align'] = v;
  String get username => '${j['username'] ?? ''}';

  /// matndagi @nik bilan belgilanganlar (server tekshirib qo'yadi)
  List<String> get mentions => ((j['mentions'] as List?) ?? const []).map((e) => '$e').toList();
  String get url => '${j['url'] ?? ''}';
  String get label => '${j['label'] ?? ''}';
  String get q => '${j['q'] ?? ''}';
  List<String> get opts => ((j['opts'] as List?) ?? const []).map((e) => '$e').toList();
  int? get my => (j['my'] as num?)?.toInt();
  List<int>? get counts => (j['counts'] as List?)?.map((e) => (e as num).toInt()).toList();
  double get w => _d('w', 0.01);
  bool get neon => j['neon'] == true;
  List<double> get pts => ((j['pts'] as List?) ?? const []).map((e) => (e as num).toDouble()).toList();

  /// chizish paytida nuqta qo'shish (mutable ro'yxat)
  void addPoint(double px, double py) {
    final l = j['pts'] is List<double> ? j['pts'] as List<double> : (j['pts'] = pts);
    l
      ..add(double.parse(px.clamp(0.0, 1.0).toStringAsFixed(4)))
      ..add(double.parse(py.clamp(0.0, 1.0).toStringAsFixed(4)));
  }

  Map<String, dynamic> toJson() => Map.of(j)..removeWhere((k, _) => k == 'my' || k == 'counts');
}

Color parseHex(String h) {
  var s = h.replaceFirst('#', '');
  if (s.length == 6) s = 'FF$s';
  return Color(int.tryParse(s, radix: 16) ?? 0xFFFFFFFF);
}

String toHex(Color c) {
  String two(double v) => (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${two(c.r)}${two(c.g)}${two(c.b)}'.toUpperCase();
}

/// Story uchun ranglar palitrasi
const storyPalette = <Color>[
  Colors.white,
  Colors.black,
  Color(0xFFFF3B30),
  Color(0xFFFF9500),
  Color(0xFFFFCC00),
  Color(0xFF34C759),
  Color(0xFF00E5B0),
  Color(0xFF00B8FF),
  Color(0xFF3A63FF),
  Color(0xFF8A3DFF),
  Color(0xFFFF2D92),
];

const _aurora = [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF), Color(0xFF8A3DFF)];

/// Qatlamlar "dizayn" o'lchami: 360 kenglikdagi kanvasda chiziladi, so'ng kattalashtiriladi
const double storyDesignWidth = 360;

/// 9:16 kanvas: ekranni to'liq qoplaydi (ortiqchasi chetlardan kesiladi).
/// [builder] kanvas o'lchamini oladi.
class StoryCanvas extends StatelessWidget {
  const StoryCanvas({super.key, required this.builder});
  final Widget Function(BuildContext context, Size canvas) builder;

  static Size sizeFor(Size screen) {
    const ar = 9 / 16;
    return screen.width / screen.height > ar ? Size(screen.width, screen.width / ar) : Size(screen.height * ar, screen.height);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final size = sizeFor(Size(c.maxWidth, c.maxHeight));
        return ClipRect(
          child: OverflowBox(
            minWidth: size.width,
            maxWidth: size.width,
            minHeight: size.height,
            maxHeight: size.height,
            child: SizedBox.fromSize(size: size, child: builder(context, size)),
          ),
        );
      },
    );
  }
}

TextStyle storyFont(int font, {double size = 28, Color color = Colors.white, FontWeight weight = FontWeight.w800}) {
  final family = switch (font) {
    1 => 'serif',
    2 => 'monospace',
    3 => 'cursive',
    _ => null,
  };
  return TextStyle(
    fontFamily: family,
    fontSize: size,
    height: 1.18,
    color: color,
    fontWeight: font == 3 ? FontWeight.w600 : weight,
    letterSpacing: font == 2 ? -0.5 : -0.2,
  );
}

/// Bitta (chizmadan boshqa) qatlamni kanvasdagi joyida ko'rsatish
class PlacedLayer extends StatelessWidget {
  const PlacedLayer({super.key, required this.layer, required this.canvas, required this.child});
  final StoryLayer layer;
  final Size canvas;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const box = 1400.0;
    return Positioned(
      left: layer.x * canvas.width - box / 2,
      top: layer.y * canvas.height - box / 2,
      width: box,
      height: box,
      child: Center(
        child: Transform.rotate(
          angle: layer.r,
          child: Transform.scale(scale: layer.s * canvas.width / storyDesignWidth, child: child),
        ),
      ),
    );
  }
}

final _mentionRe = RegExp(r'@[A-Za-z0-9._]{2,30}');

/// Matn qatlami
class StoryTextLayer extends StatelessWidget {
  const StoryTextLayer({super.key, required this.layer});
  final StoryLayer layer;

  @override
  Widget build(BuildContext context) {
    final c = layer.color;
    final light = c.computeLuminance() > 0.5;
    final fg = layer.bg == 1 ? (light ? Colors.black : Colors.white) : c;
    final align = switch (layer.align) {
      1 => TextAlign.left,
      2 => TextAlign.right,
      _ => TextAlign.center,
    };
    final style = storyFont(layer.font, color: fg).copyWith(
      shadows: layer.bg == 0 ? const [Shadow(color: Color(0x66000000), blurRadius: 6, offset: Offset(0, 1))] : null,
    );
    // @nik — tagiga chizilgan (bosilsa o'sha odam profili)
    final spans = <TextSpan>[];
    var last = 0;
    for (final m in _mentionRe.allMatches(layer.text)) {
      if (m.start > last) spans.add(TextSpan(text: layer.text.substring(last, m.start)));
      spans.add(
        TextSpan(
          text: m.group(0),
          style: TextStyle(decoration: TextDecoration.underline, decorationColor: fg, decorationThickness: 2),
        ),
      );
      last = m.end;
    }
    if (last < layer.text.length) spans.add(TextSpan(text: layer.text.substring(last)));
    final text = Text.rich(
      TextSpan(children: spans),
      textAlign: align,
      style: style,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: layer.bg == 0
          ? text
          : Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: layer.bg == 1 ? c : Colors.black.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(10)),
              child: text,
            ),
    );
  }
}

/// @mention stikeri
class StoryMentionLayer extends StatelessWidget {
  const StoryMentionLayer({super.key, required this.layer});
  final StoryLayer layer;
  @override
  Widget build(BuildContext context) => _whitePill(
    ShaderMask(
      blendMode: BlendMode.srcIn,
      shaderCallback: (r) => const LinearGradient(colors: _aurora).createShader(r),
      child: Text('@${layer.username.toUpperCase()}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.3)),
    ),
  );
}

/// Havola stikeri
class StoryLinkLayer extends StatelessWidget {
  const StoryLinkLayer({super.key, required this.layer});
  final StoryLayer layer;
  @override
  Widget build(BuildContext context) {
    final host = Uri.tryParse(layer.url)?.host.replaceFirst('www.', '') ?? layer.url;
    final label = layer.label.isNotEmpty ? layer.label : host;
    return _whitePill(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (r) => const LinearGradient(colors: _aurora).createShader(r),
            child: const Icon(Icons.link_rounded, size: 26),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: Text(
              label.toUpperCase(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Color(0xFF3A63FF), letterSpacing: -0.2),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _whitePill(Widget child) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
  decoration: BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(12),
    boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 12, offset: Offset(0, 4))],
  ),
  child: child,
);

/// So'rovnoma stikeri. [onVote] berilsa — bosish mumkin; natija [StoryLayer.counts] bo'lsa ko'rsatiladi.
class StoryPollLayer extends StatelessWidget {
  const StoryPollLayer({super.key, required this.layer, this.onVote});
  final StoryLayer layer;
  final ValueChanged<int>? onVote;

  @override
  Widget build(BuildContext context) {
    final counts = layer.counts;
    final total = counts?.fold<int>(0, (a, b) => a + b) ?? 0;
    final my = layer.my;
    return Container(
      width: 270,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (layer.q.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                layer.q,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.black, height: 1.2),
              ),
            ),
          for (var i = 0; i < layer.opts.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: _PollOption(
                text: layer.opts[i],
                fraction: counts == null || total == 0 ? null : counts[i] / total,
                showResult: counts != null,
                mine: my == i,
                onTap: onVote == null || my != null ? null : () => onVote!(i),
              ),
            ),
          if (counts != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                context.t('votes_n', {'n': '$total'}),
                style: const TextStyle(fontSize: 12, color: Color(0xFF8E8E93), fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}

class _PollOption extends StatelessWidget {
  const _PollOption({required this.text, required this.fraction, required this.showResult, required this.mine, this.onTap});
  final String text;
  final double? fraction;
  final bool showResult;
  final bool mine;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final f = fraction ?? 0;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 44,
        decoration: BoxDecoration(
          color: const Color(0xFFF2F2F7),
          borderRadius: BorderRadius.circular(12),
          border: mine ? Border.all(color: const Color(0xFF3A63FF), width: 2) : null,
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (showResult)
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: f),
                duration: const Duration(milliseconds: 700),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: v,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: _aurora.map((c) => c.withValues(alpha: mine ? 0.55 : 0.28)).toList()),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: showResult ? TextAlign.left : TextAlign.center,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.black),
                    ),
                  ),
                  if (showResult)
                    Text(
                      '${(f * 100).round()}%',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.black),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Savol stikeri. [onAnswer] — bosilganda javob yozish oynasi; [answers] — egasi uchun javoblar soni
class StoryQuestionLayer extends StatelessWidget {
  const StoryQuestionLayer({super.key, required this.layer, this.onTap, this.answers});
  final StoryLayer layer;
  final VoidCallback? onTap;
  final int? answers;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 260,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
              decoration: const BoxDecoration(gradient: LinearGradient(colors: _aurora)),
              child: Text(
                layer.q,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white, height: 1.2),
              ),
            ),
            Container(
              margin: const EdgeInsets.all(10),
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0xFFF2F2F7), borderRadius: BorderRadius.circular(10)),
              child: Text(
                answers != null ? context.t('answers_n', {'n': '$answers'}) : context.t('type_answer'),
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: answers != null ? Colors.black : const Color(0xFF8E8E93)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Barcha chizmalarni (bitta CustomPaint) chizish
class StrokesPainter extends CustomPainter {
  StrokesPainter(this.strokes, {this.repaintKey = 0});
  final List<StoryLayer> strokes;
  final int repaintKey;

  @override
  void paint(Canvas canvas, Size size) {
    for (final l in strokes) {
      final p = l.pts;
      if (p.length < 2) continue;
      final path = Path()..moveTo(p[0] * size.width, p[1] * size.height);
      if (p.length == 2) {
        path.lineTo(p[0] * size.width + 0.1, p[1] * size.height);
      } else {
        // silliq egri chiziq: o'rtacha nuqtalar orqali
        for (var i = 2; i + 3 < p.length; i += 2) {
          final cx = p[i] * size.width, cy = p[i + 1] * size.height;
          final nx = p[i + 2] * size.width, ny = p[i + 3] * size.height;
          path.quadraticBezierTo(cx, cy, (cx + nx) / 2, (cy + ny) / 2);
        }
        path.lineTo(p[p.length - 2] * size.width, p[p.length - 1] * size.height);
      }
      final width = l.w * size.width;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = width;
      if (l.neon) {
        canvas.drawPath(
          path,
          paint
            ..color = l.color
            ..strokeWidth = width * 2.2
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, math.max(2, width * 0.9)),
        );
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = width * 0.55
            ..color = Color.lerp(l.color, Colors.white, 0.75)!,
        );
      } else {
        canvas.drawPath(path, paint..color = l.color);
      }
    }
  }

  @override
  bool shouldRepaint(StrokesPainter old) => true;
}

/// Ko'rish rejimi: barcha qatlamlar (story ko'rish ekranida)
class StoryLayersView extends StatelessWidget {
  const StoryLayersView({
    super.key,
    required this.layers,
    required this.canvas,
    this.onVote,
    this.onQuestion,
    this.onMention,
    this.onMentions,
    this.onLink,
    this.answers,
  });
  final List<StoryLayer> layers;
  final Size canvas;
  final ValueChanged<int>? onVote;
  final VoidCallback? onQuestion;
  final ValueChanged<String>? onMention;

  /// matnda bir nechta odam belgilangan — ro'yxat (story to'xtab turadi)
  final ValueChanged<List<String>>? onMentions;
  final ValueChanged<String>? onLink;
  final int? answers;

  @override
  Widget build(BuildContext context) {
    final strokes = layers.where((l) => l.t == 'draw').toList();
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (strokes.isNotEmpty)
          Positioned.fill(
            child: IgnorePointer(child: CustomPaint(painter: StrokesPainter(strokes))),
          ),
        for (final l in layers)
          if (l.t != 'draw')
            PlacedLayer(
              layer: l,
              canvas: canvas,
              child: switch (l.t) {
                'text' when l.mentions.isNotEmpty && onMention != null => GestureDetector(
                  onTap: () => l.mentions.length == 1 || onMentions == null ? onMention!(l.mentions.first) : onMentions!(l.mentions),
                  child: StoryTextLayer(layer: l),
                ),
                'text' => IgnorePointer(child: StoryTextLayer(layer: l)),
                'mention' => GestureDetector(
                  onTap: onMention == null ? null : () => onMention!(l.username),
                  child: StoryMentionLayer(layer: l),
                ),
                'link' => GestureDetector(
                  onTap: onLink == null ? null : () => onLink!(l.url),
                  child: StoryLinkLayer(layer: l),
                ),
                'poll' => StoryPollLayer(layer: l, onVote: onVote),
                'question' => StoryQuestionLayer(layer: l, onTap: onQuestion, answers: answers),
                _ => const SizedBox.shrink(),
              },
            ),
      ],
    );
  }
}
