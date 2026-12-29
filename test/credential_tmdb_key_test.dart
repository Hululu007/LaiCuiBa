import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/credential_backup.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/webdav_sync.dart';

import 'support/fake_webdav_sync.dart';

/// 方案 B：TMDB Key 只进加密的 lcb-credentials.json，不进普通备份主包。
void main() {
  setUpAll(() {
    AppStore.seedSampleUserData = false;
    AppStore.seedSampleSource = false;
  });

  test('stripCredentials 从主备份 settings 里兜底移除 tmdbApiKey 与豆瓣 Cookie', () {
    final stripped = CredentialBackup.stripCredentials({
      'settings': {
        'language': 'zh',
        'tmdbApiKey': 'demo-tmdb-key',
        'doubanCookie': 'bid=secret-cookie',
      },
      'sources': [],
    });
    final settings = stripped['settings'] as Map<String, dynamic>;
    expect(settings.containsKey('tmdbApiKey'), isFalse);
    expect(settings.containsKey('doubanCookie'), isFalse);
    expect(settings['language'], 'zh');
  });

  group('WebDAV 凭据包往返', () {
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
        credentialBackup: true,
      );
    });

    test('TMDB Key 进加密凭据包，文件不含明文；恢复写回本机', () async {
      SharedPreferences.setMockInitialValues({});
      final pc = await AppStore.load();
      await pc.applyTmdbApiKey('demo-tmdb-key');

      final uploaded = await CredentialBackup.upload(
        pc,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(uploaded, 1, reason: '没有网盘源凭据时也要计入 TMDB Key');

      final key = server.files.keys.single;
      final raw = utf8.decode(server.files[key]!);
      expect(raw, isNot(contains('demo-tmdb-key')));
      final envelope = jsonDecode(raw) as Map<String, dynamic>;
      final payload = CredentialBackup.decrypt(
        envelope,
        CredentialBackup.passphraseOf(config),
      );
      expect(payload['tmdbApiKey'], 'demo-tmdb-key');
      expect(payload['entries'], isEmpty);

      SharedPreferences.setMockInitialValues({});
      final phone = await AppStore.load();
      expect(phone.settings.tmdbApiKey, '');
      final restored = await CredentialBackup.restore(
        phone,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(restored, 1);
      expect(phone.settings.tmdbApiKey, 'demo-tmdb-key');
      expect((await AppStore.load()).settings.tmdbApiKey, 'demo-tmdb-key');
    });

    test('旧版凭据包没有 tmdbApiKey 时不动本机现有的 Key', () async {
      SharedPreferences.setMockInitialValues({});
      final phone = await AppStore.load();
      await phone.applyTmdbApiKey('local-key');

      final legacy = CredentialBackup.encrypt({
        'entries': [],
      }, CredentialBackup.passphraseOf(config));
      server.files['/dav/sync/${CredentialBackup.fileName}'] = utf8.encode(
        legacy,
      );

      final restored = await CredentialBackup.restore(
        phone,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(restored, 0);
      expect(phone.settings.tmdbApiKey, 'local-key');
    });

    test('本机没有 TMDB Key 时上传不写空字段、不计数', () async {
      SharedPreferences.setMockInitialValues({});
      final store = await AppStore.load();
      final uploaded = await CredentialBackup.upload(
        store,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(uploaded, 0);
      final raw = utf8.decode(
        server.files['/dav/sync/${CredentialBackup.fileName}']!,
      );
      final payload = CredentialBackup.decrypt(
        jsonDecode(raw),
        CredentialBackup.passphraseOf(config),
      );
      expect(payload.containsKey('tmdbApiKey'), isFalse);
      expect(payload.containsKey('doubanCookie'), isFalse);
    });

    test('豆瓣 Cookie 进加密凭据包，文件不含明文；恢复写回本机', () async {
      SharedPreferences.setMockInitialValues({});
      final pc = await AppStore.load();
      await pc.applyDoubanCookie('bid=secret-cookie-value');

      final uploaded = await CredentialBackup.upload(
        pc,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(uploaded, 1);

      final key = server.files.keys.single;
      final raw = utf8.decode(server.files[key]!);
      expect(raw, isNot(contains('secret-cookie-value')));
      final payload = CredentialBackup.decrypt(
        jsonDecode(raw),
        CredentialBackup.passphraseOf(config),
      );
      expect(payload['doubanCookie'], 'bid=secret-cookie-value');

      SharedPreferences.setMockInitialValues({});
      final phone = await AppStore.load();
      expect(phone.doubanCookie, '');
      final restored = await CredentialBackup.restore(
        phone,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(restored, 1);
      expect(phone.doubanCookie, 'bid=secret-cookie-value');
      expect((await AppStore.load()).doubanCookie, 'bid=secret-cookie-value');
    });

    test('旧版凭据包没有 doubanCookie 时不动本机现有 Cookie', () async {
      SharedPreferences.setMockInitialValues({});
      final phone = await AppStore.load();
      await phone.applyDoubanCookie('local-cookie');

      final legacy = CredentialBackup.encrypt({
        'entries': [],
      }, CredentialBackup.passphraseOf(config));
      server.files['/dav/sync/${CredentialBackup.fileName}'] = utf8.encode(
        legacy,
      );

      final restored = await CredentialBackup.restore(
        phone,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(restored, 0);
      expect(phone.doubanCookie, 'local-cookie');
    });
  });
}
