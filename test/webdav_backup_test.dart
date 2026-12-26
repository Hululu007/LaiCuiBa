import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/webdav_sync.dart';

import 'support/fake_webdav_sync.dart';

void main() {
  setUpAll(() {
    AppStore.seedSampleUserData = true;
    AppStore.seedSampleSource = true;
  });

  late FakeWebDavSync server;
  late WebDavSyncConfig config;

  setUp(() async {
    server = await FakeWebDavSync.start();
    addTearDown(server.close);
    config = WebDavSyncConfig(
      url: server.url,
      username: 'lxy',
      password: 'secret',
      folder: 'sync',
    );
  });

  test('电脑上传整包，手机只恢复一类时其余类别与本机配置都保留', () async {
    SharedPreferences.setMockInitialValues({});
    final pc = await AppStore.load();
    final uploaded = await WebDavBackup.upload(pc, config);
    final pcHistoryCount = pc.history.length;

    // 手机是另一台设备：清空历史、改本机设置、配好自己的 WebDAV 账号。
    SharedPreferences.setMockInitialValues({});
    final phone = await AppStore.load();
    await phone.clearHistory();
    await phone.updateSettings(
      phone.settings.copyWith(browserUA: 'phone-ua'),
    );
    await phone.historySync.setConfig(config);
    final phoneSources = phone.sources.map((s) => s.id).toList();
    final phoneFavorites = phone.favorites.map((f) => f.key).toList();

    await WebDavBackup.restore(
      phone,
      config,
      uploaded.name,
      categories: {'history'},
    );

    expect(phone.history, hasLength(pcHistoryCount));
    expect(phone.sources.map((s) => s.id).toList(), phoneSources);
    expect(phone.favorites.map((f) => f.key).toList(), phoneFavorites);
    expect(phone.settings.browserUA, 'phone-ua');
    expect((await phone.webdavConfig.load()).password, 'secret');
  });

  test('多类别恢复只替换所选类别，全量恢复才覆盖全部', () async {
    SharedPreferences.setMockInitialValues({});
    final pc = await AppStore.load();
    final uploaded = await WebDavBackup.upload(pc, config);

    SharedPreferences.setMockInitialValues({});
    final phone = await AppStore.load();
    await phone.clearHistory();
    final phoneSources = phone.sources.map((s) => s.id).toList();

    await WebDavBackup.restore(
      phone,
      config,
      uploaded.name,
      categories: {'favorites', 'history'},
    );
    expect(phone.history, isNotEmpty);
    expect(phone.favorites, isNotEmpty);
    expect(phone.sources.map((s) => s.id).toList(), phoneSources);

    await phone.clearHistory();
    await WebDavBackup.restore(phone, config, uploaded.name);
    expect(phone.history, hasLength(pc.history.length));
  });
}
