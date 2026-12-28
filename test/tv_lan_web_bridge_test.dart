// Shell 注册给网页端服务的真实数据能力：
// 收藏列表结构、详情/续播映射、播放地址解析与进度回写。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/tv_lan_host.dart';
import 'package:lai_cui_ba/services/tv_lan_pairing.dart';
import 'package:lai_cui_ba/services/tv_mirror.dart';
import 'package:lai_cui_ba/services/ui_locale.dart';

Future<AppStore> _pumpShell(WidgetTester tester) async {
  UiLocale.debugReset();
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await tester.pumpWidget(LcbApp(store: store));
  await tester.pump(const Duration(milliseconds: 900));
  return store;
}

void main() {
  testWidgets('Shell 为网页端提供收藏/详情/播放/进度四项真实能力', (tester) async {
    addTearDown(TvLanBridge.clear);
    addTearDown(TvLanHost.instance.stop);

    final store = await _pumpShell(tester);
    await store.createFavoriteFolder('示例文件夹');
    final folderId = store.favoriteFolders.single.id;
    await store.toggleFavorite(
      FavoriteEntry(
        key: 'src|site|a',
        sourceId: 'src',
        title: '示例影片',
        poster: 'http://poster.test/a.jpg',
        siteKey: 'site',
        vodId: 'a',
        folderId: folderId,
        latest: '共 8 集',
      ),
    );
    await store.putHistory(
      const HistoryEntry(
        key: 'src|site|a',
        sourceId: 'src',
        title: '示例影片',
        poster: 'http://poster.test/history.jpg',
        episode: '第 2 集',
        episodeIndex: 1,
        positionMs: 60000,
        durationMs: 600000,
        updatedAt: 1700000000000,
        siteKey: 'site',
        vodId: 'a',
        flag: '线路一',
      ),
    );
    const detail = MediaItem(
      id: 'a',
      title: '示例影片',
      image: 'http://poster.test/detail.jpg',
      overview: '示例简介',
      siteKey: 'site',
      episodes: ['第 1 集', '第 2 集'],
      playLines: [
        PlayLine(
          name: '线路一',
          episodes: [
            PlayEpisode(label: '第 1 集', url: 'http://cdn.test/1.mp4'),
            PlayEpisode(label: '第 2 集', url: 'http://cdn.test/2.mp4'),
          ],
        ),
        PlayLine(
          name: '线路二',
          episodes: [PlayEpisode(label: '正片', url: 'http://cdn.test/full.mp4')],
        ),
      ],
    );
    store.detailStub = (item) async => detail;
    addTearDown(() => store.detailStub = null);

    // 1. 收藏列表：folders/items 契约与历史进度映射。
    final payload = TvLanBridge.favoritesProvider!.call();
    expect((payload['folders'] as List).single, {
      'id': folderId,
      'name': '示例文件夹',
    });
    final item = (payload['items'] as List).single as Map;
    expect(item['key'], 'src|site|a');
    expect(item['title'], '示例影片');
    expect(item['poster'], 'http://poster.test/a.jpg');
    expect(item['folderId'], folderId);
    expect(item['latest'], '共 8 集');
    expect(item['watched'], '看到 第 2 集');
    expect(item['progress'], closeTo(0.1, 0.0001));

    // 2. 详情：标题/简介/线路/选集/续播位置，历史线路对不上时不续播。
    final detailJson =
        await TvLanBridge.webDetailProvider!.call('src|site|a');
    expect(detailJson, isNotNull);
    final detailData = detailJson!;
    expect(detailData['title'], '示例影片');
    expect(detailData['poster'], 'http://poster.test/detail.jpg');
    expect(detailData['overview'], '示例简介');
    expect(detailData['resumeLine'], 0);
    expect(detailData['resumeIndex'], 1);
    expect(detailData['resumeMs'], 60000);
    final lines = detailData['lines'] as List;
    expect(lines, [
      {
        'name': '线路一',
        'episodes': ['第 1 集', '第 2 集'],
      },
      {
        'name': '线路二',
        'episodes': ['正片'],
      },
    ]);
    expect(await TvLanBridge.webDetailProvider!.call('missing'), isNull);

    // 3. 播放：按线路与集数取上游地址，越界返回 null。
    final play = await TvLanBridge.webPlayProvider!.call('src|site|a', 0, 1);
    expect(play, isNotNull);
    expect(play!.url, 'http://cdn.test/2.mp4');
    expect(play.headers, isEmpty);
    expect(await TvLanBridge.webPlayProvider!.call('src|site|a', 0, 9), isNull);
    expect(await TvLanBridge.webPlayProvider!.call('src|site|a', 9, 0), isNull);

    // 4. 进度回写：更新历史，收藏列表随之刷新观看状态与进度条。
    TvLanBridge.webProgressHandler!.call(
      'src|site|a',
      1,
      0,
      120000,
      600000,
    );
    await tester.pumpAndSettle();
    final updated = store.history.single;
    expect(updated.episode, '正片');
    expect(updated.episodeIndex, 0);
    expect(updated.positionMs, 120000);
    expect(updated.durationMs, 600000);
    expect(updated.flag, '线路二');
    expect(updated.isFavorite, isTrue);
    final refreshed = TvLanBridge.favoritesProvider!.call();
    final refreshedItem = (refreshed['items'] as List).single as Map;
    expect(refreshedItem['watched'], '看到 正片');
    expect(refreshedItem['progress'], closeTo(0.2, 0.0001));
  });

  testWidgets('浏览收藏后状态会在 Shell 销毁时解绑网页端桥接并停止服务', (tester) async {
    addTearDown(TvLanBridge.clear);
    addTearDown(TvLanHost.instance.stop);

    await _pumpShell(tester);
    expect(TvLanBridge.webPlayProvider, isNotNull);
    final fake = _NoopWebServer(
      Uri.parse('http://192.168.1.8:8765/?token=token123'),
    );
    TvLanHost.debugServerOverride = fake;
    addTearDown(() => TvLanHost.debugServerOverride = null);
    await TvLanHost.instance.start(
      TvLanMode.web,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(TvLanBridge.webPlayProvider, isNull);
    expect(TvLanBridge.webDetailProvider, isNull);
    expect(TvLanBridge.webProgressHandler, isNull);
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isFalse);
  });
}


class _NoopWebServer extends TvLanPairingServer {
  _NoopWebServer(this.fixedUri);

  final Uri fixedUri;

  @override
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
    String? token,
  }) async => fixedUri;

  @override
  Future<void> stop() async {}
}
