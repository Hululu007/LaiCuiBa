import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart'
    show LcbDialogItemCard;
import 'package:lai_cui_ba/ui/widgets/manage_groups_dialog.dart';

/// 一个自定义组（我的常用）+ 两个类型组（TVBox / 直播）。
Future<AppStore> _store() async {
  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await store.addSource(
    const SourceInfo(
      id: 'my-a',
      type: 'cat',
      name: '甲源',
      url: '',
      groupName: '我的常用',
    ),
  );
  await store.addSource(
    const SourceInfo(id: 'tv-a', type: 'tvbox', name: '乙源', url: ''),
  );
  await store.addSource(
    const SourceInfo(id: 'live-a', type: 'live', name: '丙源', url: ''),
  );
  return store;
}

Future<void> _open(WidgetTester tester, AppStore store) async {
  await tester.pumpWidget(
    StoreScope(
      store: store,
      child: MaterialApp(
        home: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => showManageGroupsDialog(context),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('管理分组弹框：资源排列、显示全部开关与分组列表', (tester) async {
    final store = await _store();
    await _open(tester, store);

    expect(find.byKey(manageGroupsShellKey), findsOneWidget);
    expect(find.text('管理分组'), findsOneWidget);
    expect(find.text('资源排列'), findsOneWidget);
    expect(find.text('显示“全部”分组'), findsOneWidget);
    for (final value in ['card', 'list', 'folder']) {
      expect(
        find.byKey(ValueKey('manage-groups-layout-$value')),
        findsOneWidget,
      );
    }

    // 分组行：自定义组 + 两个类型组，类型组副标题注明按类型。
    expect(
      find.byKey(const ValueKey('manage-groups-row-我的常用')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('manage-groups-row-TVBox')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('manage-groups-row-直播')), findsOneWidget);
    expect(find.text('1 个资源 · 按类型'), findsNWidgets(2));

    // 重命名每个组都有；解散按钮和拖动把手只给自定义组。
    expect(
      find.byKey(const ValueKey('manage-groups-rename-我的常用')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('manage-groups-rename-TVBox')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('manage-groups-delete-我的常用')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('manage-groups-delete-TVBox')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('manage-groups-drag-我的常用')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('manage-groups-drag-TVBox')),
      findsNothing,
    );

    // 弹框没有新建分组入口，底部也没有额外按钮。
    expect(find.textContaining('新建'), findsNothing);
  });

  testWidgets('分组列表每一项都是独立的列表项卡片，设置区仍是整块卡片', (
    tester,
  ) async {
    final store = await _store();
    await _open(tester, store);

    final cards = find.byType(LcbDialogItemCard);
    expect(cards, findsNWidgets(store.sourceGroups.length));
    // 量卡片本体（DecoratedBox）而不是外层带间隙的 Padding。
    final surfaces = find.descendant(
      of: cards,
      matching: find.byType(DecoratedBox),
    );
    expect(surfaces, findsNWidgets(store.sourceGroups.length));
    final first = tester.getRect(surfaces.at(0));
    final second = tester.getRect(surfaces.at(1));
    expect(first.height, 58);
    expect(second.top - first.bottom, 8);
  });

  testWidgets('资源排列三种形式与“显示全部”开关直接写进设置', (tester) async {
    final store = await _store();
    await _open(tester, store);

    for (final value in ['list', 'folder', 'card']) {
      await tester.tap(find.byKey(ValueKey('manage-groups-layout-$value')));
      await tester.pumpAndSettle();
      expect(store.settings.sourceLayout, value);
    }

    expect(store.settings.showAllSourceGroup, isTrue);
    await tester.tap(find.byKey(manageGroupsShowAllKey));
    await tester.pumpAndSettle();
    expect(store.settings.showAllSourceGroup, isFalse);
    await tester.tap(find.byKey(manageGroupsShowAllKey));
    await tester.pumpAndSettle();
    expect(store.settings.showAllSourceGroup, isTrue);
  });

  testWidgets('重命名自定义组：清空禁用完成，改名后行跟着变', (tester) async {
    final store = await _store();
    await _open(tester, store);

    await tester.tap(find.byKey(const ValueKey('manage-groups-rename-我的常用')));
    await tester.pumpAndSettle();
    expect(find.byKey(renameGroupDialogKey), findsOneWidget);
    expect(find.text('重命名分组'), findsOneWidget);
    final input = find.descendant(
      of: find.byKey(renameGroupFieldKey),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(input).controller!.text, '我的常用');

    // 清空后「完成」不可用：点了不关框，也不改分组名。
    await tester.tap(find.byKey(renameGroupClearKey));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.tap(find.byKey(renameGroupConfirmKey));
    await tester.pumpAndSettle();
    expect(find.byKey(renameGroupDialogKey), findsOneWidget);
    expect(store.sources.first.groupName, '我的常用');

    await tester.enterText(input, '常看');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(renameGroupConfirmKey));
    await tester.pumpAndSettle();
    expect(find.byKey(renameGroupDialogKey), findsNothing);
    expect(store.sources.first.groupName, '常看');
    expect(find.byKey(const ValueKey('manage-groups-row-常看')), findsOneWidget);
    expect(find.byKey(const ValueKey('manage-groups-row-我的常用')), findsNothing);
  });

  testWidgets('重命名类型组：成员变成自定义组，行上出现解散与拖动把手', (tester) async {
    final store = await _store();
    await _open(tester, store);

    await tester.tap(find.byKey(const ValueKey('manage-groups-rename-TVBox')));
    await tester.pumpAndSettle();
    final input = find.descendant(
      of: find.byKey(renameGroupFieldKey),
      matching: find.byType(TextField),
    );
    await tester.enterText(input, '盒子');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(renameGroupConfirmKey));
    await tester.pumpAndSettle();

    expect(
      store.sources.firstWhere((source) => source.id == 'tv-a').groupName,
      '盒子',
    );
    expect(find.byKey(const ValueKey('manage-groups-row-盒子')), findsOneWidget);
    expect(find.byKey(const ValueKey('manage-groups-row-TVBox')), findsNothing);
    expect(
      find.byKey(const ValueKey('manage-groups-delete-盒子')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('manage-groups-drag-盒子')), findsOneWidget);
    // 只剩还没改名的类型组（直播）还写着按类型。
    expect(find.text('1 个资源 · 按类型'), findsOneWidget);
  });

  testWidgets('解散自定义组先确认，确认后资源回到按类型分组', (tester) async {
    final store = await _store();
    await _open(tester, store);

    await tester.tap(find.byKey(const ValueKey('manage-groups-delete-我的常用')));
    await tester.pumpAndSettle();
    expect(find.text('解散“我的常用”？'), findsOneWidget);
    expect(find.text('里面的 1 个资源不会删除，会回到按类型的分组。'), findsOneWidget);

    // 取消：组还在，源也没动。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.sources.first.groupName, '我的常用');
    expect(
      find.byKey(const ValueKey('manage-groups-row-我的常用')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('manage-groups-delete-我的常用')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('解散'));
    await tester.pumpAndSettle();

    expect(store.sources, hasLength(3));
    expect(store.sources.first.groupName, '');
    expect(find.byKey(const ValueKey('manage-groups-row-我的常用')), findsNothing);
    expect(
      find.byKey(const ValueKey('manage-groups-row-CatVod')),
      findsOneWidget,
    );
  });

  testWidgets('自定义组拖动把手改分组顺序，类型组没有拖动把手', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'a',
        type: 'cat',
        name: '甲',
        url: '',
        groupName: '自定义一',
      ),
    );
    await store.addSource(
      const SourceInfo(
        id: 'b',
        type: 'webdav',
        name: '乙',
        url: '',
        groupName: '自定义二',
      ),
    );
    await store.addSource(
      const SourceInfo(id: 'c', type: 'tvbox', name: '丙', url: ''),
    );
    expect(store.sourceGroups.map((g) => g.name), ['自定义一', '自定义二', 'TVBox']);

    await _open(tester, store);
    expect(
      find.byKey(const ValueKey('manage-groups-drag-TVBox')),
      findsNothing,
    );

    // 把第二个自定义组往上拖过第一行（行高 58）。
    final handle = find.byKey(const ValueKey('manage-groups-drag-自定义二'));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump(const Duration(milliseconds: 80));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, -12));
      await tester.pump(const Duration(milliseconds: 30));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(store.sourceGroups.map((g) => g.name), ['自定义二', '自定义一', 'TVBox']);
    expect(store.settings.sourceGroupOrder, ['自定义二', '自定义一', 'TVBox']);
  });
}
