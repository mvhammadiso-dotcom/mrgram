import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mrgram/core/i18n.dart';
import 'package:mrgram/ui/glass.dart';

void main() {
  test('tarjimalar uchala tilda mavjud', () {
    expect(tr('uz', 'login'), 'Kiriş');
    expect(tr('ru', 'login'), 'Войти');
    expect(tr('en', 'login'), 'Log in');
    expect(tr('en', 'view_all_comments', {'n': '5'}), 'View all 5 comments');
  });

  test('sonlarni qisqartirish', () {
    expect(compactNum(950), '950');
    expect(compactNum(12500), '12.5k');
    expect(compactNum(2000000), '2M');
  });

  testWidgets('logo chiziladi', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: MrgramMark())),
      ),
    );
    expect(find.byType(Image), findsOneWidget);
  });
}
