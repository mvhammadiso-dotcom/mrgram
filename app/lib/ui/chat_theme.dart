import 'package:material_ui/material_ui.dart';

import 'glass.dart';

// ============================================================================
// Chat mavzusi
// ============================================================================

/// Chat mavzulari: o'z xabarlarim pufagi rangi (ikkala tomonda bir xil tanlanadi). '' — oddiy (oq/qora)
const kChatThemes = <String, List<Color>>{
  'aurora': [Color(0xFF00E5B0), Color(0xFF00B8FF), Color(0xFF3A63FF)],
  'ocean': [Color(0xFF00B8FF), Color(0xFF3A63FF)],
  'violet': [Color(0xFF8A3DFF), Color(0xFF3A63FF)],
  'mint': [Color(0xFF00E5B0), Color(0xFF00A383)],
  'sunset': [Color(0xFFFF9F43), Color(0xFFFF4F7B)],
  'berry': [Color(0xFFE0458F), Color(0xFF8A3DFF)],
};

/// Chat ichidagi pufaklar shu mavzuni o'qiydi
class ChatThemeScope extends InheritedWidget {
  const ChatThemeScope({super.key, required this.theme, required super.child});
  final String theme;

  static List<Color>? colorsOf(BuildContext context) => kChatThemes[context.dependOnInheritedWidgetOfExactType<ChatThemeScope>()?.theme ?? ''];

  @override
  bool updateShouldNotify(ChatThemeScope oldWidget) => oldWidget.theme != theme;
}

/// O'z xabarim pufagi: mavzu tanlangan bo'lsa — uning rangida, aks holda oddiy kapsula
Widget mineBubble(BuildContext context, {required double radius, required Widget child}) {
  final c = ChatThemeScope.colorsOf(context);
  if (c == null) return GlassPill(radius: radius, shadow: false, child: child);
  return DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: c),
    ),
    child: child,
  );
}

/// O'z pufagimdagi matn rangi
Color mineFg(BuildContext context) => ChatThemeScope.colorsOf(context) == null ? context.onPill : Colors.white;
