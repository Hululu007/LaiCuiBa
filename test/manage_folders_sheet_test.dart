import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart'
    show LcbDialogItemCard, LcbDialogShell;
import 'package:lai_cui_ba/ui/widgets/manage_folders_sheet.dart';

Future<AppStore> _storeWithFolders() async {
  // createFavoriteFolder 用毫秒时间戳当 id；同一毫秒连续创建会撞 id，
  // 测试里直接预置两个不同 id 的收藏夹。「好看的电影」取自 1.1.9 原版
  // (BieCuiLe) 的管理收藏夹/重命名/删除实拍截图，是原版真实文案，非占位。
  SharedPreferences.setMockInitialValues({
    'favoriteFolders': '[{"id":"f1","name":"好看的电影"},'
        '{"id":"f2","name":"剧集"}]',
  });
  return AppStore.load();
}

Future<void> _open(WidgetTester tester, AppStore store) async {
  await tester.pumpWidget(MaterialApp(
    // showRemoteDialog 用 root navigator，弹框脱离 home 子树；把 StoreScope
    // 提到 Navigator 之上，root route 里的弹框才能 StoreScope.of 到它。
    builder: (context, child) => StoreScope(store: store, child: child!),
    home: Center(
      child: Builder(
        builder: (ctx) => GestureDetector(
          onTap: () => showManageFoldersSheet(ctx),
          child: const Text('开'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('开'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('管理收藏夹走统一外壳并显示真实作品数', (tester) async {
    final store = await _storeWithFolders();
    await store.toggleFavorite(FavoriteEntry(
      key: 'k1',
      sourceId: '',
      title: '片A',
      poster: '',
      folderId: store.favoriteFolders.first.id,
    ));
    await _open(tester, store);

    expect(find.byType(LcbDialogShell), findsOneWidget);
    expect(find.byKey(manageFoldersShellKey), findsOneWidget);
    expect(find.text('管理收藏夹'), findsOneWidget);
    final shell = tester.getRect(find.byKey(manageFoldersShellKey));
    final close = tester.getRect(find.byKey(manageFoldersCloseKey));
    expect(shell.width, 558);
    expect(shell.right - close.right, lessThan(24));
    // 原版没有底部「完成」按钮，右上灰圆钮是唯一关闭入口。
    expect(find.text('完成'), findsNothing);
    expect(find.text('好看的电影'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('剧集'), findsOneWidget);
    expect(find.text('0'), findsOneWidget);
  });

  testWidgets('管理收藏夹每一行都是独立的列表项卡片', (tester) async {
    final store = await _storeWithFolders();
    await _open(tester, store);

    final cards = find.byType(LcbDialogItemCard);
    expect(cards, findsNWidgets(2));
    // 量卡片本体（DecoratedBox）而不是外层带间隙的 Padding。
    final surfaces = find.descendant(
      of: cards,
      matching: find.byType(DecoratedBox),
    );
    expect(surfaces, findsNWidgets(2));
    final first = tester.getRect(surfaces.at(0));
    final second = tester.getRect(surfaces.at(1));
    expect(first.height, 50);
    expect(second.height, 50);
    expect(second.top - first.bottom, 8);
  });

  testWidgets('收藏夹很多时列表限高并在内部滚动，不撑出弹框', (tester) async {
    SharedPreferences.setMockInitialValues({
      'favoriteFolders': jsonEncode([
        for (var i = 0; i < 20; i++) {'id': 'f$i', 'name': '收藏夹 $i'},
      ]),
    });
    final store = await AppStore.load();

    await _open(tester, store);
    expect(tester.takeException(), isNull);

    // 列表被夹在 340 高以内，弹框整体仍在视口里。
    final list = tester.getRect(find.byType(ReorderableListView));
    expect(list.height, lessThanOrEqualTo(340));
    final shell = tester.getRect(find.byKey(manageFoldersShellKey));
    final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(shell.top, greaterThanOrEqualTo(0));
    expect(shell.bottom, lessThanOrEqualTo(screen.height));

    // 排在后面的收藏夹要先滚进视口才可见。
    expect(find.text('收藏夹 19'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('收藏夹 19'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ReorderableListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('收藏夹 19'), findsOneWidget);
  });

  testWidgets('重命名走统一外壳并保留原名', (tester) async {
    final store = await _storeWithFolders();
    await _open(tester, store);
    await tester.tap(find.byKey(manageFoldersRenameKey).first);
    await tester.pumpAndSettle();
    expect(find.text('重命名'), findsOneWidget);
    expect(find.byType(LcbDialogShell), findsNWidgets(2));
    final input = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(folderNameInputKey),
        matching: find.byType(TextField),
      ),
    );
    expect(input.controller?.text, '好看的电影');
    expect(find.byKey(folderNameClearKey), findsOneWidget);
  });

  testWidgets('删除前按真实收藏数确认', (tester) async {
    final store = await _storeWithFolders();
    final folder = store.favoriteFolders.first;
    await store.toggleFavorite(FavoriteEntry(
      key: 'k1',
      sourceId: '',
      title: '片A',
      poster: '',
      folderId: folder.id,
    ));
    await _open(tester, store);

    await tester.tap(find.byKey(manageFoldersDeleteKey).first);
    await tester.pumpAndSettle();
    expect(find.text('删除“好看的电影”?'), findsOneWidget);
    expect(find.text('里面的 1 部收藏会一起移除。'), findsOneWidget);
    // 取消不删。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.favoriteFolders.length, 2);
  });

  testWidgets('真实删除后收藏回到未分类', (tester) async {
    final store = await _storeWithFolders();
    final folder = store.favoriteFolders.first;
    await store.toggleFavorite(FavoriteEntry(
      key: 'k1',
      sourceId: '',
      title: '片A',
      poster: '',
      folderId: folder.id,
    ));
    await _open(tester, store);
    await tester.tap(find.byKey(manageFoldersDeleteKey).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(store.favoriteFolders.length, 1);
    expect(store.favorites.first.folderId, isNull);
  });
}
