import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mrgram/core/api.dart';

/// Android'da (dart:io) sarlavha qiymatida ASCII bo'lmagan belgi bo'lsa, so'rov umuman yuborilmaydi
/// ("Invalid HTTP header field value") — ilova serverga ulana olmay qoladi.
void main() {
  final printableAscii = RegExp(r'^[\x20-\x7E]*$');

  test('qurilma nomi sarlavhasi faqat ASCII', () {
    expect(Api.deviceLabel, matches(printableAscii));
    expect(Api.deviceLabel, isNotEmpty);
  });

  test('sarlavha qiymati tozalanadi', () {
    expect(Api.asciiHeader('Android · mrgram 9.0.3'), 'Android  mrgram 9.0.3');
    expect(Api.asciiHeader('Oʻzbek'), 'Ozbek');
  });

  test('dart:io (Android) sarlavhani qabul qiladi va serverga yetkazadi', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    String? got;
    server.listen((r) {
      got = r.headers.value('x-mrgram-device');
      r.response.close();
    });
    final client = HttpClient();
    final uri = Uri.parse('http://127.0.0.1:${server.port}/');
    // eski qiymat (o'rtadagi nuqta bilan) — so'rov umuman yuborilmasdi
    final bad = await client.getUrl(uri);
    expect(() => bad.headers.set('X-Mrgram-Device', 'Android · mrgram 9.0.3'), throwsFormatException);
    await bad.close().then((r) => r.drain<void>());
    final req = await client.getUrl(uri);
    req.headers.set('X-Mrgram-Device', Api.asciiHeader('Android - mrgram 9.0.4'));
    await (await req.close()).drain<void>();
    expect(got, 'Android - mrgram 9.0.4');
    client.close();
    await server.close();
  });
}
