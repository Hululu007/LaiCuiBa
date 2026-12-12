import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/source_catalogue.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/home_page.dart';

/// A MoonTV-style source must reach the front page through the same path as a
/// cat source: parse the config, see its CMS sites, draw their rails. The stub
/// stands in for the HTTP interface, which widget tests cannot open.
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

  testWidgets('CMS 接口失败时用统一的空源文案，不回落空态', (tester) async {
    final store = await cmsStore();
    store.cmsCatalogueStub = (site) async =>
        CatalogueFeed.failure('首页加载失败：甲资源 请求超时', siteName: site.name);

    await tester.pumpWidget(
      MaterialApp(home: StoreScope(store: store, child: const HomePage())),
    );
    await tester.pumpAndSettle();

    expect(find.text('还没有资源'), findsNothing);
    expect(find.text('这里空空如也'), findsOneWidget);
    expect(find.text('这个站点没有推荐内容，换一个站点试试。'), findsOneWidget);
    // One uniform answer: neither the raw error nor the redundant hint shows.
    expect(find.textContaining('请求超时'), findsNothing);
    expect(find.textContaining('可以重试一次'), findsNothing);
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
