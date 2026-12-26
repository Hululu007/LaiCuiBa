import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/backup.dart';
import 'package:lai_cui_ba/services/credential_backup.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/webdav_sync.dart';

import 'support/fake_webdav_sync.dart';

SourceInfo source(
  String id, {
  String username = '',
  String password = '',
  String token = '',
  String tokenUserId = '',
}) => SourceInfo(
  id: id,
  type: 'webdav',
  name: '网盘 $id',
  url: 'https://dav.example.com',
  username: username,
  password: password,
  token: token,
  tokenUserId: tokenUserId,
);

void main() {
  setUpAll(() {
    AppStore.seedSampleUserData = true;
    AppStore.seedSampleSource = true;
  });

  group('加密信封', () {
    test('AES-256-GCM 往返，密文不含明文密码', () {
      final payload = {
        'entries': [
          source('dav-1', username: 'lxy', password: 'top-secret-token')
              .toJson(),
        ],
      };
      final envelope = CredentialBackup.encrypt(payload, 'pass-123');
      expect(envelope, isNot(contains('top-secret-token')));
      expect(envelope, contains('"cipher":"aes-256-gcm"'));
      expect(envelope, contains('"kdf":"pbkdf2-hmac-sha256"'));
      final decoded = CredentialBackup.decrypt(jsonDecode(envelope), 'pass-123');
      expect(decoded['entries'], hasLength(1));
      expect(
        (decoded['entries'] as List).first['password'],
        'top-secret-token',
      );
    });

    test('密码错误或密文被改动都会被拒绝', () {
      final envelope = jsonDecode(
        CredentialBackup.encrypt({'entries': []}, 'right'),
      ) as Map<String, dynamic>;
      expect(
        () => CredentialBackup.decrypt(envelope, 'wrong'),
        throwsA(
          isA<CredentialDecryptException>().having(
            (e) => e.message,
            'message',
            '凭据备份密码不对或文件已损坏',
          ),
        ),
      );
      final tampered = Map<String, dynamic>.from(envelope);
      final bytes = base64Decode(tampered['payload'] as String);
      bytes[0] ^= 0xff;
      tampered['payload'] = base64Encode(bytes);
      expect(
        () => CredentialBackup.decrypt(tampered, 'right'),
        throwsA(isA<CredentialDecryptException>()),
      );
    });

    test('收集有凭据的源，并从主备份剥离明文', () {
      final entries = CredentialBackup.collect([
        source('dav-1', username: 'lxy', password: 'p'),
        source('emby-2', token: 'tok', tokenUserId: 'uid'),
        source('plain-3'),
      ]);
      expect(entries.map((e) => e.sourceId).toList(), ['dav-1', 'emby-2']);

      final bundle = {
        'sources': [
          source('dav-1', username: 'lxy', password: 'p').toJson(),
          source('plain-3').toJson(),
        ],
      };
      final stripped = CredentialBackup.stripCredentials(bundle);
      final first = (stripped['sources'] as List).first as Map<String, dynamic>;
      expect(first['username'], '');
      expect(first['password'], '');
      expect(first['token'], '');
      expect(first['tokenUserId'], '');
      expect(stripped['sources'], hasLength(2));
    });
  });

  group('跨设备上传与恢复', () {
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

    test('电脑加密上传，手机用同一 WebDAV 密码恢复凭据', () async {
      SharedPreferences.setMockInitialValues({});
      final pc = await AppStore.load();
      await pc.addSource(
        source('dav-1', username: 'pc-user', password: 'pc-pass'),
      );
      final bundle = CredentialBackup.stripCredentials(
        LcbBackup.buildBundle(pc),
      );
      await WebDavBackup.upload(pc, config, bundle: bundle);
      final count = await CredentialBackup.upload(
        pc,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(count, greaterThan(0));
      expect(
        server.files.keys,
        contains('/dav/sync/${CredentialBackup.fileName}'),
      );
      final bundleKey = server.files.keys.firstWhere((k) => k.contains('/lcb-'));
      expect(utf8.decode(server.files[bundleKey]!), isNot(contains('pc-pass')));

      // Phone starts without those credentials.
      SharedPreferences.setMockInitialValues({});
      final phone = await AppStore.load();
      await phone.addSource(
        source('dav-1', username: '', password: ''),
      );
      expect(
        phone.sources.firstWhere((s) => s.id == 'dav-1').password,
        '',
      );

      final restored = await CredentialBackup.restore(
        phone,
        config,
        CredentialBackup.passphraseOf(config),
      );
      expect(restored, count);
      final onPhone = phone.sources.firstWhere((s) => s.id == 'dav-1');
      expect(onPhone.username, 'pc-user');
      expect(onPhone.password, 'pc-pass');
      expect((await AppStore.load()).sources.firstWhere((s) => s.id == 'dav-1').password, 'pc-pass');
    });

    test('设置了独立凭据密码时，WebDAV 密码无法解密', () async {
      SharedPreferences.setMockInitialValues({});
      final pc = await AppStore.load();
      await pc.addSource(
        source('dav-1', username: 'u', password: 'p'),
      );
      await CredentialBackup.upload(pc, config, 'extra-passphrase');

      SharedPreferences.setMockInitialValues({});
      final phone = await AppStore.load();
      await phone.addSource(source('dav-1'));
      await expectLater(
        CredentialBackup.restore(phone, config, 'secret'),
        throwsA(isA<CredentialDecryptException>()),
      );
      expect(
        phone.sources.firstWhere((s) => s.id == 'dav-1').password,
        '',
      );
      await CredentialBackup.restore(phone, config, 'extra-passphrase');
      expect(
        phone.sources.firstWhere((s) => s.id == 'dav-1').password,
        'p',
      );
    });
  });
}
