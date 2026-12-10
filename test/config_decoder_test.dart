import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/config_decoder.dart';

void main() {
  test('a plain JSON document is returned untouched', () {
    const json = '{"sites":[{"key":"a","name":"A"}]}';
    expect(decodeConfigBody(json), json);
  });

  test('a bmp-style payload after an 8-char ** marker is base64 decoded', () {
    const doc = '{"sites":[{"key":"a","name":"甲"}]}';
    final encoded = base64.encode(utf8.encode(doc));
    // A JPEG magic header followed by the marker, exactly like 饭太硬 /tv.
    final disguised = 'ffd8ffe000104a46494600ZtHuXsxs**$encoded';
    expect(decodeConfigBody(disguised), doc);
  });

  test('newlines inside the base64 payload are tolerated', () {
    const doc = '{"sites":[]}';
    final encoded = base64.encode(utf8.encode(doc));
    final wrapped = 'AbCdEfGh**${encoded.substring(0, 8)}\n${encoded.substring(8)}';
    expect(decodeConfigBody(wrapped), doc);
  });

  test('a marker whose payload is not base64 JSON is left alone', () {
    const junk = 'ZtHuXsxs**bm90IGpzb24='; // base64("not json")
    expect(decodeConfigBody(junk), junk);
  });

  test('binary junk without a marker is returned unchanged', () {
    final junk = String.fromCharCodes([0xff, 0xd8, 0xff, 0xe0, 0x4a, 0x46]);
    expect(decodeConfigBody(junk), junk);
  });
}
