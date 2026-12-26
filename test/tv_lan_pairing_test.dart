import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/tv_lan_pairing.dart';

void main() {
  group('配对地址解析', () {
    test('接受带 token 的完整地址与裸地址，拒绝无 token 的链接', () {
      expect(
        TvLanClient.parsePairingUri('http://192.168.1.9:4567/?t=abc123&m=receive')
            ?.queryParameters['t'],
        'abc123',
      );
      expect(
        TvLanClient.parsePairingUri('192.168.1.9:4567/?t=abc123')?.host,
        '192.168.1.9',
      );
      expect(TvLanClient.parsePairingUri('http://192.168.1.9:4567/'), isNull);
      expect(TvLanClient.parsePairingUri('ftp://x/?t=abc'), isNull);
      expect(TvLanClient.parsePairingUri(''), isNull);
    });
  });

  group('局域网配对服务', () {
    late TvLanPairingServer server;
    late Uri uri;

    setUp(() async {
      server = TvLanPairingServer();
      uri = await server.start(
        mode: TvLanMode.receive,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(server.stop);
    });

    test('二维码页面带 token，token 错误时拒绝配置与文字请求', () async {
      final client = HttpClient();
      addTearDown(client.close);

      final page = await client.getUrl(uri).then((r) => r.close());
      expect(page.statusCode, 200);
      expect(page.headers.contentType?.mimeType, 'text/html');
      final html = await utf8.decodeStream(page);
      expect(html, contains(server.token));
      expect(html, contains('发送到 LaiCuiBa'));
      expect(html, contains('/api/config'));

      final infoRequest = await client.getUrl(
        Uri.parse('http://127.0.0.1:${uri.port}/api/info?t=${server.token}'),
      );
      final infoResponse = await infoRequest.close();
      expect(infoResponse.statusCode, 200);
      final info = jsonDecode(await utf8.decodeStream(infoResponse)) as Map;
      expect(info['mode'], 'receive');
      expect(info['categories'], contains('favorites'));

      final missing = await client
          .getUrl(Uri.parse('http://127.0.0.1:${uri.port}/nope'))
          .then((r) => r.close());
      expect(missing.statusCode, 404);

      final noToken = await client
          .postUrl(Uri.parse('http://127.0.0.1:${uri.port}/api/config'))
          .then((r) async {
        r.headers.contentType = ContentType.json;
        r.write(jsonEncode({
          'categories': ['favorites'],
          'bundle': {'favorites': []},
        }));
        return r.close();
      });
      expect(noToken.statusCode, 401);
    });

    test('发送到其他设备：仅接收选中类别并回调完整 bundle', () async {
      Set<String>? receivedCategories;
      Map<String, dynamic>? receivedBundle;
      server.onConfig = (categories, bundle) {
        receivedCategories = categories;
        receivedBundle = bundle;
      };

      final bundle = {
        'favorites': [
          {'key': 'src|site|a', 'title': '收藏 A'},
        ],
        'history': [
          {'key': 'src|site|b', 'title': '历史 B'},
        ],
      };
      await TvLanClient.sendConfig(uri, bundle, {'favorites'});

      expect(receivedCategories, {'favorites'});
      expect(receivedBundle, bundle);
    });

    test('扫码输入：发送文字到电视，空文字被拒绝', () async {
      final texts = <String>[];
      server.onInput = texts.add;

      await TvLanClient.sendInput(uri, '在手机上打的中文');
      expect(texts, ['在手机上打的中文']);

      await expectLater(
        TvLanClient.sendInput(uri, '   '),
        throwsA(isA<TvLanException>()),
      );
      expect(texts, hasLength(1));
    });

    test('关闭服务后端口释放，再发送会给出明确错误', () async {
      await server.stop();
      expect(server.isRunning, isFalse);
      await expectLater(
        TvLanClient.sendInput(uri, 'hello'),
        throwsA(isA<TvLanException>()),
      );
    });
  });
}
