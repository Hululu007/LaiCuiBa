import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/cat_control.dart';
import 'package:lai_cui_ba/services/spider_session.dart';
import 'package:lai_cui_ba/services/store.dart';

/// 猫源直链先统一走 `/play`（拿源附加的请求头/转换后的地址）；站点不实现
/// `/play` 直链时回退 detail 已给的直链并按站点记忆。每个站点一种响应形状，
/// 逐站断言回退与不回退的边界。
void main() {
  HttpServer? spiderServer;
  Directory? bundleDir;
  late AppStore store;
  late SpiderSession session;
  late _FakeControl control;
  final playCalls = <String>[];

  const directUrl = 'https://cdn.example/direct.m3u8';

  setUp(() async {
    playCalls.clear();
    spiderServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    spiderServer!.listen((request) async {
      final path = request.uri.path;
      await utf8.decoder.bind(request).join();
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (!path.endsWith('/play')) {
        response.statusCode = HttpStatus.notFound;
        await response.close();
        return;
      }
      final key = path.split('/')[2];
      playCalls.add(key);
      switch (key) {
        case 'drop':
          // 连接直接断开：等同超时/不可达，onStatus 不会被回调。
          final socket = await response.detachSocket();
          socket.destroy();
          return;
        case 'missing':
          response.statusCode = HttpStatus.notFound;
          response.write(jsonEncode({'error': 'no such vod'}));
        case 'ok':
          response.write(
            jsonEncode({
              'url': 'https://cdn.example/from-play.m3u8',
              'header': {'User-Agent': 'PlayUA'},
            }),
          );
        case 'auth':
          response.statusCode = 401;
          response.write(
            jsonEncode({'code': 'PANEL_LOGIN_REQUIRED', 'message': '请先登录配置面板'}),
          );
        case 'boom':
          response.statusCode = 500;
          response.write(jsonEncode({'error': 'boom'}));
        case 'unknown':
          response.write(jsonEncode({'error': 'unknown action'}));
        case 'empty':
          response.write(jsonEncode({}));
      }
      await response.close();
    });

    bundleDir = Directory.systemTemp.createTempSync('lcb-cat-play-');
    File(
      '${bundleDir!.path}${Platform.pathSeparator}index.js',
    ).writeAsStringSync('module.exports = { start(){} };');
    final fileUrl = Uri.file(
      '${bundleDir!.path}${Platform.pathSeparator}index.js',
    ).toString();

    SharedPreferences.setMockInitialValues({'seeded': true});
    store = await AppStore.load();
    control = _FakeControl(spiderServer!.port);
    session = SpiderSession(
      nodePath: '',
      hostScript: '',
      bundleRoot: bundleDir!,
      hostFactory: () => control,
    );
    store.spider = session;
    await store.addSource(
      SourceInfo(
        id: 'cat-demo',
        type: 'cat',
        name: '演示猫源',
        url: fileUrl,
        homeSite: 'nodejs_ok',
        sites: const [
          SiteInfo(
            key: 'nodejs_missing',
            name: '不兼容站',
            type: '3',
            api: 'missing',
          ),
          SiteInfo(key: 'nodejs_ok', name: '带请求头站', type: '3', api: 'ok'),
          SiteInfo(key: 'nodejs_auth', name: '需登录站', type: '3', api: 'auth'),
          SiteInfo(key: 'nodejs_boom', name: '500 站', type: '3', api: 'boom'),
          SiteInfo(
            key: 'nodejs_unknown',
            name: '未知动作站',
            type: '3',
            api: 'unknown',
          ),
          SiteInfo(key: 'nodejs_empty', name: '空回复站', type: '3', api: 'empty'),
          SiteInfo(key: 'nodejs_drop', name: '断连站', type: '3', api: 'drop'),
        ],
      ),
    );
    await store.selectSource('cat-demo');
  });

  tearDown(() async {
    store.spider = null;
    await session.close();
    await spiderServer?.close(force: true);
    if (bundleDir != null && bundleDir!.existsSync()) {
      bundleDir!.deleteSync(recursive: true);
    }
  });

  MediaItem itemFor(String site) => MediaItem(
    id: 'v1',
    title: '演示片',
    siteKey: 'nodejs_$site',
    playLines: const [
      PlayLine(
        name: '线路A',
        episodes: [PlayEpisode(label: '正片', url: directUrl)],
      ),
    ],
  );

  test('直链先走 /play，成功时采用源返回的地址与请求头', () async {
    final target = await store.playTargetReal(
      itemFor('ok'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(target?.url, 'https://cdn.example/from-play.m3u8');
    expect(target?.headers['User-Agent'], 'PlayUA');
    expect(playCalls, ['ok']);
  });

  test('/play 404 回退直链，并按站点记住不再探测', () async {
    final item = itemFor('missing');
    int? status;
    final first = await store.playTargetReal(
      item,
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
      onPlayStatus: (code, _) => status = code,
    );
    expect(first?.url, directUrl);
    expect(status, 404);
    expect(playCalls, ['missing']);
    expect(
      store.catPanelSession.isDirectPlaySite('cat-demo', 'nodejs_missing'),
      isTrue,
    );

    // 第二次同站点直接播直链，不再发 /play。
    final second = await store.playTargetReal(
      item,
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(second?.url, directUrl);
    expect(playCalls, ['missing']);
  });

  test('只记住不兼容的站点，其它站点照常走 /play', () async {
    await store.playTargetReal(
      itemFor('missing'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    final ok = await store.playTargetReal(
      itemFor('ok'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(ok?.url, 'https://cdn.example/from-play.m3u8');
    expect(playCalls, ['missing', 'ok']);
  });

  test('unknown action 也视为源不兼容并回退直链', () async {
    final target = await store.playTargetReal(
      itemFor('unknown'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(target?.url, directUrl);
    expect(playCalls, ['unknown']);
    expect(
      store.catPanelSession.isDirectPlaySite('cat-demo', 'nodejs_unknown'),
      isTrue,
    );
  });

  test('401 不回退直链，状态透出给调用方且不记成直链站', () async {
    int? status;
    Map<String, dynamic>? body;
    final target = await store.playTargetReal(
      itemFor('auth'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
      onPlayStatus: (code, result) {
        status = code;
        body = result;
      },
    );
    expect(target, isNull);
    expect(status, 401);
    expect(body?['code'], 'PANEL_LOGIN_REQUIRED');
    expect(
      store.catPanelSession.isDirectPlaySite('cat-demo', 'nodejs_auth'),
      isFalse,
    );
  });

  test('5xx 不回退直链，也不记成直链站（下次仍重新探测）', () async {
    final first = await store.playTargetReal(
      itemFor('boom'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(first, isNull);
    final second = await store.playTargetReal(
      itemFor('boom'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(second, isNull);
    expect(playCalls, ['boom', 'boom']);
    expect(
      store.catPanelSession.isDirectPlaySite('cat-demo', 'nodejs_boom'),
      isFalse,
    );
  });

  test('连接中断（无状态码，等同超时）不回退直链', () async {
    final target = await store.playTargetReal(
      itemFor('drop'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(target, isNull);
    expect(playCalls, ['drop']);
    expect(
      store.catPanelSession.isDirectPlaySite('cat-demo', 'nodejs_drop'),
      isFalse,
    );
  });

  test('200 但无可用地址不算源不兼容，不回退直链', () async {
    final target = await store.playTargetReal(
      itemFor('empty'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(target, isNull);
    expect(
      store.catPanelSession.isDirectPlaySite('cat-demo', 'nodejs_empty'),
      isFalse,
    );
  });

  test('没有直链时（凭证串仍走 /play）404 不回退也不记站点', () async {
    final target = await store.playTargetReal(
      const MediaItem(id: 'v1', title: '演示片', siteKey: 'nodejs_missing'),
      flag: '线路A',
      nid: 0,
      playId: 'demo*credential',
    );
    expect(target, isNull);
    expect(playCalls, ['missing']);
    expect(
      store.catPanelSession.isDirectPlaySite('cat-demo', 'nodejs_missing'),
      isFalse,
    );
  });

  test('站点找不到时直链仍能播放（不因统一 /play 回归）', () async {
    final target = await store.playTargetReal(
      const MediaItem(id: 'v1', title: '演示片', siteKey: 'nodejs_unknown_site'),
      flag: '线路A',
      nid: 0,
      directUrl: directUrl,
    );
    expect(target?.url, directUrl);
    expect(playCalls, isEmpty);
  });
}

class _FakeControl implements CatControl {
  _FakeControl(this.port);

  final int port;

  @override
  bool get isRunning => true;

  @override
  Future<int> start({int controlPort = 0}) async => controlPort;

  @override
  Future<int> loadSource(String id, String dir) async => port;

  @override
  Future<void> unloadSource(String id) async {}

  @override
  Future<void> stop() async {}
}
