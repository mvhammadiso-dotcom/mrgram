import 'package:flutter_test/flutter_test.dart';
import 'package:mrgram/core/doc_check.dart';

void main() {
  final born = DateTime(2000, 1, 2);

  test('ID karta: old tomon va MRZ', () {
    const front = "O'ZBEKISTON RESPUBLIKASI\nFamiliyasi / Surname\nVALIYEV\nIsmi / Given name\nALI\nTug'ilgan sanasi / Date of birth\n02.01.2000";
    final m = matchDocument(front, firstName: 'Ali', lastName: 'Valiyev', birthDate: born);
    expect(m.all, isTrue);
    const mrz = 'IUUZBAD1234567<<<<<<<<<<<<<<<\n0001025M3001019UZB<<<<<<<<<<<4\nVALIYEV<<ALI<<<<<<<<<<<<<<<<<';
    expect(matchDocument(mrz, firstName: 'Ali', lastName: 'Valiyev', birthDate: born).all, isTrue);
  });

  test("pasport MRZ'da familiya UZB bilan yopishgan, O' va G' tutuqlari", () {
    const mrz = "P<UZBGOZALOV<<GULOM<<<<<<<<<<<<<<<<<<<<<<<<<\nAA12345678UZB0001025M2501015<<<<<<<<<<<<<<04";
    final m = matchDocument(mrz, firstName: "G'ulom", lastName: "G'ozalov", birthDate: born);
    expect(m.name, isTrue);
    expect(m.surname, isTrue);
    expect(m.birthDate, isTrue);
  });

  test('kirillda yozilgan ism lotin hujjat bilan solishtiriladi, bitta harf xatosi kechiriladi', () {
    expect(nameInText('ALIBEKOV', 'Алибеков'), isTrue);
    expect(nameInText('SHAXZ0D', 'Shaxzod'), isTrue, reason: 'O/0 xatosi');
    expect(nameInText('VALIYEV', 'Karimov'), isFalse);
  });

  test("sana boshqa bo'lsa — mos emas", () {
    expect(dateInText('03.01.2000', born), isFalse);
    expect(dateInText('2000-01-02', born), isTrue);
    expect(dateInText('2. 1. 2000', born), isTrue);
    expect(dateInText('O2.O1.2OOO', born), isTrue, reason: 'O harfi 0 deb o\'qiladi');
    expect(dateInText('12.01.2000', born), isFalse);
  });
}
