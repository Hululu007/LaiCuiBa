import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/search_state.dart'
    show SearchUnavailableReason, SearchUnavailableText;
import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/spider_session.dart' show SpiderSearchSite;
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/detail_action_dialogs.dart'
    show showPlatformDialog;
import 'package:lai_cui_ba/ui/widgets/platform_switch_dialog.dart'
    show showPlatformSwitchDialog;
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart'
    show LcbDialogShell;

MediaItem _hit(String id, String title, String site, {String? tag}) => MediaItem(
      id: id,
      title: title,
      tag: tag,
      siteKey: site,
    );

Widget _host(VoidCallback onTap, {AppStore? store}) {
  final body = Scaffold(
    body: Center(
      child: Builder(
        builder: (context) => ElevatedButton(
          onPressed: onTap,
          child: const Text('open'),
        ),
      ),
    ),
  );
  return MaterialApp(
    home: store == null ? body : StoreScope(store: store, child: body),
  );
}

Future<void> _open(
  WidgetTester tester,
  VoidCallback onTap, {
  AppStore? store,
}) async {
  await tester.pumpWidget(_host(onTap, store: store));
  await tester.tap(find.text('open'));
  // 换平台弹框搜索期间有转圈动画，pumpAndSettle 不会收敛。
  await tester.pump();
}

void main() {
  testWidgets('换平台逐站显示进度、站点胶囊与命中卡片，点卡片切换详情页', (
    tester,
  ) async {
    final controller = StreamController<SpiderSearchSite>();
    final opened = <MediaItem>[];
    void Function(int, int)? progress;

    await _open(tester, () {
      showPlatformSwitchDialog(
        tester.element(find.byType(Scaffold)),
        title: '新聊斋',
        totalSites: 3,
        searchStream: (keyword, {strict = false, onProgress}) {
          expect(keyword, '新聊斋');
          expect(strict, isFalse);
          progress = onProgress;
          return controller.stream;
        },
        openDetail: opened.add,
      );
    });

    expect(find.byType(LcbDialogShell), findsOneWidget);
    expect(find.textContaining('正在其它平台找新聊斋... 0 / 3'), findsOneWidget);

    final first = _hit('v1', '新聊斋', 'site-a', tag: 'HD');
    controller.add(SpiderSearchSite(site: '太侧4k网盘', items: [first]));
    progress?.call(1, 3);
    await tester.pump();

    expect(find.text('太侧4k网盘'), findsOneWidget);
    expect(find.text('新聊斋'), findsOneWidget);
    expect(find.text('HD'), findsOneWidget);
    expect(find.textContaining('正在其它平台找新聊斋... 1 / 3'), findsOneWidget);

    final other = _hit('v2', '新聊斋2026', 'site-b', tag: '更新至第32集');
    controller.add(SpiderSearchSite(site: '浏新软件', items: [other]));
    progress?.call(2, 3);
    controller.add(const SpiderSearchSite(site: '空站点', items: []));
    progress?.call(3, 3);
    await controller.close();
    await tester.pumpAndSettle();

    expect(find.text('2 个平台有结果，选一个换过去'), findsOneWidget);
    // 空站点不进胶囊行。
    expect(find.text('空站点'), findsNothing);
    expect(find.text('太侧4k网盘'), findsOneWidget);
    expect(find.text('浏新软件'), findsOneWidget);
    // 桌面端必须允许鼠标拖动横向滑动，否则站点多时后面的胶囊看不到。
    final chipScrollConfig = ScrollConfiguration.of(
      tester.element(find.byKey(const ValueKey('platform-switch-chips'))),
    );
    expect(chipScrollConfig.dragDevices, contains(PointerDeviceKind.mouse));

    await tester.tap(find.byKey(const ValueKey('platform-switch-chip-浏新软件')));
    await tester.pumpAndSettle();
    expect(find.text('新聊斋2026'), findsOneWidget);
    expect(find.text('更新至第32集'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey('platform-switch-hit-site-b-v2')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LcbDialogShell), findsNothing);
    expect(opened, hasLength(1));
    expect(opened.single.id, 'v2');
    expect(opened.single.siteKey, 'site-b');
  });

  testWidgets('换平台无结果时如实说明，不展示虚构卡片', (tester) async {
    await _open(tester, () {
      showPlatformSwitchDialog(
        tester.element(find.byType(Scaffold)),
        title: '尚公主',
        totalSites: 4,
        searchStream: (keyword, {strict = false, onProgress}) =>
            Stream.value(const SpiderSearchSite(site: '空站点', items: [])),
        openDetail: (_) => fail('无结果时不应触发切换'),
      );
    });
    await tester.pumpAndSettle();

    expect(find.text('没有找到其它平台的同名作品'), findsOneWidget);
    expect(
      find.text('没有找到其它平台的同名作品，可以在「资源」页切换这个作品的站点。'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('platform-switch-chips')), findsNothing);
  });

  testWidgets('详情页 showPlatformDialog 从 StoreScope 取真实搜索流', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    store.searchStub = (keyword, {strict = false}) =>
        Stream.value(SpiderSearchSite(site: '太侧4k网盘', items: [
          _hit('v9', '尚公主', 'site-a', tag: '全32集'),
        ]));

    await _open(
      tester,
      () => showPlatformDialog(tester.element(find.byType(Scaffold)), '尚公主'),
      store: store,
    );
    await tester.pumpAndSettle();
    expect(find.text('1 个平台有结果，选一个换过去'), findsOneWidget);
    expect(find.text('全32集'), findsOneWidget);
  });

  testWidgets('无法发起搜索时展示真实原因，不谎称没有找到', (tester) async {
    await _open(tester, () {
      showPlatformSwitchDialog(
        tester.element(find.byType(Scaffold)),
        title: '尚公主',
        totalSites: 0,
        searchStream: null,
        openDetail: (_) {},
        unavailableMessage: '测试用的不可用原因',
      );
    });
    await tester.pumpAndSettle();

    expect(find.text('无法跨平台查找'), findsOneWidget);
    expect(find.text('测试用的不可用原因'), findsOneWidget);
    expect(find.textContaining('没有找到其它平台'), findsNothing);
    expect(find.byKey(const ValueKey('platform-switch-chips')), findsNothing);
  });

  testWidgets('当前是直播源时 showPlatformDialog 说明原因而不是报无结果', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    final id = await store.addSource(
      const SourceInfo(
        id: 'live-1',
        type: 'live',
        name: '直播清单',
        url: 'https://example.invalid/live.m3u',
        channelCount: 3,
      ),
    );
    await store.selectSource(id);

    await _open(
      tester,
      () => showPlatformDialog(tester.element(find.byType(Scaffold)), '尚公主'),
      store: store,
    );
    await tester.pumpAndSettle();

    expect(find.text('无法跨平台查找'), findsOneWidget);
    expect(find.text(SearchUnavailableReason.liveSource.subtitle), findsOneWidget);
    expect(find.textContaining('没有找到其它平台'), findsNothing);
    expect(find.textContaining('正在其它平台找'), findsNothing);
  });
}
