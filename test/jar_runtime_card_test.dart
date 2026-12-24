import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/jar_cache_status.dart';
import 'package:lai_cui_ba/services/local_script_store.dart'
    show appDataDirectoryOverride;
import 'package:lai_cui_ba/services/store.dart';

void main() {
  late Directory temp;
  late Directory cache;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('lcb_jar_card_');
    // The card reads the production cache directory, so the whole data
    // directory has to move -- otherwise the test would look at the user's
    // real cache and pass or fail for the wrong reason.
    appDataDirectoryOverride = temp;
    cache = Directory(p.join(temp.path, 'tvbox', 'jars'))
      ..createSync(recursive: true);
  });

  tearDown(() {
    appDataDirectoryOverride = null;
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  const remoteJar = 'https://cdn.example/spider.jar';

  void writeCached(String url) {
    File(
      p.join(cache.path, jarCacheFileName(jarCacheUrlHash(url), null)),
    ).writeAsStringSync('jar');
  }

  Future<void> openResources(WidgetTester tester, AppStore store) async {
    tester.view.physicalSize = const Size(1344, 850);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('资源').first);
    await tester.pumpAndSettle();
  }

  testWidgets('tvbox 卡片标出 jar 还没下载', (tester) async {
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'tv-1',
        type: 'tvbox',
        name: '示例影视源',
        url: 'https://example.com/cfg.json',
        spider: remoteJar,
        sites: [SiteInfo(key: 'csp_1', name: '站点', api: 'csp_One')],
      ),
    );

    await openResources(tester, store);

    expect(find.text('jar 未下载 · 需兼容环境'), findsOneWidget);
  });

  testWidgets('jar 已缓存时卡片说已缓存', (tester) async {
    writeCached(remoteJar);
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'tv-2',
        type: 'tvbox',
        name: '示例影视源',
        url: 'https://example.com/cfg.json',
        spider: remoteJar,
        sites: [SiteInfo(key: 'csp_1', name: '站点', api: 'csp_One')],
      ),
    );

    await openResources(tester, store);

    expect(find.text('jar 已缓存 · 离线可用'), findsOneWidget);
    expect(find.text('jar 未下载 · 需兼容环境'), findsNothing);
  });

  testWidgets('包内自带的 jar 标为本地', (tester) async {
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'tv-3',
        type: 'tvbox',
        name: '示例影视源',
        url: 'https://example.com/cfg.json',
        spider: 'file:///C:/pack/tvbox/custom_spider_cat.jar',
        sites: [SiteInfo(key: 'csp_1', name: '站点', api: 'csp_One')],
      ),
    );

    await openResources(tester, store);

    expect(find.text('本地 jar · 随包携带'), findsOneWidget);
  });

  testWidgets('没有 spider 字段的源不显示 jar 行', (tester) async {
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'tv-4',
        type: 'tvbox',
        name: '纯接口源',
        url: 'https://example.com/cfg.json',
      ),
    );

    await openResources(tester, store);

    expect(find.textContaining('jar'), findsNothing);
  });

  testWidgets('声明了 spider 但没有 csp 站点的源不显示 jar 行', (tester) async {
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'tv-5',
        type: 'tvbox',
        name: '纯接口源',
        url: 'https://example.com/cfg.json',
        spider: remoteJar,
        sites: [SiteInfo(key: 'cms_1', name: '接口', api: 'https://a.example/api')],
      ),
    );

    await openResources(tester, store);

    // 这个源从不加载 jar，说它「jar 未下载」是噪音。
    expect(find.textContaining('jar'), findsNothing);
  });

  testWidgets('非 tvbox 源不显示 jar 行', (tester) async {
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'live-1',
        type: 'live',
        name: '直播源',
        url: 'https://example.com/list.m3u',
      ),
    );

    await openResources(tester, store);

    expect(find.textContaining('jar'), findsNothing);
  });
}
