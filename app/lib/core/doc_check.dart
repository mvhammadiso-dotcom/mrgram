/// Hujjat rasmidan o'qilgan matnni (OCR) foydalanuvchi yozgan ism, familiya va tug'ilgan sana bilan solishtirish.
/// Bu faqat yordamchi tekshiruv: yakuniy qarorni xodim (admin, @mrgram) hujjatning o'zini ko'rib chiqadi.
class DocMatch {
  const DocMatch({required this.name, required this.surname, required this.birthDate});
  final bool name;
  final bool surname;
  final bool birthDate;
  bool get all => name && surname && birthDate;
}

const _cyr = {
  'А': 'A', 'Б': 'B', 'В': 'V', 'Г': 'G', 'Д': 'D', 'Е': 'E', 'Ё': 'YO', 'Ж': 'J', 'З': 'Z', 'И': 'I', 'Й': 'Y', //
  'К': 'K', 'Л': 'L', 'М': 'M', 'Н': 'N', 'О': 'O', 'П': 'P', 'Р': 'R', 'С': 'S', 'Т': 'T', 'У': 'U', 'Ф': 'F', //
  'Х': 'X', 'Ц': 'TS', 'Ч': 'CH', 'Ш': 'SH', 'Щ': 'SH', 'Ъ': '', 'Ы': 'I', 'Ь': '', 'Э': 'E', 'Ю': 'YU', 'Я': 'YA', //
  'Ў': 'O', 'Қ': 'Q', 'Ғ': 'G', 'Ҳ': 'H',
};

/// Katta harf, lotin: o'zbekcha tutuq belgilari (O', G') olib tashlanadi, kirill lotinga o'giriladi,
/// harf va raqamdan boshqasi bo'sh joy bo'ladi (MRZ'dagi "<" ham).
String normalizeDocText(String s) {
  final up = s.toUpperCase();
  final b = StringBuffer();
  for (final ch in up.split('')) {
    final c = _cyr[ch];
    if (c != null) {
      b.write(c);
    } else if (RegExp(r'[A-Z0-9]').hasMatch(ch)) {
      b.write(ch);
    } else if ("'`ʻʼ‘’".contains(ch)) {
      // O'ZBEK -> OZBEK
    } else {
      b.write(' ');
    }
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

int _distance(String a, String b) {
  if (a == b) return 0;
  final prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    var last = prev[0];
    prev[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final old = prev[j];
      prev[j] = [prev[j] + 1, prev[j - 1] + 1, last + (a[i - 1] == b[j - 1] ? 0 : 1)].reduce((x, y) => x < y ? x : y);
      last = old;
    }
  }
  return prev[b.length];
}

/// Ism hujjat matnida bormi: to'liq so'z, MRZ'dagi yopishgan holat (UZBVALIYEV) yoki bitta harf xatosi bilan
bool nameInText(String text, String value) {
  final want = normalizeDocText(value).replaceAll(' ', '');
  if (want.length < 2) return false;
  final norm = normalizeDocText(text);
  if (norm.replaceAll(' ', '').contains(want)) return true;
  if (want.length < 5) return false;
  for (final w in norm.split(' ')) {
    if ((w.length - want.length).abs() <= 1 && _distance(w, want) <= 1) return true;
  }
  return false;
}

/// Tug'ilgan sana hujjatda bormi: 02.01.2000, 02 01 2000, 2000-01-02 yoki MRZ'dagi 000102 (YYMMDD)
bool dateInText(String text, DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final dd = two(d.day), mm = two(d.month), yyyy = '${d.year}', yy = yyyy.substring(2);
  // OCR ko'pincha O va 0 ni, I/l va 1 ni adashtiradi
  final t = text.toUpperCase().replaceAll('O', '0').replaceAll(RegExp('[IL|]'), '1');
  const sep = r'[\s./\-,]{1,3}';
  final dmY = RegExp('(^|\\D)0?${d.day}${sep}0?${d.month}$sep$yyyy(\\D|\$)');
  final ymd = RegExp('(^|\\D)$yyyy$sep$mm$sep$dd(\\D|\$)');
  if (dmY.hasMatch(t) || ymd.hasMatch(t)) return true;
  final mrz = '$yy$mm$dd';
  return RegExp(r'\d{6,}').allMatches(t).any((m) => m.group(0)!.contains(mrz));
}

DocMatch matchDocument(String text, {required String firstName, required String lastName, required DateTime birthDate}) =>
    DocMatch(name: nameInText(text, firstName), surname: nameInText(text, lastName), birthDate: dateInText(text, birthDate));
