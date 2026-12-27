import 'package:flutter_test/flutter_test.dart';
import 'package:mrgram/core/api.dart';

void main() {
  test('statik hosting (Cloudflare Pages) aniqlanadi', () {
    expect(isStaticWebHost('mrgram.pages.dev'), isTrue);
    expect(isStaticWebHost('abc123.mrgram.pages.dev'), isTrue);
    expect(isStaticWebHost('mrgram.onrender.com'), isFalse);
    expect(isStaticWebHost('mrgram.duckdns.org'), isFalse);
    expect(isStaticWebHost('evilpages.dev.example.com'), isFalse);
  });
}
