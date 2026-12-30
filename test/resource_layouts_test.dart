import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';

/// 三个分组：自定义「分组一」「分组二」+ 类型组 TVBox。
Future<AppStore> _layoutStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await store.addSource(
    const SourceInfo(
      id: 'src-a',
      type: 'cat',
      name: '甲源',
      url: '',
      groupName: '分组一',
    ),
  );
  await store.addSource(
    const SourceInfo(
      id: 'src-b',
      type: 'webdav',
      name: '乙源',
      url: 'https://dav.example.com',
      groupName: '分组二',
    ),
  );
  await store.addSource(
    const SourceInfo(id: 'src-c', type: 'tvbox', name: '丙源', url: ''),
  );
  return store;
}

Future<void> _pump(WidgetTester tester, AppStore store) async {
  tester.view.physicalSize = const Size(1920, 1040);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(LcbApp(store: store));
  await tester.pump(const Duration(milliseconds: 900));
  await tester.tap(find.text('资源').last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('资源页三种排列：矩形卡片 / 列表项卡片 / 文件夹下钻', (tester) async {
    final store = await _layoutStore();
    await _pump(tester, store);

    // 默认矩形卡片：三个源都在，没有文件夹卡，也不提供拖动。
    expect(find.byKey(const ValueKey('resource-card-src-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-b')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-c')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-folder-分组一')), findsNothing);
    expect(find.byType(ReorderableListView), findsNothing);

    // 列表项卡片：仍是三项，换成可拖动的行列表。
    await store.setSourceLayout('list');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resource-card-src-a')), findsOneWidget);
    expect(find.byType(ReorderableListView), findsOneWidget);

    // 文件夹：分组卡片代替资源卡片，顶部标签条隐藏。
    await store.setSourceLayout('folder');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resource-tab-all')), findsNothing);
    expect(find.byKey(const ValueKey('resource-folder-分组一')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-folder-分组二')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-folder-TVBox')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-a')), findsNothing);

    // 点文件夹进去：只显示组成员，上方有返回面包屑。
    await tester.tap(find.byKey(const ValueKey('resource-folder-分组一')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resource-folder-back')), findsOneWidget);
    expect(find.text('分组一 · 1'), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-b')), findsNothing);

    // 面包屑返回分组总览。
    await tester.tap(find.byKey(const ValueKey('resource-folder-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resource-folder-分组一')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-a')), findsNothing);
  });

  testWidgets('资源页分组标签筛选，搜索不分分组且隐藏标签', (tester) async {
    final store = await _layoutStore();
    await _pump(tester, store);

    // 选分组一标签：只剩甲源。
    await tester.tap(find.byKey(const ValueKey('resource-tab-group-分组一')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resource-card-src-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-b')), findsNothing);

    // 搜索跨分组：搜乙源仍命中，标签条收起。
    await tester.tap(find.byIcon(CupertinoIcons.search).first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('resource-search-field')),
      '乙源',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('resource-card-src-b')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-tab-all')), findsNothing);

    // 清空搜索：标签条回来且仍停在分组一。
    await tester.tap(find.byKey(const ValueKey('resource-search-clear')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('resource-tab-group-分组一')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('resource-card-src-a')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-card-src-b')), findsNothing);
  });

  testWidgets('分组标签超过一行时可以左右滑动查看', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    for (var i = 0; i < 8; i++) {
      await store.addSource(
        SourceInfo(
          id: 'g$i',
          type: 'cat',
          name: '源$i',
          url: '',
          groupName: '很长很长的分组名称 $i',
        ),
      );
    }

    tester.view.physicalSize = const Size(420, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('资源').last);
    await tester.pumpAndSettle();

    // 标签条是横向滚动容器，不把整行挤爆。
    final bar = find.ancestor(
      of: find.byKey(const ValueKey('resource-tab-all')),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SingleChildScrollView &&
            widget.scrollDirection == Axis.horizontal,
      ),
    );
    expect(bar, findsOneWidget);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: bar, matching: find.byType(Scrollable)),
    );
    expect(scrollable.position.maxScrollExtent, greaterThan(0));

    await tester.drag(bar, const Offset(-260, 0));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));
  });
}
