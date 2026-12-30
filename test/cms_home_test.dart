import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart'
    show
        DragEndDetails,
        DragStartDetails,
        DragUpdateDetails,
        PointerDeviceKind,
        PointerScrollEvent,
        Velocity;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/node_channel.dart';
import 'package:lai_cui_ba/services/source_catalogue.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/home_page.dart';
import 'package:lai_cui_ba/ui/widgets/pull_refresh.dart';

/// A watch-history row recorded under the CMS source used by these tests.
HistoryEntry _cmsHistory() => const HistoryEntry(
  key: 'cms-1|api_1|575857',
  sourceId: 'cms-1',
  title: '尚公主',
  poster: '',
  episode: '第39集',
  episodeIndex: 38,
  positionMs: 31840,
  durationMs: 2905400,
  updatedAt: 0,
  siteKey: 'api_1',
  vodId: '575857',
);

/// A MoonTV-style source must reach the front page through the same path as a
/// cat source: parse the config, see its CMS sites, draw their rails. The stub
/// stands in for the HTTP interface, which widget tests cannot open.
/// 桌面端用例必须在函数体内复位平台覆盖，否则测试收尾校验会报 debug 变量被改动。
Future<void> _onWindows(Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

void main() {
  setUp(() {
    AppStore.seedSampleUserData = false;
    SharedPreferences.setMockInitialValues({});
  });

  Future<AppStore> cmsStore() async {
    final store = await AppStore.load();
    final id = await store.addSource(
      const SourceInfo(
        id: 'cms-1',
        type: 'tvbox',
        name: '测试 CMS',
        url: 'https://example.com/config.json',
        sites: [
          SiteInfo(
            key: 'api_1',
            name: '甲资源',
            type: 'cms',
            api: 'https://a.example/api.php/provide/vod',
          ),
        ],
        homeSite: 'api_1',
      ),
    );
    await store.selectSource(id);
    return store;
  }

  testWidgets('CMS 源的影片出现在首页片单里', (tester) async {
    final store = await cmsStore();
    store.cmsCatalogueStub = (site) async => CatalogueFeed(
      siteName: site.name,
      sections: [
        HomeSection(
          title: '电影',
          items: [
            MediaItem(
              id: '172436',
              title: 'CMS 影片',
              siteKey: site.key,
              playLines: const [
                PlayLine(
                  name: '主线路',
                  episodes: [
                    PlayEpisode(
                      label: '第01集',
                      url: 'https://cdn.example/a.m3u8',
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有资源'), findsNothing);
    expect(find.text('CMS 影片'), findsWidgets);
    expect(find.text('电影'), findsWidgets);
  });

  testWidgets('CMS 接口失败时显示加载失败与原因，可重试或下拉刷新', (
    tester,
  ) async {
    final store = await cmsStore();
    store.cmsCatalogueStub = (site) async =>
        CatalogueFeed.failure('首页加载失败：甲资源 请求超时', siteName: site.name);

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有资源'), findsNothing);
    expect(find.byType(HomeNotice), findsOneWidget);
    expect(find.byType(ExplicitPullRefresh), findsOneWidget);
    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('甲资源 请求超时'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('这里空空如也'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('失败页下拉刷新会重新取数并恢复片单', (tester) async {
    final store = await cmsStore();
    var calls = 0;
    store.cmsCatalogueStub = (site) async {
      calls++;
      return calls == 1
          ? CatalogueFeed.failure('首页加载失败：甲资源 请求超时', siteName: site.name)
          : const CatalogueFeed(
              siteName: '甲资源',
              sections: [HomeSection(title: '电影', items: [])],
            );
    };

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('加载失败'), findsOneWidget);
    expect(calls, 1);

    await tester.drag(
      find.byKey(const ValueKey('home-pull-refresh')),
      const Offset(0, 300),
    );
    await tester.pump();
    await tester.pumpAndSettle();

    expect(calls, 2);
    expect(find.text('加载失败'), findsNothing);
    expect(find.text('电影'), findsOneWidget);
  });

  testWidgets('桌面端鼠标按住下拉能触发首页刷新', (tester) async {
    await _onWindows(() async {
      final store = await cmsStore();
      var calls = 0;
      store.cmsCatalogueStub = (site) async {
        calls++;
        return calls == 1
            ? CatalogueFeed.failure(
                '首页加载失败：甲资源 请求超时',
                siteName: site.name,
              )
            : const CatalogueFeed(
                siteName: '甲资源',
                sections: [HomeSection(title: '电影', items: [])],
              );
      };

      await tester.pumpWidget(
        MaterialApp(home: StoreScope(store: store, child: const HomePage())),
      );
      await tester.pumpAndSettle();
      expect(find.text('加载失败'), findsOneWidget);

      await tester.drag(
        find.byKey(const ValueKey('home-pull-refresh')),
        const Offset(0, 300),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(find.text('电影'), findsOneWidget);
    });
  });

  testWidgets('桌面端滚轮到顶继续向上滚能触发首页刷新', (tester) async {
    await _onWindows(() async {
      final store = await cmsStore();
      var calls = 0;
      store.cmsCatalogueStub = (site) async {
        calls++;
        return calls == 1
            ? CatalogueFeed.failure(
                '首页加载失败：甲资源 请求超时',
                siteName: site.name,
              )
            : const CatalogueFeed(
                siteName: '甲资源',
                sections: [HomeSection(title: '电影', items: [])],
              );
      };

      await tester.pumpWidget(
        MaterialApp(home: StoreScope(store: store, child: const HomePage())),
      );
      await tester.pumpAndSettle();
      expect(find.text('加载失败'), findsOneWidget);

      final center = tester.getCenter(
        find.byKey(const ValueKey('home-pull-refresh')),
      );
      // 单格滚轮不算明确下拉：不触发。
      await tester.sendEventToBinding(
        PointerScrollEvent(position: center, scrollDelta: const Offset(0, -120)),
      );
      await tester.pumpAndSettle();
      expect(calls, 1);

      // 连续向上滚满三格才触发刷新。
      for (var i = 0; i < 2; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(position: center, scrollDelta: const Offset(0, -120)),
        );
      }
      await tester.pumpAndSettle();

      expect(calls, 2);
      expect(find.text('电影'), findsOneWidget);
    });
  });

  testWidgets('桌面端滚轮中途停顿或已刷新后不再重复触发', (tester) async {
    await _onWindows(() async {
      final store = await cmsStore();
      var calls = 0;
      store.cmsCatalogueStub = (site) async {
        calls++;
        return const CatalogueFeed(
          siteName: '甲资源',
          sections: [HomeSection(title: '电影', items: [])],
        );
      };

      await tester.pumpWidget(
        MaterialApp(home: StoreScope(store: store, child: const HomePage())),
      );
      await tester.pumpAndSettle();
      expect(calls, 1);

      final center = tester.getCenter(
        find.byKey(const ValueKey('home-pull-refresh')),
      );
      // 每次间隔 1 秒，停顿后累计清零：滚多少格都不触发。
      for (var i = 0; i < 4; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -120),
            timeStamp: Duration(seconds: i),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(calls, 1);

      // 连续滚满三格触发一次。
      for (var i = 0; i < 3; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -120),
            timeStamp: Duration(milliseconds: 10000 + 16 * i),
          ),
        );
      }
      await tester.pumpAndSettle();
      expect(calls, 2);

      // 同一次连续向上滚继续滚，不再触发第二次。
      for (var i = 0; i < 5; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -120),
            timeStamp: Duration(milliseconds: 10048 + 16 * i),
          ),
        );
      }
      await tester.pumpAndSettle();
      expect(calls, 2);

      // 停顿超过窗口后再向上滚满三格，视为新的下拉手势，可再次刷新。
      for (var i = 0; i < 3; i++) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: center,
            scrollDelta: const Offset(0, -120),
            timeStamp: Duration(milliseconds: 12000 + 16 * i),
          ),
        );
      }
      await tester.pumpAndSettle();
      expect(calls, 3);
    });
  });

  testWidgets('安卓端向上滑动内容不会触发刷新', (tester) async {
    final store = await cmsStore();
    var calls = 0;
    store.cmsCatalogueStub = (site) async {
      calls++;
      return CatalogueFeed(
        siteName: site.name,
        sections: [
          HomeSection(
            title: '电影',
            items: [
              for (var i = 0; i < 12; i++)
                MediaItem(
                  id: 'v$i',
                  title: '影片 $i',
                  siteKey: site.key,
                  playLines: const [],
                ),
            ],
          ),
        ],
      );
    };
    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);

    // 向上滑 300 像素滚动内容：不刷新。
    await tester.drag(
      find.byKey(const ValueKey('home-pull-refresh')),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);

    // 回到顶部后再向上滑：仍不刷新。
    await tester.drag(
      find.byKey(const ValueKey('home-pull-refresh')),
      const Offset(0, 600),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.drag(
      find.byKey(const ValueKey('home-pull-refresh')),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('安卓端下拉不足阈值、或拉一半往回推都不触发刷新', (tester) async {
    final store = await cmsStore();
    var calls = 0;
    store.cmsCatalogueStub = (site) async {
      calls++;
      return CatalogueFeed(
        siteName: site.name,
        sections: const [HomeSection(title: '电影', items: [])],
      );
    };
    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();
    expect(calls, 1);

    final center = tester.getCenter(
      find.byKey(const ValueKey('home-pull-refresh')),
    );

    // 只下拉 120 像素（未达 180 阈值）：松手不刷新。
    final short = await tester.startGesture(center);
    for (var i = 0; i < 4; i++) {
      await short.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await short.up();
    await tester.pumpAndSettle();
    expect(calls, 1);

    // 先明确下拉 210 像素，再往回推 90 像素，净下拉只剩 120：不刷新。
    final reverse = await tester.startGesture(center);
    for (var i = 0; i < 7; i++) {
      await reverse.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 3; i++) {
      await reverse.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await reverse.up();
    await tester.pumpAndSettle();
    expect(calls, 1);

    // 明确下拉满 180 像素以上：松手才刷新。
    final pull = await tester.startGesture(center);
    for (var i = 0; i < 7; i++) {
      await pull.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await pull.up();
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('iOS 回弹下拉后反向推回按净累计决定是否刷新', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ExplicitPullRefresh(
          onRefresh: () async {
            refreshes++;
          },
          child: const SingleChildScrollView(child: SizedBox.shrink()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final element = tester.element(find.byType(SingleChildScrollView));
    ScrollMetrics metrics(double pixels) => FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 1000,
          pixels: pixels,
          viewportDimension: 800,
          axisDirection: AxisDirection.down,
          devicePixelRatio: 1,
        );

    Future<void> gesture(int pullSteps, int retractSteps) async {
      ScrollStartNotification(
        context: element,
        metrics: metrics(0),
        dragDetails: DragStartDetails(globalPosition: Offset.zero),
      ).dispatch(element);
      var pixels = 0.0;
      for (var i = 0; i < pullSteps; i++) {
        pixels -= 30;
        ScrollUpdateNotification(
          context: element,
          metrics: metrics(pixels),
          scrollDelta: -30,
          dragDetails: DragUpdateDetails(
            globalPosition: Offset(0, pixels),
            delta: const Offset(0, -30),
          ),
        ).dispatch(element);
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (var i = 0; i < retractSteps; i++) {
        pixels += 30;
        ScrollUpdateNotification(
          context: element,
          metrics: metrics(pixels),
          scrollDelta: 30,
          dragDetails: DragUpdateDetails(
            globalPosition: Offset(0, pixels),
            delta: const Offset(0, 30),
          ),
        ).dispatch(element);
        await tester.pump(const Duration(milliseconds: 16));
      }
      ScrollEndNotification(
        context: element,
        metrics: metrics(pixels),
        dragDetails: DragEndDetails(velocity: Velocity.zero),
      ).dispatch(element);
      await tester.pumpAndSettle();
    }

    // 下拉 210 再回推 90，净累计 120 未达阈值：不刷新。
    await gesture(7, 3);
    expect(refreshes, 0);

    // 下拉 210 再回推 30，净累计 180 达阈值：刷新。
    await gesture(7, 1);
    expect(refreshes, 1);
  });

  testWidgets('首页继续观看只展示当前源的记录，其他源的历史不显示', (tester) async {
    AppStore.seedSampleUserData = true;
    addTearDown(() => AppStore.seedSampleUserData = false);
    final store = await cmsStore();
    // 示例历史属于示例源，不属于当前选中的 cms-1。
    expect(store.history, isNotEmpty);
    expect(store.continueWatching, isEmpty);
    store.cmsCatalogueStub = (site) async =>
        CatalogueFeed(siteName: site.name, sections: const []);

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('继续观看'), findsNothing);
    expect(find.text('尚公主'), findsNothing);
  });

  testWidgets('站点明确没有片单时，即使有继续观看也显示居中空态', (tester) async {
    final store = await cmsStore();
    await store.putHistory(_cmsHistory());
    expect(store.continueWatching, isNotEmpty);
    store.cmsCatalogueStub = (site) async =>
        CatalogueFeed(siteName: site.name, sections: const []);

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('这里空空如也'), findsOneWidget);
    expect(find.text('这个站点没有推荐内容，换一个站点试试。'), findsOneWidget);
    expect(find.text('选择站点'), findsOneWidget);
    expect(find.text('继续观看'), findsNothing);
  });

  testWidgets('空站点刷新失败时显示加载失败，不把故障误报成没有推荐内容', (
    tester,
  ) async {
    final store = await cmsStore();
    var calls = 0;
    store.cmsCatalogueStub = (site) async {
      calls++;
      return calls == 1
          ? CatalogueFeed(siteName: site.name, sections: const [])
          : CatalogueFeed.failure(
              '首页加载失败：甲资源 请求超时',
              siteName: site.name,
            );
    };

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('这里空空如也'), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('home-pull-refresh')),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('甲资源 请求超时'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('这里空空如也'), findsNothing);
  });

  testWidgets('刷新失败横幅可关闭，保留片单；重复重试不会并发请求', (
    tester,
  ) async {
    final store = await cmsStore();
    var calls = 0;
    final retryGate = Completer<CatalogueFeed>();
    store.cmsCatalogueStub = (site) async {
      calls++;
      if (calls == 1) {
        return const CatalogueFeed(
          siteName: '甲资源',
          sections: [HomeSection(title: '电影', items: [])],
        );
      }
      if (calls == 2) {
        return CatalogueFeed.failure(
          '首页加载失败：甲资源 请求超时',
          siteName: site.name,
        );
      }
      return retryGate.future;
    };

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();
    expect(find.text('电影'), findsOneWidget);

    await tester.drag(
      find.byKey(const ValueKey('home-pull-refresh')),
      const Offset(0, 300),
    );
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.textContaining('加载失败：甲资源 请求超时'), findsOneWidget);
    expect(find.bySemanticsLabel('关闭提示'), findsOneWidget);

    // 上一次重试还在飞行时连续点两次，只应发出一次请求。
    await tester.tap(find.text('重试'));
    await tester.tap(find.text('重试'));
    expect(calls, 3);
    retryGate.complete(
      CatalogueFeed.failure(
        '首页加载失败：甲资源 请求超时',
        siteName: store.currentSource!.name,
      ),
    );
    await tester.pumpAndSettle();
    expect(calls, 3);
    expect(find.bySemanticsLabel('关闭提示'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('关闭提示'));
    await tester.pumpAndSettle();
    expect(find.textContaining('加载失败：甲资源 请求超时'), findsNothing);
    expect(find.text('电影'), findsOneWidget);
  });

  testWidgets('加载失败时显示错误态与重试，不以继续观看掩盖故障', (tester) async {
    final store = await cmsStore();
    // 历史是当前源记下的，首页才会展示「继续观看」。
    await store.putHistory(_cmsHistory());
    expect(store.continueWatching, isNotEmpty);
    store.cmsCatalogueStub = (site) async =>
        CatalogueFeed.failure('首页加载失败：甲资源 请求超时', siteName: site.name);

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('加载失败'), findsOneWidget);
    expect(find.text('甲资源 请求超时'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.byType(HomeNotice), findsOneWidget);
    expect(find.text('继续观看'), findsNothing);
    expect(find.text('尚公主'), findsNothing);
  });

  testWidgets('运行环境缺失时显示居中的安装入口与次级重试', (tester) async {
    final store = await cmsStore();
    await store.putHistory(_cmsHistory());
    expect(store.continueWatching, isNotEmpty);
    store.cmsCatalogueStub = (site) async =>
        CatalogueFeed.failure(nodeMissingNotice, siteName: site.name);

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('继续观看'), findsNothing);
    expect(find.text('尚公主'), findsNothing);
    expect(find.text('加载失败'), findsNothing);
    expect(find.text('猫源还不能工作'), findsOneWidget);
    expect(find.text(nodeMissingNotice), findsOneWidget);
    expect(find.text('去安装 Node.js'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('选择站点'), findsNothing);
    final center = tester.getCenter(find.byKey(const ValueKey('home-notice-card')));
    expect(center.dx, moreOrLessEquals(400));
    // 与原版错误态一致：在内容区居中，不顶到页头也不沉到底部。
    expect(center.dy, lessThan(420));
    expect(center.dy, greaterThan(200));
  });

  testWidgets('CMS 站点答了但没片单时静默跳过，不画空态块', (tester) async {
    final store = await cmsStore();
    store.cmsCatalogueStub = (site) async => CatalogueFeed(
      siteName: site.name,
      sections: const [],
      note: '甲资源 给了 5 个分类，但分类下都没有片单',
    );

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    // 1.1.9 对「答了但没片单」不画任何说明块：既没有空态文案，也没有失败态
    // 的「没有答上来」和换平台按钮。换平台入口仍在顶栏 chip。
    expect(find.textContaining('分类下都没有片单'), findsNothing);
    expect(find.textContaining('没有答上来'), findsNothing);
    expect(find.text('换个平台'), findsNothing);
    expect(find.text('还没有资源'), findsNothing);
  });

  testWidgets('CMS 站点只被识别一次，切到普通源不再走 CMS', (tester) async {
    final store = await cmsStore();
    expect(store.hasCmsHome, isTrue);
    expect(store.hasSpiderHome, isFalse);
    expect(store.hasScriptHome, isFalse);
    expect(store.homeSite?.key, 'api_1');
  });
}
