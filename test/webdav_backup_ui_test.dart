import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';

Future<AppStore> _openBackup(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1920, 1040);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues({});
  final store = await AppStore.load();
  await tester.pumpWidget(LcbApp(store: store));
  await tester.pump(const Duration(milliseconds: 900));
  await tester.tap(find.text('设置').first);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('数据与存储'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('数据与存储'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('备份与恢复'));
  await tester.pumpAndSettle();
  return store;
}

void main() {
  setUpAll(() {
    AppStore.seedSampleUserData = true;
    AppStore.seedSampleSource = true;
  });

  testWidgets('服务器配置弹框保存账号，开关与值只落本机', (tester) async {
    final store = await _openBackup(tester);
    expect(find.text('服务器配置'), findsOneWidget);
    expect(find.text('未配置'), findsOneWidget);
    expect(tester.widget<Text>(find.text('服务器配置')).maxLines, 1);

    await tester.ensureVisible(find.text('服务器配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('服务器配置'));
    await tester.pumpAndSettle();

    expect(find.text('WebDAV 服务器配置'), findsOneWidget);
    expect(find.byKey(const Key('webdav_credential_passphrase')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('webdav_url')),
      'https://dav.example.com/dav/',
    );
    await tester.enterText(find.byKey(const Key('webdav_username')), 'lxy');
    await tester.enterText(find.byKey(const Key('webdav_password')), 'secret');
    await tester.enterText(find.byKey(const Key('webdav_folder')), 'sync');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final config = await store.webdavConfig.load();
    expect(config.url, 'https://dav.example.com/dav/');
    expect(config.username, 'lxy');
    expect(config.password, 'secret');
    expect(config.folder, 'sync');
    // 入口行只显示配置状态，地址/目录留在弹框里。
    expect(find.text('已配置'), findsOneWidget);
    expect(find.text('dav.example.com/sync'), findsNothing);
    expect(store.exportBundle().containsKey('webdav_sync_config'), isFalse);

    await tester.ensureVisible(find.text('自动同步观看历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动同步观看历史'));
    await tester.pumpAndSettle();
    expect((await store.webdavConfig.load()).autoSyncHistory, isTrue);

    await tester.ensureVisible(find.text('网盘凭据备份'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网盘凭据备份'));
    await tester.pumpAndSettle();
    expect((await store.webdavConfig.load()).credentialBackup, isTrue);

    await tester.ensureVisible(find.text('自动同步收藏与追更'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自动同步收藏与追更'));
    await tester.pumpAndSettle();
    expect((await store.webdavConfig.load()).autoSyncCollections, isTrue);

    // Deliberately honest about key-only merge.
    expect(find.textContaining('按片名搜索'), findsNothing);
  });

  testWidgets('未配置服务器时各入口给出明确提示', (tester) async {
    await _openBackup(tester);

    await tester.ensureVisible(find.text('上传备份'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('上传备份'));
    await tester.pumpAndSettle();
    expect(find.text('请先配置 WebDAV 服务器'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('立即同步观看历史'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即同步观看历史'));
    await tester.pumpAndSettle();
    expect(find.text('请先配置 WebDAV 服务器'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('立即同步收藏与追更'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('立即同步收藏与追更'));
    await tester.pumpAndSettle();
    expect(find.text('请先配置 WebDAV 服务器'), findsOneWidget);
  });
}
