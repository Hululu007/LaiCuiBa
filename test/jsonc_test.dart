import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/jsonc.dart';

void main() {
  test('a line comment is removed but a URL inside a string survives', () {
    const input = '{\n'
        '  // a commented-out site\n'
        '  "api": "https://example.com/a//b",\n'
        '  "name": "A"\n'
        '}';
    final out = jsoncToJson(input);
    expect(out, isNot(contains('a commented-out site')));
    expect(out, contains('https://example.com/a//b'));
    expect(jsonDecode(out)['api'], 'https://example.com/a//b');
  });

  test('block comments are removed and their newlines preserved', () {
    const input = '{"a": 1, /* multi\nline */ "b": 2}';
    final out = jsoncToJson(input);
    expect(out, contains('\n'));
    expect(jsonDecode(out), {'a': 1, 'b': 2});
  });

  test('trailing commas are removed only outside strings', () {
    const input = '{"a": [1, 2,], "b": ",",}';
    expect(jsonDecode(jsoncToJson(input)), {'a': [1, 2], 'b': ','});
  });

  test('the real 饭太硬 config becomes strict JSON with all sites', () {
    final raw = File('test/fixtures/fty_config.jsonc').readAsStringSync();
    final decoded = jsonDecode(jsoncToJson(raw)) as Map<String, dynamic>;
    final sites = decoded['sites'] as List<dynamic>;
    expect(sites.length, greaterThanOrEqualTo(48));
    expect(
      sites.firstWhere((s) => s['key'] == '玩偶')['api'],
      'csp_WoGGGuard',
    );
  });
}
