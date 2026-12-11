import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/play_target.dart';

void main() {
  group('PlayTarget.headersOf', () {
    test('TVBox 源的 JSON 字符串请求头会被解码', () {
      final headers = PlayTarget.headersOf(
        '{"User-Agent":"okhttp/4.12.0","Referer":"https://example.com/"}',
      );
      expect(headers['User-Agent'], 'okhttp/4.12.0');
      expect(headers['Referer'], 'https://example.com/');
    });

    test('已经是对象的请求头保持原样', () {
      final headers = PlayTarget.headersOf({'User-Agent': 'LcbTV'});
      expect(headers, {'User-Agent': 'LcbTV'});
    });

    test('坏字符串、空串和非对象都当作没有请求头', () {
      expect(PlayTarget.headersOf('User-Agent=okhttp/4.12.0'), isEmpty);
      expect(PlayTarget.headersOf('{"User-Agent"'), isEmpty);
      expect(PlayTarget.headersOf('   '), isEmpty);
      expect(PlayTarget.headersOf(123), isEmpty);
      expect(PlayTarget.headersOf(['User-Agent']), isEmpty);
    });
  });
}
