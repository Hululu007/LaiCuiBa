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

  test('扫码控制（被控）：lcb 链接打开原版输入页，/api/info 报 control', () async {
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
    // 被控与扫码输入共用同一份原版页面，不再有单独的旧镜像页。
    expect(html, contains('<title>LaiCuiBa 输入</title>'));
    expect(html, contains('和电视在同一个局域网时，可以在这里打字、当遥控器用。'));
    expect(html, contains("api('/key'"));
    expect(html, isNot(contains('扫码控制 · ')));
    expect(html, isNot(contains('id="frame"')));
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
      final pageHtml = await utf8.decodeStream(page);
      // 网页换成原版的遥控输入页：标题用应用名，正文标题用设备名。
      expect(pageHtml, contains('<title>LaiCuiBa 输入</title>'));
      expect(pageHtml, contains('<h1>LaiCuiBa</h1>'));
      expect(pageHtml, contains('和电视在同一个局域网时，可以在这里打字、当遥控器用。'));
      expect(pageHtml, contains('清空'));
      expect(pageHtml, contains('发送并确认'));
      expect(pageHtml, contains('长按确认'));
      expect(pageHtml, contains("api('/state?wait=1&seq=' + seq)"));
      expect(pageHtml, contains("api('/key'"));

      // `/?t=...&lcb=1` 链接直接打开输入页，并通过该链接发送文字。
      final lcbLink = TvLanClient.pairingLink(inputUri);
      final lcbPage = await probe.getUrl(Uri.parse(lcbLink)).then((r) => r.close());
      expect(lcbPage.statusCode, 200);
      final lcbHtml = await utf8.decodeStream(lcbPage);
      expect(lcbHtml, contains('在这里输入'));
      expect(lcbHtml, contains('发送并确认'));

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

    test('扫码输入网页：状态长轮询、输入覆盖与遥控按键按原版接口工作', () async {
      final actions = <TvLanAction>[];
      final typed = <String>[];
      var state = const TvLanInputState();
      final inputServer = TvLanPairingServer(
        deviceName: 'Redmi 22041216C',
        inputFocusProvider: () => state.active,
        inputStateProvider: () => state,
        webTextHandler: (text) {
          if (!state.active) return false;
          typed.add(text);
          state = TvLanInputState(
            active: true,
            text: text,
            placeholder: state.placeholder,
            obscure: state.obscure,
          );
          return true;
        },
        onAction: actions.add,
      );
      final inputUri = await inputServer.start(
        mode: TvLanMode.input,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(inputServer.stop);
      final client = HttpClient();
      addTearDown(client.close);
      final base = 'http://127.0.0.1:${inputUri.port}';
      final token = inputServer.token;

      // 没有口令不能读状态，也不能往电视写字或发按键。
      final denied = await _requestJson(client, 'GET', Uri.parse('$base/state'));
      expect(denied.status, 401);
      final deniedInput = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/input?t=wrong'),
        json: {'text': '打不进去'},
      );
      expect(deniedInput.status, 401);
      final deniedKey = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/key?t=wrong'),
        json: {'key': 'ok'},
      );
      expect(deniedKey.status, 401);
      expect(actions, isEmpty);

      // 无输入框：返回原版字段，active 为 false。
      final initial = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/state?t=$token'),
      );
      expect(initial.status, 200);
      expect(initial.body['name'], 'Redmi 22041216C');
      expect(initial.body['app'], 'LaiCuiBa');
      expect((initial.body['id'] as String).length, 8);
      expect(initial.body['active'], isFalse);
      expect(initial.body['text'], '');
      expect(initial.body['placeholder'], '');
      expect(initial.body['obscure'], isFalse);
      final seq0 = initial.body['seq'] as int;

      // 未聚焦时提交输入：仍返回 200，但 ok / active 都是 false。
      final rejected = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/input?t=$token'),
        json: {'text': '打不进去', 'submit': true},
      );
      expect(rejected.status, 200);
      expect(rejected.body, {'ok': false, 'active': false});
      expect(typed, isEmpty);
      expect(actions, isEmpty);

      // 聚焦输入框后状态变化：seq 递增，并回传已有文字、占位与密文标记。
      state = const TvLanInputState(
        active: true,
        text: '已有',
        placeholder: '搜索影片',
        obscure: true,
      );
      final focused = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/state?t=$token'),
      );
      expect(focused.body['active'], isTrue);
      expect(focused.body['text'], '已有');
      expect(focused.body['placeholder'], '搜索影片');
      expect(focused.body['obscure'], isTrue);
      final seq1 = focused.body['seq'] as int;
      expect(seq1, greaterThan(seq0));

      // 长轮询：seq 还是最新时请求会挂起，状态变化后带着新 seq 返回。
      final started = DateTime.now();
      final pending = _requestJson(
        client,
        'GET',
        Uri.parse('$base/state?wait=1&seq=$seq1&t=$token'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 350));
      state = const TvLanInputState(
        active: true,
        text: '正在输入',
        placeholder: '搜索影片',
      );
      final updated = await pending;
      expect(
        DateTime.now().difference(started).inMilliseconds,
        greaterThanOrEqualTo(250),
      );
      expect(updated.body['seq'], greaterThan(seq1));
      expect(updated.body['text'], '正在输入');
      expect(updated.body['obscure'], isFalse);

      // /input：整段覆盖电视输入框；submit 时补发确认键。
      final typedResp = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/input?t=$token'),
        json: {'text': '新文字', 'submit': true},
      );
      expect(typedResp.status, 200);
      expect(typedResp.body, {'ok': true});
      expect(typed, ['新文字']);
      expect(actions.single.type, TvLanActionType.key);
      expect(actions.single.key, 'ok');

      // 清空：传空串也要写进去，把电视端输入框清空，但不补确认键。
      final cleared = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/input?t=$token'),
        json: {'text': ''},
      );
      expect(cleared.body, {'ok': true});
      expect(typed.last, '');
      expect(actions, hasLength(1));

      // /key：原版 play 映射为本机 play_pause；长按确认也走 ok；未知键拒绝。
      final play = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/key?t=$token'),
        json: {'key': 'play', 'long': false},
      );
      expect(play.body, {'ok': true});
      expect(actions.last.key, 'play_pause');
      final longOk = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/key?t=$token'),
        json: {'key': 'ok', 'long': true},
      );
      expect(longOk.body, {'ok': true});
      expect(actions.last.key, 'ok');
      final unknown = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/key?t=$token'),
        json: {'key': 'zoom'},
      );
      expect(unknown.body, {'ok': false});
      expect(actions, hasLength(3));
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

    test('被控网页与扫码输入同用原版页面，并提供画面帧与屏幕尺寸', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final base = 'http://127.0.0.1:${uri.port}';

      // 被控二维码同样打开 `/?t=...&lcb=1`，页面应与扫码输入完全一致，
      // 不再返回旧的镜像页。
      final link = Uri.parse(
        'http://127.0.0.1:${uri.port}/?t=${server.token}&lcb=1',
      );
      final page = await client.getUrl(link).then((r) => r.close());
      expect(page.statusCode, 200);
      final html = await utf8.decodeStream(page);
      expect(html, contains('<title>LaiCuiBa 输入</title>'));
      expect(html, contains('<h1>LaiCuiBa</h1>'));
      expect(html, contains('和电视在同一个局域网时，可以在这里打字、当遥控器用。'));
      expect(html, contains("api('/state?wait=1&seq=' + seq)"));
      expect(html, contains("api('/input'"));
      expect(html, contains("api('/key'"));
      expect(html, isNot(contains('id="frame"')));
      expect(html, isNot(contains('id="overlay"')));
      expect(html, isNot(contains("api('frame')")));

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

    test('控制模式下 /state、/input、/key 与输入模式同样可用', () async {
      var state = const TvLanInputState(
        active: true,
        text: '已有',
        placeholder: '搜索影片',
      );
      final typed = <String>[];
      final apiTyped = <String>[];
      final webServer = TvLanPairingServer(
        deviceName: '示例电视',
        inputFocusProvider: () => state.active,
        inputStateProvider: () => state,
        onInput: apiTyped.add,
        webTextHandler: (text) {
          if (!state.active) return false;
          typed.add(text);
          state = TvLanInputState(
            active: true,
            text: text,
            placeholder: state.placeholder,
            obscure: state.obscure,
          );
          return true;
        },
        onAction: actions.add,
      );
      final webUri = await webServer.start(
        mode: TvLanMode.control,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(webServer.stop);
      final client = HttpClient();
      addTearDown(client.close);
      final base = 'http://127.0.0.1:${webUri.port}';
      final token = webServer.token;

      final page = await client.getUrl(webUri).then((r) => r.close());
      expect(
        await utf8.decodeStream(page),
        contains('<h1>示例电视</h1>'),
      );

      final status = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/state?t=$token'),
      );
      expect(status.status, 200);
      expect(status.body['name'], '示例电视');
      expect(status.body['active'], isTrue);
      expect(status.body['text'], '已有');
      expect(status.body['placeholder'], '搜索影片');

      final input = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/input?t=$token'),
        json: {'text': '电视上打字', 'submit': true},
      );
      expect(input.status, 200);
      expect(input.body, {'ok': true});
      expect(typed, ['电视上打字']);
      expect(actions.last.type, TvLanActionType.key);
      expect(actions.last.key, 'ok');

      final key = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/key?t=$token'),
        json: {'key': 'play', 'long': false},
      );
      expect(key.body, {'ok': true});
      expect(actions.last.key, 'play_pause');

      // 共享服务：被控入口的 /api/info 也返回输入框焦点，/api/input 也能收文字。
      final info = await TvLanClient.fetchInfo(webUri);
      expect(info['mode'], 'control');
      expect(info['inputFocused'], isTrue);
      expect(webServer.hasInputClient, isTrue);
      await TvLanClient.sendInput(webUri, '手机文字', confirm: true);
      expect(apiTyped, ['手机文字']);
      expect(actions.last.type, TvLanActionType.key);
      expect(actions.last.key, 'ok');

      // 没有聚焦输入框时，控制模式的 /input 同样返回 ok:false。
      state = const TvLanInputState();
      final inactive = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/input?t=$token'),
        json: {'text': '打不进去'},
      );
      expect(inactive.status, 200);
      expect(inactive.body, {'ok': false, 'active': false});
      expect(typed, hasLength(1));

      // 其他模式（如接收配置）仍拒绝这些接口。
      final receive = TvLanPairingServer();
      final receiveUri = await receive.start(
        mode: TvLanMode.receive,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(receive.stop);
      final wrongMode = await _requestJson(
        client,
        'GET',
        Uri.parse('http://127.0.0.1:${receiveUri.port}/state?t=${receive.token}'),
      );
      expect(wrongMode.status, 404);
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
    late String base;
    late HttpServer upstream;
    late String upstreamOrigin;
    late List<String> detailKeys;
    late List<(String, int, int)> playRequests;
    late List<(String, int, int, int, int)> progressEvents;
    late List<
        ({
          String path,
          String? referer,
          String? agent,
          String? range,
          String? encoding,
        })> upstreamRequests;

    final detailPayload = <String, dynamic>{
      'title': '示例影片',
      'poster': 'http://poster.test/a.jpg',
      'overview': '示例简介',
      'lines': [
        {
          'name': '线路一',
          'episodes': ['第 1 集', '第 2 集', '第 3 集'],
        },
        {
          'name': '线路二',
          'episodes': ['正片'],
        },
      ],
      'resumeLine': 1,
      'resumeIndex': 0,
      'resumeMs': 65000,
    };

    setUp(() async {
      detailKeys = [];
      playRequests = [];
      progressEvents = [];
      upstreamRequests = [];

      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstreamOrigin = 'http://127.0.0.1:${upstream.port}';
      upstream.listen((request) async {
        upstreamRequests.add((
          path: request.uri.path,
          referer: request.headers.value('referer'),
          agent: request.headers.value('user-agent'),
          range: request.headers.value(HttpHeaders.rangeHeader),
          encoding: request.headers.value(HttpHeaders.acceptEncodingHeader),
        ));
        final response = request.response;
        switch (request.uri.path) {
          case '/video.mp4':
            const all = <int>[0, 1, 2, 3, 4, 5, 6, 7, 8, 9];
            response.headers.contentType = ContentType('video', 'mp4');
            response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
            var start = 0;
            var end = all.length - 1;
            final range = request.headers.value(HttpHeaders.rangeHeader);
            if (range != null) {
              final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range);
              if (m != null) {
                start = int.parse(m.group(1)!);
                end = int.parse(m.group(2)!);
                response.statusCode = HttpStatus.partialContent;
                response.headers.set(
                  HttpHeaders.contentRangeHeader,
                  'bytes $start-$end/${all.length}',
                );
              }
            }
            response.contentLength = end - start + 1;
            response.add(all.sublist(start, end + 1));
          case '/hls/master.m3u8':
            response.headers.set(
              HttpHeaders.contentTypeHeader,
              'application/vnd.apple.mpegurl',
            );
            response.write(
              '#EXTM3U\n'
              '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
              '#EXTINF:4,\n'
              'seg-1.ts\n'
              '#EXTINF:4,\n'
              '$upstreamOrigin/hls/seg-2.ts\n',
            );
          case '/hls/key.bin':
          case '/hls/seg-1.ts':
          case '/hls/seg-2.ts':
            response.add(const <int>[9, 8, 7, 6]);
          default:
            response.statusCode = HttpStatus.notFound;
        }
        await response.close();
      });

      server = TvLanPairingServer(
        onFavorites: () => {
          'folders': [
            {'id': 'f1', 'name': '示例文件夹'},
          ],
          'items': [
            {
              'key': 'src|site|a',
              'title': '示例影片',
              'poster': 'http://poster.test/a.jpg',
              'folderId': 'f1',
              'latest': '共 8 集',
              'watched': '看到 第 2 集',
              'progress': 0.4,
            },
          ],
        },
        webDetailProvider: (key) async {
          detailKeys.add(key);
          return key == 'src|site|a' ? detailPayload : null;
        },
        webPlayProvider: (key, line, index) async {
          playRequests.add((key, line, index));
          if (key != 'src|site|a' || line != 0) return null;
          if (index == 0) {
            return TvWebMedia(
              url: '$upstreamOrigin/video.mp4',
              headers: const {
                'Referer': 'http://site.test/watch',
                'User-Agent': 'DemoAgent/1.0',
              },
            );
          }
          if (index == 1) {
            return TvWebMedia(
              url: '$upstreamOrigin/hls/master.m3u8',
              headers: const {
                'Referer': 'http://site.test/hls',
                'User-Agent': 'DemoAgent/1.0',
              },
            );
          }
          return null;
        },
        webProgressHandler: (key, line, index, position, duration) {
          progressEvents.add((key, line, index, position, duration));
        },
      );
      uri = await server.start(
        mode: TvLanMode.web,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      base = 'http://127.0.0.1:${uri.port}';
    });

    tearDown(() async {
      await server.stop();
      await upstream.close(force: true);
    });

    test('页面使用原版网页端模板，访问码为 6 位数字且仅网页模式生成', () async {
      final client = HttpClient();
      addTearDown(client.close);
      expect(server.accessCode, matches(RegExp(r'^\d{6}$')));

      final page = await client.getUrl(uri).then((r) => r.close());
      expect(page.statusCode, 200);
      final html = await utf8.decodeStream(page);
      expect(html, contains('id="loginForm"'));
      expect(html, contains('输入手机上显示的 6 位访问码'));
      expect(html, contains('id="shelf"'));
      expect(html, contains('id="detail"'));
      expect(html, contains('id="player"'));
      expect(html, contains("api('/api/favorites')"));
      expect(html, contains("api('/api/play?key='"));
      expect(html, isNot(contains('在电视上播放')));
      expect(html, isNot(contains('__APP_NAME__')));

      final receive = TvLanPairingServer();
      final receiveUri = await receive.start(
        mode: TvLanMode.receive,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(receive.stop);
      expect(receive.accessCode, isEmpty);
      final wrongMode = await _postJson(
        client,
        Uri.parse('http://127.0.0.1:${receiveUri.port}/api/login'),
        {'code': '123456'},
      );
      expect(wrongMode.statusCode, 404);
    });

    test('登录下发会话 cookie；书架、详情、播放与进度回写按原版契约', () async {
      final client = HttpClient();
      addTearDown(client.close);

      // 未登录访问任意业务接口都 401。
      expect(
        (await _get(client, Uri.parse('$base/api/favorites'))).status,
        401,
      );

      // 错误访问码 401 并返回原版提示。
      final bad = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/api/login'),
        json: {'code': '000000'},
      );
      expect(bad.status, 401);
      expect(bad.body['error'], '访问码不正确');

      // 访问码容忍界面上的「401 297」分组空格，按数字比对。
      final code = server.accessCode;
      final login = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/api/login'),
        json: {'code': '${code.substring(0, 3)} ${code.substring(3)}'},
      );
      expect(login.status, 200);
      expect(login.body['ok'], isTrue);
      final setCookie = login.headers[HttpHeaders.setCookieHeader] ?? const [];
      expect(setCookie, isNotEmpty);
      final rawCookie = setCookie.first;
      expect(rawCookie, contains('lcb_web='));
      expect(rawCookie, contains('HttpOnly'));
      final cookie = rawCookie.split(';').first;

      // 书架。
      final favs = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/favorites'),
        cookie: cookie,
      );
      expect(favs.status, 200);
      expect((favs.body['folders'] as List).first['name'], '示例文件夹');
      final item = (favs.body['items'] as List).first as Map;
      expect(item['key'], 'src|site|a');
      expect(item['title'], '示例影片');
      expect(item['folderId'], 'f1');
      expect(item['watched'], '看到 第 2 集');
      expect(item['progress'], 0.4);

      // 旧 token 链接仍可访问，错误 cookie 拒绝。
      final byToken = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/favorites?t=${server.token}'),
      );
      expect(byToken.status, 200);
      final wrongCookie = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/favorites'),
        cookie: 'lcb_web=not-a-session',
      );
      expect(wrongCookie.status, 401);

      // 详情。
      final detail = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/detail?key=${Uri.encodeQueryComponent('src|site|a')}'),
        cookie: cookie,
      );
      expect(detail.status, 200);
      expect(detail.body['title'], '示例影片');
      expect(detail.body['overview'], '示例简介');
      expect(detail.body['resumeLine'], 1);
      expect(detail.body['resumeIndex'], 0);
      expect(detail.body['resumeMs'], 65000);
      final lines = detail.body['lines'] as List;
      expect((lines.first as Map)['name'], '线路一');
      expect((lines.first as Map)['episodes'], ['第 1 集', '第 2 集', '第 3 集']);
      expect(detailKeys, ['src|site|a']);

      final missingDetail = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/detail?key=missing'),
        cookie: cookie,
      );
      expect(missingDetail.status, 404);
      expect(missingDetail.body['error'], '详情加载失败');

      // 播放地址：返回本机代理地址与是否 HLS，代理编号不可枚举。
      final direct = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/play?key=${Uri.encodeQueryComponent('src|site|a')}&line=0&index=0'),
        cookie: cookie,
      );
      expect(direct.status, 200);
      final directUrl = direct.body['url'] as String;
      expect(
        directUrl,
        matches(RegExp(r'^/api/media/[A-Za-z0-9_-]{8,}$')),
      );
      expect(direct.body['hls'], isFalse);

      final hls = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/play?key=${Uri.encodeQueryComponent('src|site|a')}&line=0&index=1'),
        cookie: cookie,
      );
      expect(hls.status, 200);
      expect(hls.body['hls'], isTrue);
      expect(hls.body['url'], isNot(directUrl));

      final missingPlay = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/play?key=missing&line=0&index=0'),
        cookie: cookie,
      );
      expect(missingPlay.status, 502);
      expect(missingPlay.body['error'], '获取播放地址失败');
      expect(playRequests, [
        ('src|site|a', 0, 0),
        ('src|site|a', 0, 1),
        ('missing', 0, 0),
      ]);

      // 进度回写。
      final progress = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/api/progress'),
        cookie: cookie,
        json: {
          'key': 'src|site|a',
          'line': 0,
          'index': 1,
          'position': 12345,
          'duration': 600000,
        },
      );
      expect(progress.status, 200);
      expect(progress.body['ok'], isTrue);
      expect(progressEvents, [('src|site|a', 0, 1, 12345, 600000)]);

      final noAuthProgress = await _requestJson(
        client,
        'POST',
        Uri.parse('$base/api/progress'),
        json: {'key': 'src|site|a'},
      );
      expect(noAuthProgress.status, 401);
      expect(progressEvents, hasLength(1));
    });

    test('媒体代理透传 Range 与源站请求头，复制出的地址不依赖 cookie', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final cookie = await _login(client, server);

      final play = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/play?key=${Uri.encodeQueryComponent('src|site|a')}&line=0&index=0'),
        cookie: cookie,
      );
      final mediaUrl = '$base${play.body['url']}';

      // 外部播放器打开「复制播放地址」：不带 cookie 也应可播放。
      final full = await _requestBytes(client, 'GET', Uri.parse(mediaUrl));
      expect(full.status, 200);
      expect(full.bytes, [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]);
      expect(full.headers.value(HttpHeaders.contentTypeHeader), 'video/mp4');
      final first = upstreamRequests.last;
      expect(first.path, '/video.mp4');
      expect(first.referer, 'http://site.test/watch');
      expect(first.agent, 'DemoAgent/1.0');
      expect(first.encoding, 'identity');
      expect(first.range, isNull);

      final request = await client.getUrl(Uri.parse(mediaUrl));
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=2-5');
      final partial = await request.close();
      expect(partial.statusCode, 206);
      expect(partial.headers.value(HttpHeaders.contentRangeHeader), 'bytes 2-5/10');
      expect(partial.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
      final partialBytes = await partial.fold<List<int>>(
        <int>[],
        (all, chunk) => all..addAll(chunk),
      );
      expect(partialBytes, [2, 3, 4, 5]);
      expect(upstreamRequests.last.range, 'bytes=2-5');

      final missing = await client
          .getUrl(Uri.parse('$base/api/media/not-a-real-id'))
          .then((r) => r.close());
      expect(missing.statusCode, 404);
      await missing.drain<void>();
    });

    test('m3u8 播放列表改写密钥与分片地址，分片继续带源站请求头', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final cookie = await _login(client, server);

      final play = await _requestJson(
        client,
        'GET',
        Uri.parse('$base/api/play?key=${Uri.encodeQueryComponent('src|site|a')}&line=0&index=1'),
        cookie: cookie,
      );
      expect(play.body['hls'], isTrue);
      final mediaUrl = '$base${play.body['url']}';

      final playlist = await _requestBytes(client, 'GET', Uri.parse(mediaUrl));
      expect(playlist.status, 200);
      expect(
        playlist.headers.value(HttpHeaders.contentTypeHeader),
        'application/vnd.apple.mpegurl; charset=utf-8',
      );
      expect(playlist.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
      final text = utf8.decode(playlist.bytes);
      expect(text, startsWith('#EXTM3U\n'));
      expect(text, contains('#EXT-X-KEY:METHOD=AES-128,URI="/api/media/'));
      expect(text, isNot(contains('key.bin')));
      expect(text, isNot(contains('seg-1.ts')));
      expect(text, isNot(contains(upstreamOrigin)));
      final segmentLines = text
          .split('\n')
          .where((line) => line.isNotEmpty && !line.startsWith('#'))
          .toList();
      expect(segmentLines, hasLength(2));
      for (final line in segmentLines) {
        expect(line, matches(RegExp(r'^/api/media/[A-Za-z0-9_-]{8,}$')));
      }

      final keyId = RegExp(r'URI="(/api/media/[^"]+)"').firstMatch(text)!.group(1)!;
      final keyBytes = await _requestBytes(client, 'GET', Uri.parse('$base$keyId'));
      expect(keyBytes.status, 200);
      expect(keyBytes.bytes, [9, 8, 7, 6]);
      final keyUpstream = upstreamRequests.last;
      expect(keyUpstream.path, '/hls/key.bin');
      expect(keyUpstream.referer, 'http://site.test/hls');
      expect(keyUpstream.agent, 'DemoAgent/1.0');

      final segmentBytes = await _requestBytes(
        client,
        'GET',
        Uri.parse('$base${segmentLines.last}'),
      );
      expect(segmentBytes.status, 200);
      expect(segmentBytes.bytes, [9, 8, 7, 6]);
      final segUpstream = upstreamRequests.last;
      expect(segUpstream.path, '/hls/seg-2.ts');
      expect(segUpstream.referer, 'http://site.test/hls');
      expect(segUpstream.agent, 'DemoAgent/1.0');
    });

    test('连续输错 5 次访问码自动轮换并通知宿主，正确登录重置计数', () async {
      final rotateServer = TvLanPairingServer();
      var rotations = 0;
      rotateServer.onAccessCodeChanged = () => rotations++;
      final rotateUri = await rotateServer.start(
        mode: TvLanMode.web,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      addTearDown(rotateServer.stop);
      final client = HttpClient();
      addTearDown(client.close);
      final loginUrl = Uri.parse('http://127.0.0.1:${rotateUri.port}/api/login');
      final initial = rotateServer.accessCode;
      expect(initial, matches(RegExp(r'^\d{6}$')));

      Future<int> failLogin(String code) async =>
          (await _postJson(client, loginUrl, {'code': code})).statusCode;

      // 错 4 次不轮换；随后正确登录把计数清零。
      for (var i = 0; i < 4; i++) {
        expect(await failLogin('000000'), 401);
      }
      expect(rotateServer.accessCode, initial);
      expect(rotations, 0);
      final reset = await _postJson(client, loginUrl, {'code': initial});
      expect(reset.statusCode, 200);
      await reset.drain<void>();

      // 再错 4 次仍不轮换，第 5 次才换新。
      for (var i = 0; i < 4; i++) {
        expect(await failLogin('000000'), 401);
      }
      expect(rotateServer.accessCode, initial);
      expect(rotations, 0);
      expect(await failLogin('000000'), 401);
      final rotated = rotateServer.accessCode;
      expect(rotated, isNot(initial));
      expect(rotated, matches(RegExp(r'^\d{6}$')));
      expect(rotations, 1);

      // 旧访问码失效，新访问码可登录。
      expect(await failLogin(initial), 401);
      final ok = await _postJson(client, loginUrl, {'code': rotated});
      expect(ok.statusCode, 200);
      await ok.drain<void>();
    });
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
}


