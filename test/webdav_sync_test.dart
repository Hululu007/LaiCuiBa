import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/webdav_sync.dart';

import 'support/fake_webdav_sync.dart';

void main() {
  late FakeWebDavSync server;
  late WebDavSyncClient client;

  WebDavSyncConfig config({String folder = 'LaiCuiBa/备份'}) =>
      WebDavSyncConfig(
        url: server.url,
        username: 'lxy',
        password: 'secret',
        folder: folder,
      );

  setUp(() async {
    server = await FakeWebDavSync.start();
    client = WebDavSyncClient(config: config());
    addTearDown(client.close);
    addTearDown(server.close);
  });

  group('配置', () {
    test('URL 与中文目录都编码到请求路径，且始终带 Basic Auth', () async {
      expect(config().folderUri.toString(), endsWith('/LaiCuiBa/%E5%A4%87%E4%BB%BD/'));

      await client.testConnection();

      expect(server.requests, contains('MKCOL /dav/LaiCuiBa/'));
      expect(server.requests, contains('MKCOL /dav/LaiCuiBa/备份/'));
      expect(server.requests, contains('PROPFIND /dav/LaiCuiBa/备份/'));
    });

    test('账号只存在独立 prefs key，不进 bundle', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = WebDavSyncConfigStore(prefs);
      expect((await store.load()).isConfigured, isFalse);

      await store.save(config());
      final loaded = await store.load();
      expect(loaded.password, 'secret');
      expect(loaded.summary, contains('127.0.0.1'));
      expect(loaded.summary, endsWith('/LaiCuiBa/备份'));
      expect(prefs.getString(WebDavSyncConfigStore.configKey), contains('secret'));
    });

    test('无效地址不算已配置', () {
      expect(const WebDavSyncConfig(url: 'ftp://host').isConfigured, isFalse);
      expect(const WebDavSyncConfig(url: 'https://dav.host').isConfigured, isFalse);
    });
  });

  group('读写', () {
    test('创建目录、上传、列出、读回', () async {
      await client.ensureFolder();
      final payload = utf8.encode('{"kind":"history-sync","entries":[]}');
      await client.writeFile('history-sync.json', payload);
      await client.writeFile('lcb-20260101-000000.json', utf8.encode('{}'));

      final files = await client.listFiles();
      expect(files.map((e) => e.name).toList(), [
        'lcb-20260101-000000.json',
        'history-sync.json',
      ]);
      expect(files.first.size, 2);
      expect(files.last.size, payload.length);
      expect(files.last.modified, isNotNull);
      expect(await client.readFile('history-sync.json'), payload);
    });

    test('目录已存在（405）视为创建成功', () async {
      await client.ensureFolder();
      expect(server.directories, contains('/dav/LaiCuiBa/备份/'));
      await client.ensureFolder();
    });

    test('不存在的文件报 404 且带 isNotFound', () async {
      await client.ensureFolder();
      await expectLater(
        client.readFile('missing.json'),
        throwsA(
          isA<WebDavSyncException>()
              .having((e) => e.message, 'message', '远端文件不存在（404）')
              .having((e) => e.isNotFound, 'isNotFound', isTrue),
        ),
      );
    });
  });

  group('错误文案', () {
    test('认证失败与服务器错误映射成可读提示', () async {
      final bad = WebDavSyncClient(config: config().copyWith(password: 'wrong'));
      addTearDown(bad.close);
      await expectLater(
        bad.ensureFolder(),
        throwsA(
          isA<WebDavSyncException>().having(
            (e) => e.message,
            'message',
            '账号或密码不对',
          ),
        ),
      );

      server.statusOverride = 500;
      await expectLater(
        client.ensureFolder(),
        throwsA(
          isA<WebDavSyncException>().having(
            (e) => e.message,
            'message',
            'WebDAV 服务器出错（500）',
          ),
        ),
      );
    });
  });
}
