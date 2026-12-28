import 'package:flutter_test/flutter_test.dart';
import 'package:mrgram/core/tezlik.dart';

void main() {
  const tez = Duration(milliseconds: 6), sekin = Duration(milliseconds: 40);
  test('tez telefonda shisha qoladi', () => expect(Tezlik.tooSlow(List.filled(300, tez)), false));
  test('bir-ikki sekin kadr hisobga olinmaydi', () => expect(Tezlik.tooSlow([for (var i = 0; i < 180; i++) i % 10 == 0 ? sekin : tez]), false));
  test('sekin telefonda o\'chadi', () => expect(Tezlik.tooSlow([for (var i = 0; i < 180; i++) i.isEven ? sekin : tez]), true));
}
