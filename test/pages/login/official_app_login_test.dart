import 'package:PiliPlus/pages/login/official_app_login.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildOfficialAppLoginUri', () {
    test('encodes a valid https QR URL', () {
      const url =
          'https://passport.bilibili.com/h5-app/passport/scan?auth_code=abc&from=test';
      expect(
        buildOfficialAppLoginUri(url),
        'bilibili://browser?url=${Uri.encodeComponent(url)}',
      );
    });

    test('accepts http and preserves nested query parameters on decode', () {
      const url =
          'http://passport.bilibili.com/scan?auth_code=a%26b&redirect=https://example.com/?a=1&b=2#frag';
      final uri = Uri.parse(buildOfficialAppLoginUri(url)!);
      expect(uri.scheme, 'bilibili');
      expect(uri.host, 'browser');
      expect(uri.queryParameters['url'], url);
    });

    test('rejects missing or invalid URLs', () {
      for (final value in [
        null,
        '',
        'not a url',
        'ftp://example.com',
        'javascript:alert(1)',
        'https://',
        'https:///path',
      ]) {
        expect(
          buildOfficialAppLoginUri(value),
          isNull,
          reason: 'should reject: $value',
        );
      }
    });
  });
}
