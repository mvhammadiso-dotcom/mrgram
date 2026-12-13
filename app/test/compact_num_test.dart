import 'package:flutter_test/flutter_test.dart';
import 'package:mrgram/core/i18n.dart';

void main() {
  test('compactNum: qisqa sonlar', () {
    expect(compactNum(0), '0');
    expect(compactNum(999), '999');
    expect(compactNum(1000), '1k');
    expect(compactNum(1100), '1.1k');
    expect(compactNum(1190), '1.1k');
    expect(compactNum(15300), '15.3k');
    expect(compactNum(150500), '150k');
    expect(compactNum(999999), '999k');
    expect(compactNum(3000000), '3M');
    expect(compactNum(3100000), '3.1M');
    expect(compactNum(2500000000), '2.5B');
  });
}
