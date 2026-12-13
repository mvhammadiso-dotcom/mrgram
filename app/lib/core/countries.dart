// Ro'yxatdan o'tishda davlat va telefon kodi tanlash uchun.
// Asosiylari (MDH va qo'shnilar) tepada, qolganlari alifbo tartibida emas — eng ko'p ishlatiladiganlari oldinda.

class Country {
  const Country(this.code, this.dial, this.uz, this.ru, this.en, [this.mask = '']);

  /// ISO 3166-1 alpha-2 (UZ, RU, ...)
  final String code;

  /// Xalqaro telefon kodi, "+"siz (998)
  final String dial;
  final String uz;
  final String ru;
  final String en;

  /// Telefon raqami ko'rinishi: x — raqam (bo'sh bo'lsa — guruhlarsiz)
  final String mask;

  String name(String lang) => switch (lang) {
    'ru' => ru,
    'en' => en,
    _ => uz,
  };

  /// Bayroq: ISO kod harflaridan (🇺🇿)
  String get flag => String.fromCharCodes(code.toUpperCase().codeUnits.map((c) => 0x1F1E6 + c - 65));

  /// Raqamlar soni (niqob bo'lsa)
  int get digits => mask.isEmpty ? 0 : 'x'.allMatches(mask).length;

  bool matches(String q) {
    final s = q.trim().toLowerCase().replaceAll('+', '');
    if (s.isEmpty) return true;
    return _fold(uz).contains(_fold(s)) || ru.toLowerCase().contains(s) || en.toLowerCase().contains(s) || dial.startsWith(s) || code.toLowerCase() == s;
  }

  /// Qidiruv eski va yangi alifboda bir xil ishlaydi: "o'zbek", "ozbek", "özbek"
  static String _fold(String v) =>
      v.toLowerCase().replaceAll('ö', 'o').replaceAll('ğ', 'g').replaceAll('ş', 'sh').replaceAll('ç', 'ch').replaceAll(RegExp("['ʻʼ‘’`]"), '');

  /// Raqamni niqob bo'yicha guruhlash: 901234567 -> 90 123 45 67
  String format(String digitsOnly) {
    if (mask.isEmpty) return digitsOnly;
    final b = StringBuffer();
    var i = 0;
    for (final ch in mask.split('')) {
      if (i >= digitsOnly.length) break;
      if (ch == 'x') {
        b.write(digitsOnly[i++]);
      } else {
        b.write(ch);
      }
    }
    if (i < digitsOnly.length) b.write(digitsOnly.substring(i));
    return b.toString();
  }
}

