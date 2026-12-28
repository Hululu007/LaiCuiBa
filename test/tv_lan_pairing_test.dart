import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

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

    test('新链接格式：laicuiba-sync:http://ip:port/<mode>?token=...', () {
      final receive = TvLanClient.parsePairingUri(
        'laicuiba-sync:http://192.168.1.9:4567/sync?token=abc123',
      );
      expect(receive, isNotNull);
      expect(receive!.scheme, 'http');
      expect(receive.host, '192.168.1.9');
      expect(receive.port, 4567);
      expect(receive.path, '/sync');
      expect(receive.queryParameters['token'], 'abc123');
      expect(TvLanClient.modeOf(receive), TvLanMode.receive);

      final control = TvLanClient.parsePairingUri(
        'laicuiba-sync:http://192.168.1.9:4567/control?token=abc123',
      );
      expect(TvLanClient.modeOf(control!), TvLanMode.control);
      final input = TvLanClient.parsePairingUri(
        'laicuiba-sync:http://192.168.1.9:4567/input?token=abc123',
      );
      expect(TvLanClient.modeOf(input!), TvLanMode.input);
      final web = TvLanClient.parsePairingUri(
        'laicuiba-sync:http://192.168.1.9:4567/web?token=abc123',
      );
      expect(TvLanClient.modeOf(web!), TvLanMode.web);

      // 旧链接仍按 m 参数判断模式；没有前缀的 http 地址带 token 也接受。
      expect(
        TvLanClient.modeOf(
          TvLanClient.parsePairingUri('http://192.168.1.9:4567/?t=abc&m=web')!,
        ),
        TvLanMode.web,
      );
      expect(
        TvLanClient.parsePairingUri('http://192.168.1.9:4567/input?token=abc')
            ?.host,
        '192.168.1.9',
      );

      // 拒绝别的应用前缀、缺少 token 或只有前缀的链接。
      expect(
        TvLanClient.parsePairingUri(
          'langhuan-sync:http://192.168.1.9:4567/sync?token=abc123',
        ),
        isNull,
      );
      expect(TvLanClient.parsePairingUri('laicuiba-sync:'), isNull);
      expect(
        TvLanClient.parsePairingUri('laicuiba-sync:http://192.168.1.9:4567/sync'),
        isNull,
      );
    });
  });

  test('服务生成的二维码链接对齐原版格式并保留模式路径', () async {
    const paths = {
      TvLanMode.receive: '/sync',
      TvLanMode.input: '/input',
      TvLanMode.control: '/control',
      TvLanMode.web: '/web',
    };
    for (final entry in paths.entries) {
      final server = TvLanPairingServer();
      final uri = await server.start(
        mode: entry.key,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      final link = TvLanClient.pairingLink(uri);
      expect(
        uri.toString(),
        'http://127.0.0.1:${uri.port}${entry.value}?token=${server.token}',
      );
      // 扫码输入与扫码控制（被控）统一成原版 `/?t=...&lcb=1`；
      // 其他模式保持 laicuiba-sync: 前缀。
      final isScanLink =
          entry.key == TvLanMode.input || entry.key == TvLanMode.control;
      expect(
        link,
        isScanLink
            ? 'http://127.0.0.1:${uri.port}/?t=${server.token}&lcb=1'
            : 'laicuiba-sync:http://127.0.0.1:${uri.port}${entry.value}?token=${server.token}',
      );
      final parsed = TvLanClient.parsePairingUri(link);
      expect(parsed?.host, '127.0.0.1');
      expect(parsed?.port, uri.port);
      expect(
        parsed?.queryParameters['token'] ?? parsed?.queryParameters['t'],
        server.token,
      );
      // `lcb=1` 链接不带模式，由对端 `/api/info` 区分；其余按路径即可判定。
      expect(TvLanClient.modeOf(parsed!), isScanLink ? isNull : entry.key);
      await server.stop();
    }
  });

  test('扫码输入/被控链接：/?t=...&lcb=1 同一格式由对端模式区分，不再兼容 bcl=1', () {
    const raw = 'http://172.16.101.47:19980/?t=2wt6jq7tkmntdjiu&lcb=1';
    final parsed = TvLanClient.parsePairingUri(raw);
    expect(parsed, isNotNull);
    expect(parsed!.host, '172.16.101.47');
    expect(parsed.port, 19980);
    expect(parsed.queryParameters['t'], '2wt6jq7tkmntdjiu');
    expect(parsed.queryParameters['lcb'], '1');
    // 链接里没有模式信息，交给对端 /api/info 的 mode 判定。
    expect(TvLanClient.modeOf(parsed), isNull);
    expect(TvLanClient.pairingLink(parsed), raw);

    final legacy = TvLanClient.parsePairingUri(
      'http://172.16.101.47:19980/?t=2wt6jq7tkmntdjiu&bcl=1',
    );
    expect(TvLanClient.modeOf(legacy!), isNull);
    expect(TvLanClient.pairingLink(legacy), isNot(contains('lcb=1')));
  });

  test('扫码控制（被控）：lcb 链接打开控制页，/api/info 报 control', () async {
    final controlServer = TvLanPairingServer();
    final controlUri = await controlServer.start(
      mode: TvLanMode.control,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    addTearDown(controlServer.stop);
    final link = TvLanClient.pairingLink(controlUri);
    expect(
      link,
      'http://127.0.0.1:${controlUri.port}/?t=${controlServer.token}&lcb=1',
    );
    final parsed = TvLanClient.parsePairingUri(link)!;
    // 同一格式的链接不靠链接判断模式，以对端 /api/info 为准。
    expect(TvLanClient.modeOf(parsed), isNull);
    expect((await TvLanClient.fetchInfo(parsed))['mode'], 'control');

    final probe = HttpClient();
    addTearDown(probe.close);
    final page = await probe.getUrl(parsed).then((r) => r.close());
    expect(page.statusCode, 200);
    final html = await utf8.decodeStream(page);
    expect(html, contains('扫码控制 · '));
    expect(html, contains('data-key="ok"'));
    expect(html, isNot(contains('发送到 LaiCuiBa')));
  });

  test('扫码后的局域网检测：对端可访问且 token 有效才返回 true', () async {
    final server = TvLanPairingServer();
    final uri = await server.start(
      mode: TvLanMode.receive,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    addTearDown(server.stop);

    expect(await TvLanClient.probeSameLan(uri), isTrue);

    final wrongToken = uri.replace(
      queryParameters: {...uri.queryParameters, 'token': 'bad-token'},
    );
    expect(await TvLanClient.probeSameLan(wrongToken), isFalse);

    await server.stop();
    expect(await TvLanClient.probeSameLan(uri), isFalse);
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

    test('扫码输入：发送文字到电视，空文字被拒绝，确认会补发确认键', () async {
      final inputServer = TvLanPairingServer();
      final inputUri = await inputServer.start(
        mode: TvLanMode.input,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(inputServer.stop);
      final texts = <String>[];
      final actions = <TvLanAction>[];
      inputServer.onInput = texts.add;
      inputServer.onAction = actions.add;

      final probe = HttpClient();
      addTearDown(probe.close);
      final page = await probe.getUrl(inputUri).then((r) => r.close());
      expect(page.statusCode, 200);
      expect(await utf8.decodeStream(page), contains('扫码输入'));

      // `/?t=...&lcb=1` 链接直接打开输入页，并通过该链接发送文字。
      final lcbLink = TvLanClient.pairingLink(inputUri);
      final lcbPage = await probe.getUrl(Uri.parse(lcbLink)).then((r) => r.close());
      expect(lcbPage.statusCode, 200);
      expect(await utf8.decodeStream(lcbPage), contains('扫码输入'));

      await TvLanClient.sendInput(Uri.parse(lcbLink), '在手机上打的中文');
      expect(texts, ['在手机上打的中文']);
      expect(actions, isEmpty);

      await TvLanClient.sendInput(Uri.parse(lcbLink), '确认发送', confirm: true);
      expect(texts.last, '确认发送');
      expect(actions.single.type, TvLanActionType.key);
      expect(actions.single.key, 'ok');

      await expectLater(
        TvLanClient.sendInput(inputUri, '   '),
        throwsA(isA<TvLanException>()),
      );
      expect(texts, hasLength(2));

      // 旧版 bcl=1 不再被当成输入链接：接收模式页面按当前模式返回配置页。
      final receiveServer = TvLanPairingServer();
      final receiveUri = await receiveServer.start(
        mode: TvLanMode.receive,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(receiveServer.stop);
      final legacyPage = await probe
          .getUrl(
            Uri.parse(
              'http://127.0.0.1:${receiveUri.port}/?t=${receiveServer.token}&bcl=1',
            ),
          )
          .then((r) => r.close());
      final legacyHtml = await utf8.decodeStream(legacyPage);
      expect(legacyHtml, contains('发送到 LaiCuiBa'));
      expect(legacyHtml, isNot(contains('id="text"')));
    });

    test('扫码输入：info 汇报输入框焦点与已有手机连接，input 模式支持画面与遥控', () async {
      final frame = Uint8List.fromList([137, 80, 78, 71, 7]);
      final actions = <TvLanAction>[];
      var focused = false;
      var clientChanges = 0;
      final inputServer = TvLanPairingServer(
        deviceName: 'Redmi 22041216C',
        inputFocusProvider: () => focused,
        frameProvider: () async => frame,
        screenSizeProvider: () => const Size(1080, 1920),
        onAction: actions.add,
      );
      inputServer.onInputClientsChanged = () => clientChanges++;
      final inputUri = await inputServer.start(
        mode: TvLanMode.input,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(inputServer.stop);

      expect(inputServer.hasInputClient, isFalse);
      final info = await TvLanClient.fetchInfo(inputUri);
      expect(info['mode'], 'input');
      expect(info['device'], 'Redmi 22041216C');
      expect(info['inputFocused'], isFalse);
      expect(info['screen'], {'width': 1080, 'height': 1920});
      expect(inputServer.hasInputClient, isTrue);
      expect(clientChanges, 1);

      focused = true;
      expect((await TvLanClient.fetchInfo(inputUri))['inputFocused'], isTrue);
      // 已连接状态不重复触发回调。
      expect(clientChanges, 1);

      expect(await TvLanClient.fetchFrame(inputUri), frame);
      await TvLanClient.sendAction(
        inputUri,
        const TvLanAction(type: TvLanActionType.key, key: 'ok'),
      );
      expect(actions.single.key, 'ok');

      await inputServer.stop();
      expect(inputServer.hasInputClient, isFalse);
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

  group('扫码控制（画面镜像）', () {
    late TvLanPairingServer server;
    late Uri uri;
    final frame = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);
    final actions = <TvLanAction>[];

    setUp(() async {
      actions.clear();
      server = TvLanPairingServer(
        frameProvider: () async => frame,
        screenSizeProvider: () => const Size(1920, 1080),
        onAction: actions.add,
      );
      uri = await server.start(
        mode: TvLanMode.control,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(server.stop);
    });

    test('镜像页带 token，并提供画面帧与屏幕尺寸', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final base = 'http://127.0.0.1:${uri.port}';

      final page = await client
          .getUrl(uri)
          .then((r) => r.close());
      final html = await utf8.decodeStream(page);
      expect(html, contains('id="frame"'));
      expect(html, contains('id="overlay"'));
      expect(html, contains('data-key="up"'));
      expect(html, contains("api('frame')"));
      expect(html, contains("post('action'"));
      expect(html, contains(server.token));

      final infoResponse = await client
          .getUrl(Uri.parse('$base/api/info?t=${server.token}'))
          .then((r) => r.close());
      final info = jsonDecode(await utf8.decodeStream(infoResponse)) as Map;
      expect(info['mode'], 'control');
      expect(info['screen'], {'width': 1920, 'height': 1080});

      final frameResponse = await client
          .getUrl(Uri.parse('$base/api/frame?t=${server.token}'))
          .then((r) => r.close());
      expect(frameResponse.statusCode, 200);
      expect(frameResponse.headers.contentType?.mimeType, 'image/png');
      expect(await frameResponse.fold<List<int>>(<int>[], (p, c) => p..addAll(c)), frame);

      final noToken = await client
          .getUrl(Uri.parse('$base/api/frame'))
          .then((r) => r.close());
      expect(noToken.statusCode, 401);
    });

    test('点击、滑动与方向键动作按 token 校验后回调，非法动作被拒绝', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final base = 'http://127.0.0.1:${uri.port}';
      final actionUrl = Uri.parse('$base/api/action?t=${server.token}');

      final tap = await _postJson(client, actionUrl, {
        'type': 'tap',
        'x': 0.25,
        'y': 0.5,
      });
      expect(tap.statusCode, 200);
      final swipe = await _postJson(client, actionUrl, {
        'type': 'swipe',
        'x': 0.8,
        'y': 0.2,
        'dx': -0.5,
        'dy': 0.3,
      });
      expect(swipe.statusCode, 200);
      final key = await _postJson(client, actionUrl, {
        'type': 'key',
        'key': 'down',
      });
      expect(key.statusCode, 200);

      expect(actions.map((a) => a.type), [
        TvLanActionType.tap,
        TvLanActionType.swipe,
        TvLanActionType.key,
      ]);
      expect(actions[0].x, 0.25);
      expect(actions[1].dx, -0.5);
      expect(actions[2].key, 'down');

      final bad = await _postJson(
        client,
        actionUrl,
        {'type': 'tap', 'x': 2.0, 'y': 0.5},
      );
      expect(bad.statusCode, 400);
      final noToken = await _postJson(
        client,
        Uri.parse('$base/api/action'),
        {'type': 'key', 'key': 'ok'},
      );
      expect(noToken.statusCode, 401);

      // 控制模式不接受配置推送。
      final wrongMode = await _postJson(
        client,
        Uri.parse('$base/api/config?t=${server.token}'),
        {'categories': ['favorites'], 'bundle': {}},
      );
      expect(wrongMode.statusCode, 404);
    });
  });

  group('网页端（浏览收藏并播放）', () {
    late TvLanPairingServer server;
    late Uri uri;
    final played = <(String, int?)>[];

    setUp(() async {
      played.clear();
      server = TvLanPairingServer(
        onFavorites: () => {
          'folders': [
            {'id': 'f1', 'name': '电影'},
          ],
          'favorites': [
            {
              'key': 'src|site|a',
              'title': '收藏 A',
              'poster': '',
              'latest': '共 2 集',
              'folderId': 'f1',
            },
          ],
          'history': [
            {
              'key': 'src|site|b',
              'title': '历史 B',
              'episode': '第 3 集',
              'episodeIndex': 2,
            },
          ],
        },
        onPlay: (key, episodeIndex) => played.add((key, episodeIndex)),
      );
      uri = await server.start(
        mode: TvLanMode.web,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(server.stop);
    });

    test('网页端提供收藏列表并在点播放时回调电视播放', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final base = 'http://127.0.0.1:${uri.port}';

      final page = await client.getUrl(uri).then((r) => r.close());
      final html = await utf8.decodeStream(page);
      expect(html, contains('id="favorites"'));
      expect(html, contains('在电视上播放'));
      expect(html, contains("api('favorites')"));
      expect(html, contains("api('play')"));
      expect(html, contains(server.token));

      final favResponse = await client
          .getUrl(Uri.parse('$base/api/favorites?t=${server.token}'))
          .then((r) => r.close());
      expect(favResponse.statusCode, 200);
      final favs = jsonDecode(await utf8.decodeStream(favResponse)) as Map;
      expect((favs['favorites'] as List).first['title'], '收藏 A');
      expect((favs['folders'] as List).first['name'], '电影');

      final playUrl = Uri.parse('$base/api/play?t=${server.token}');
      final ok = await _postJson(client, playUrl, {
        'key': 'src|site|a',
      });
      expect(ok.statusCode, 200);
      final okHistory = await _postJson(client, playUrl, {
        'key': 'src|site|b',
        'episodeIndex': 2,
      });
      expect(okHistory.statusCode, 200);
      expect(played, [
        ('src|site|a', null),
        ('src|site|b', 2),
      ]);

      final missingKey = await _postJson(client, playUrl, {});
      expect(missingKey.statusCode, 400);
      final noToken = await _postJson(client, Uri.parse('$base/api/play'), {
        'key': 'src|site|a',
      });
      expect(noToken.statusCode, 401);
      final wrongMode = await _postJson(
        client,
        Uri.parse('$base/api/input?t=${server.token}'),
        {'text': 'hello'},
      );
      expect(wrongMode.statusCode, 404);
    });

    test('fetchInfo 对 401 给出配对失效提示（旧 token / 被重置的二维码）', () async {
      final server = TvLanPairingServer();
      final uri = await server.start(
        mode: TvLanMode.input,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(server.stop);
      final stale = uri.replace(queryParameters: {'token': 'stale-token'});

      await expectLater(
        TvLanClient.fetchInfo(stale),
        throwsA(
          isA<TvLanException>().having(
            (e) => e.message,
            'message',
            pairExpiredMessage,
          ),
        ),
      );
    });
  });
}

Future<HttpClientResponse> _postJson(
  HttpClient client,
  Uri uri,
  Map<String, dynamic> body,
) async {
  final request = await client.postUrl(uri);
  request.headers.contentType = ContentType.json;
  request.write(jsonEncode(body));
  return request.close();
}
