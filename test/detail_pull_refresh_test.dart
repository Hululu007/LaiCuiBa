import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/pages/detail_page.dart';

/// 详情页刷新改为下拉模式：
/// - 选集工具栏不再画刷新圆钮；
/// - 在页面顶部明确下拉（累计达到阈值）触发 onRetryDetail 强刷；
/// - onRetryDetail 为 null（组件测试未接壳）时下拉不炸、只是无效。
void main() {
  MediaItem makeItem() => MediaItem(
        id: 'detail-pull-refresh',
        title: '下拉刷新影片',
        posterSeed: 1,
        episodes: List.generate(24, (i) => '第${i + 1}集'),
      );

  Future<Widget> makePage({
    Future<void> Function()? onRetryDetail,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    return StoreScope(
      store: store,
      child: DetailPage(
        item: makeItem(),
        onRetryDetail: onRetryDetail,
      ),
    );
  }

  Widget host(Widget page) => MaterialApp(home: page);

  testWidgets('选集工具栏不再有刷新圆钮，下拉触发强刷回调', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var retried = 0;
    final page = await makePage(
      onRetryDetail: () async => retried++,
    );
    await tester.pumpWidget(host(page));
    await tester.pump();

    // 旧的刷新圆钮已移除：页面上不应再有任何刷新图标。
    expect(
      find.byIcon(Icons.refresh),
      findsNothing,
      reason: '刷新已改为下拉模式，不应残留刷新按钮',
    );

    // 从选集区明确下拉：一次手势拖过阈值（180 逻辑像素）触发一次强刷；
    // 未满阈值的下拉只收起指示器、不触发。
    await tester.drag(find.text('选集'), const Offset(0, 260));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(retried, 1, reason: '到顶明确下拉应触发一次强刷');
  });

  testWidgets('未接 onRetryDetail 时下拉不触发也不报错', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final page = await makePage();
    await tester.pumpWidget(host(page));
    await tester.pump();

    await tester.drag(find.text('选集'), const Offset(0, 300));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });
}