const kCountries = <Country>[
  Country('UZ', '998', 'Özbekiston', 'Узбекистан', 'Uzbekistan', 'xx xxx xx xx'),
  Country('KZ', '7', 'Qozoğiston', 'Казахстан', 'Kazakhstan', 'xxx xxx xx xx'),
  Country('RU', '7', 'Rossiya', 'Россия', 'Russia', 'xxx xxx xx xx'),
  Country('KG', '996', 'Qirğiziston', 'Кыргызстан', 'Kyrgyzstan', 'xxx xxx xxx'),
  Country('TJ', '992', 'Tojikiston', 'Таджикистан', 'Tajikistan', 'xx xxx xx xx'),
  Country('TM', '993', 'Turkmaniston', 'Туркменистан', 'Turkmenistan', 'xx xx xx xx'),
  Country('TR', '90', 'Turkiya', 'Турция', 'Turkey', 'xxx xxx xx xx'),
  Country('AF', '93', 'Afğoniston', 'Афганистан', 'Afghanistan', 'xx xxx xxxx'),
  Country('AZ', '994', 'Ozarbayjon', 'Азербайджан', 'Azerbaijan', 'xx xxx xx xx'),
  Country('BY', '375', 'Belarus', 'Беларусь', 'Belarus', 'xx xxx xx xx'),
  Country('UA', '380', 'Ukraina', 'Украина', 'Ukraine', 'xx xxx xx xx'),
  Country('GE', '995', 'Gruziya', 'Грузия', 'Georgia', 'xxx xx xx xx'),
  Country('AM', '374', 'Armaniston', 'Армения', 'Armenia', 'xx xxx xxx'),
  Country('MD', '373', 'Moldova', 'Молдова', 'Moldova', 'xxx xx xxx'),
  Country('US', '1', 'AQŞ', 'США', 'United States', 'xxx xxx xxxx'),
  Country('GB', '44', 'Buyuk Britaniya', 'Великобритания', 'United Kingdom', 'xxxx xxxxxx'),
  Country('DE', '49', 'Germaniya', 'Германия', 'Germany'),
  Country('KR', '82', 'Janubiy Koreya', 'Южная Корея', 'South Korea', 'xx xxxx xxxx'),
  Country('AE', '971', 'BAA', 'ОАЭ', 'United Arab Emirates', 'xx xxx xxxx'),
  Country('SA', '966', 'Saudiya Arabistoni', 'Саудовская Аравия', 'Saudi Arabia', 'xx xxx xxxx'),
  Country('CN', '86', 'Xitoy', 'Китай', 'China', 'xxx xxxx xxxx'),
  Country('JP', '81', 'Yaponiya', 'Япония', 'Japan', 'xx xxxx xxxx'),
  Country('IN', '91', 'Hindiston', 'Индия', 'India', 'xxxxx xxxxx'),
  Country('PK', '92', 'Pokiston', 'Пакистан', 'Pakistan', 'xxx xxx xxxx'),
  Country('IR', '98', 'Eron', 'Иран', 'Iran', 'xxx xxx xxxx'),
  Country('PL', '48', 'Polşa', 'Польша', 'Poland', 'xxx xxx xxx'),
  Country('CZ', '420', 'Çexiya', 'Чехия', 'Czechia', 'xxx xxx xxx'),
  Country('LT', '370', 'Litva', 'Литва', 'Lithuania', 'xxx xxxxx'),
  Country('LV', '371', 'Latviya', 'Латвия', 'Latvia', 'xx xxx xxx'),
  Country('EE', '372', 'Estoniya', 'Эстония', 'Estonia', 'xxxx xxxx'),
  Country('FR', '33', 'Fransiya', 'Франция', 'France', 'x xx xx xx xx'),
  Country('IT', '39', 'Italiya', 'Италия', 'Italy', 'xxx xxx xxxx'),
  Country('ES', '34', 'Ispaniya', 'Испания', 'Spain', 'xxx xx xx xx'),
  Country('NL', '31', 'Niderlandiya', 'Нидерланды', 'Netherlands', 'x xxxx xxxx'),
  Country('BE', '32', 'Belgiya', 'Бельгия', 'Belgium', 'xxx xx xx xx'),
  Country('AT', '43', 'Avstriya', 'Австрия', 'Austria'),
  Country('CH', '41', 'Şveytsariya', 'Швейцария', 'Switzerland', 'xx xxx xx xx'),
  Country('SE', '46', 'Şvetsiya', 'Швеция', 'Sweden', 'xx xxx xx xx'),
  Country('NO', '47', 'Norvegiya', 'Норвегия', 'Norway', 'xxx xx xxx'),
  Country('FI', '358', 'Finlyandiya', 'Финляндия', 'Finland'),
  Country('DK', '45', 'Daniya', 'Дания', 'Denmark', 'xx xx xx xx'),
  Country('IE', '353', 'Irlandiya', 'Ирландия', 'Ireland', 'xx xxx xxxx'),
  Country('PT', '351', 'Portugaliya', 'Португалия', 'Portugal', 'xxx xxx xxx'),
  Country('GR', '30', 'Gretsiya', 'Греция', 'Greece', 'xxx xxx xxxx'),
  Country('HU', '36', 'Vengriya', 'Венгрия', 'Hungary', 'xx xxx xxxx'),
  Country('RO', '40', 'Ruminiya', 'Румыния', 'Romania', 'xxx xxx xxx'),
  Country('BG', '359', 'Bolgariya', 'Болгария', 'Bulgaria'),
  Country('RS', '381', 'Serbiya', 'Сербия', 'Serbia'),
  Country('IL', '972', 'Isroil', 'Израиль', 'Israel', 'xx xxx xxxx'),
  Country('EG', '20', 'Misr', 'Египет', 'Egypt', 'xxx xxx xxxx'),
  Country('QA', '974', 'Qatar', 'Катар', 'Qatar', 'xxxx xxxx'),
  Country('KW', '965', 'Quvayt', 'Кувейт', 'Kuwait', 'xxxx xxxx'),
  Country('OM', '968', 'Ummon', 'Оман', 'Oman', 'xxxx xxxx'),
  Country('BH', '973', 'Bahrayn', 'Бахрейн', 'Bahrain', 'xxxx xxxx'),
  Country('JO', '962', 'Iordaniya', 'Иордания', 'Jordan', 'x xxxx xxxx'),
  Country('IQ', '964', 'Iroq', 'Ирак', 'Iraq', 'xxx xxx xxxx'),
  Country('MN', '976', 'Möğuliston', 'Монголия', 'Mongolia', 'xxxx xxxx'),
  Country('ID', '62', 'Indoneziya', 'Индонезия', 'Indonesia'),
  Country('MY', '60', 'Malayziya', 'Малайзия', 'Malaysia'),
  Country('SG', '65', 'Singapur', 'Сингапур', 'Singapore', 'xxxx xxxx'),
  Country('TH', '66', 'Tailand', 'Таиланд', 'Thailand', 'xx xxx xxxx'),
  Country('VN', '84', 'Vyetnam', 'Вьетнам', 'Vietnam'),
  Country('BD', '880', 'Bangladeş', 'Бангладеш', 'Bangladesh'),
  Country('CA', '1', 'Kanada', 'Канада', 'Canada', 'xxx xxx xxxx'),
  Country('MX', '52', 'Meksika', 'Мексика', 'Mexico'),
  Country('BR', '55', 'Braziliya', 'Бразилия', 'Brazil'),
  Country('AR', '54', 'Argentina', 'Аргентина', 'Argentina'),
  Country('AU', '61', 'Avstraliya', 'Австралия', 'Australia', 'xxx xxx xxx'),
  Country('NZ', '64', 'Yangi Zelandiya', 'Новая Зеландия', 'New Zealand'),
  Country('ZA', '27', 'Janubiy Afrika', 'ЮАР', 'South Africa', 'xx xxx xxxx'),
  Country('NG', '234', 'Nigeriya', 'Нигерия', 'Nigeria'),
  Country('MA', '212', 'Marokaş', 'Марокко', 'Morocco'),
  Country('DZ', '213', 'Jazoir', 'Алжир', 'Algeria'),
  Country('TN', '216', 'Tunis', 'Тунис', 'Tunisia'),
];
