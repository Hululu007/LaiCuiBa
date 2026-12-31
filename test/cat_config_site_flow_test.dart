import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/platform_info.dart'
    show debugPlatformOverride, LcbPlatform;
import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/source_catalogue.dart';
import 'package:lai_cui_ba/services/spider_client.dart';
import 'package:lai_cui_ba/services/spider_session.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/cat_panel_launcher.dart'
    show debugCatPanelLauncher;
import 'package:lai_cui_ba/ui/page_header.dart';
import 'package:lai_cui_ba/ui/pages/detail_page.dart';
import 'package:lai_cui_ba/ui/pages/grid_page.dart';

/// 猫源「配置」站点（baseset）：首页只显示站点声明的分类栏，点配置卡片只让
/// 源打开网页，不进入详情/二级列表。夹具模拟线上行为：无类型列表和分类列表
/// 返回同一批配置卡片，detail 回空壳（真实源在 detail 里发消息打开浏览器）。
void main() {
  const url = 'http://127.0.0.1:2333/website';
  const configSite = SiteInfo(
    key: 'nodejs_baseset',
    name: '配置',
    type: '3',
    api: 'baseset',
  );
  const contentSite = SiteInfo(
    key: 'nodejs_a',
    name: '甲站',
    type: '3',
    api: 'a',
  );

  SourceInfo source() => const SourceInfo(
    id: 'cat-config',
    type: 'cat',
    name: '猫源',
    url: 'https://example.test/cat/index.js.md5',
    homeSite: 'nodejs_baseset',
    sites: [configSite, contentSite],
  );

  group('SourceCatalogue', () {
    test('「配置」站点不重复拼「热门推荐」', () async {
      final session = _ConfigSession();
      final feed = await SourceCatalogue(session).load(
        source: source(),
        md5Url: 'https://example.test/cat/index.js.md5',
        site: configSite,
      );

      expect(feed.ok, isTrue, reason: feed.error);
      expect(feed.sections.map((s) => s.title).toList(), [url]);
      expect(
        feed.sections.single.items.map((i) => i.title).toList(),
        ['通用配置', '弹幕服务'],
      );
      // 无类型推荐位对配置站是同一批卡片，原版不显示，也不该白问一次。
      expect(
        session.calls.where((c) => c == 'category:nodejs_baseset:'),
        isEmpty,
      );
      expect(session.calls, contains('category:nodejs_baseset:setting'));
    });
  });

  group('配置卡片交互', () {
    Future<(AppStore, _ConfigSession)> pumpConfigHome(
      WidgetTester tester, {
      LcbPlatform platform = LcbPlatform.android,
    }) async {
      debugPlatformOverride = platform;
      addTearDown(() => debugPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      final session = _ConfigSession();
      final store = await AppStore.load();
      store.spider = session;
      addTearDown(() {
        store.spider = null;
      });
      await store.addSource(source());
      await store.selectSource('cat-config');
      await store.updateSettings(
        store.settings.copyWith(homeBannerEnabled: false),
      );

      tester.view.physicalSize = const Size(1600, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(LcbApp(store: store));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 400));
      return (store, session);
    }

    testWidgets('首页只有配置栏一排卡片，点通用配置弹出三方式抽屉', (tester) async {
      final (_, session) = await pumpConfigHome(tester);

      expect(find.text('热门推荐'), findsNothing);
      expect(find.text(url), findsOneWidget);
      expect(find.text('通用配置'), findsOneWidget);
      expect(find.text('弹幕服务'), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.text('通用配置'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 原版在「通用配置」卡片上拦截点击：弹出三方式抽屉，而不是交给源在
      // detail 里直接打开网页，也不进入详情/二级列表。
      expect(find.text('在应用里打开'), findsOneWidget);
      expect(find.text('用浏览器打开'), findsOneWidget);
      expect(find.text('复制地址'), findsOneWidget);
      expect(find.byType(GridPage), findsNothing);
      expect(find.byType(DetailPage), findsNothing);
      expect(find.byIcon(Icons.arrow_back), findsNothing);
      expect(
        session.calls.where((c) => c.startsWith('detail:')),
        isEmpty,
      );

      Navigator.of(tester.element(find.text('在应用里打开'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 其他配置卡片（弹幕服务）仍交给源在 detail 里打开网页。
      await tester.tap(find.text('弹幕服务'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        session.calls,
        contains('detail:nodejs_baseset:builtinDanmuApiQr'),
      );
      expect(find.byType(GridPage), findsNothing);
      expect(find.byType(DetailPage), findsNothing);
    });

    testWidgets('电脑端点通用配置直接跳浏览器，不弹三方式抽屉', (tester) async {
      final launched = <Uri>[];
      debugCatPanelLauncher = (uri) async {
        launched.add(uri);
        return true;
      };
      addTearDown(() => debugCatPanelLauncher = null);
      final (_, session) = await pumpConfigHome(
        tester,
        platform: LcbPlatform.windows,
      );

      await tester.runAsync(() async {
        await tester.tap(find.text('通用配置'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 原版电脑端：直接打开 loopback 的面板地址，没有弹框和额外动作。
      expect(launched, hasLength(1));
      expect(launched.single.host, '127.0.0.1');
      expect(launched.single.path, '/website');
      expect(find.text('在应用里打开'), findsNothing);
      expect(find.text('用浏览器打开'), findsNothing);
      expect(find.text('复制地址'), findsNothing);
      expect(find.byType(GridPage), findsNothing);
      expect(find.byType(DetailPage), findsNothing);
      expect(session.calls.where((c) => c.startsWith('detail:')), isEmpty);
    });

    testWidgets('查看全部进入配置网格后，点卡片不跳走，返回回到首页', (tester) async {
      await pumpConfigHome(tester);

      await tester.tap(find.text('查看全部'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(GridPage), findsOneWidget);

      await tester.runAsync(() async {
        await tester.tap(find.text('通用配置'));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('在应用里打开'), findsOneWidget);
      Navigator.of(tester.element(find.text('在应用里打开'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(GridPage), findsOneWidget);
      expect(find.byType(DetailPage), findsNothing);

      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(GridPage), findsNothing);
      expect(find.text('通用配置'), findsOneWidget);
    });
  });

  test('同标题换返回回调时新的回调生效', () {
    final header = LcbPageHeader('首页');
    var first = 0;
    var second = 0;
    header.push('通用配置', () => first++);
    header.push('通用配置', () => second++);
    header.goBack();
    expect(first, 0);
    expect(second, 1);
  });
}

class _ConfigSession extends SpiderSession {
  _ConfigSession()
    : super(nodePath: '', hostScript: '', bundleRoot: Directory.systemTemp);

  final List<String> calls = [];

  @override
  int? get sourcePort => 2333;

  @override
  String? get loadedId => 'cat-config';

  @override
  Future<bool> ensureLoaded({
    required String id,
    required String md5Url,
    bool force = false,
  }) async => true;

  @override
  Future<List<SpiderClass>?> home({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
  }) async {
    calls.add('home:${site.key}');
    if (site.key != 'nodejs_baseset') {
      return const [SpiderClass(typeId: '1', name: '电影')];
    }
    return const [
      SpiderClass(typeId: 'setting', name: 'http://127.0.0.1:2333/website'),
    ];
  }

  @override
  Future<SpiderList> category({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
    required String tid,
    String page = '1',
    Map<String, String> filters = const {},
  }) async {
    calls.add('category:${site.key}:$tid');
    if (site.key != 'nodejs_baseset') {
      return const SpiderList(items: [], page: 1, pageCount: 1, total: 0);
    }
    return const SpiderList(
      items: [
        MediaItem(id: 'openInternalWebsite', title: '通用配置'),
        MediaItem(id: 'builtinDanmuApiQr', title: '弹幕服务'),
      ],
      page: 1,
      pageCount: 1,
      total: 2,
    );
  }

  @override
  Future<MediaItem?> detail({
    required String sourceId,
    required String md5Url,
    required SiteInfo site,
    required String vodId,
  }) async {
    calls.add('detail:${site.key}:$vodId');
    // 配置站的 detail 在真实源里发消息打开浏览器并回空壳。
    return MediaItem(id: '', title: '', siteKey: site.key);
  }
}