Future<String> _login(HttpClient client, TvLanPairingServer server) async {
  final request = await client.postUrl(
    Uri.parse(
      'http://127.0.0.1:${server.uri!.port}/api/login',
    ),
  );
  request.headers.contentType = ContentType.json;
  request.write(jsonEncode({'code': server.accessCode}));
  final response = await request.close();
  expect(response.statusCode, 200);
  await response.drain<void>();
  final cookies = response.headers[HttpHeaders.setCookieHeader] ?? const [];
  return cookies.first.split(';').first;
}

Future<({int status, HttpHeaders headers, Map<String, dynamic> body})>
    _requestJson(
  HttpClient client,
  String method,
  Uri uri, {
  Object? json,
  String? cookie,
}) async {
  final request = await client.openUrl(method, uri);
  if (cookie != null) request.headers.set(HttpHeaders.cookieHeader, cookie);
  if (json != null) {
    request.headers.contentType = ContentType.json;
    request.write(jsonEncode(json));
  }
  final response = await request.close();
  final text = await utf8.decodeStream(response);
  Map<String, dynamic> body;
  try {
    final decoded = text.isEmpty ? const <String, dynamic>{} : jsonDecode(text);
    body = decoded is Map<String, dynamic> ? decoded : const {};
  } on FormatException {
    body = const {};
  }
  return (status: response.statusCode, headers: response.headers, body: body);
}

Future<({int status, HttpHeaders headers, List<int> bytes})> _requestBytes(
  HttpClient client,
  String method,
  Uri uri, {
  String? cookie,
}) async {
  final request = await client.openUrl(method, uri);
  if (cookie != null) request.headers.set(HttpHeaders.cookieHeader, cookie);
  final response = await request.close();
  final bytes = await response.fold<List<int>>(
    <int>[],
    (all, chunk) => all..addAll(chunk),
  );
  return (status: response.statusCode, headers: response.headers, bytes: bytes);
}

Future<({int status, HttpHeaders headers})> _get(
  HttpClient client,
  Uri uri,
) async {
  final response = await client.getUrl(uri).then((r) => r.close());
  await response.drain<void>();
  return (status: response.statusCode, headers: response.headers);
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
