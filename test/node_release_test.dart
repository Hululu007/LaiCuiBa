import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/node_channel.dart';
import 'package:lai_cui_ba/services/node_release.dart';
import 'package:path/path.dart' as p;

NodeState fakeState() => const NodeState(
  installed: true,
  abi: 'arm64-v8a',
  supported: true,
  version: '18.20.4',
  size: 62475584,
  running: false,
);

void main() {
  test('release URL 带代理前缀，官方地址兜底，不含假镜像主机', () {
    final urls = NodeRelease.urls();
    expect(urls.length, 3);
    expect(urls.first, startsWith('https://gh-proxy.org/https://github.com/'));
    expect(urls[1], startsWith('https://ghfast.top/https://github.com/'));
    expect(urls.last, startsWith('https://github.com/nodejs-mobile/'));
    for (final u in urls) {
      expect(u, contains(NodeRelease.asset));
    }
  });

  test('下载成功把 zip 路径交给 install，返回原生 state', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(List<int>.filled(2048, 0x50));
      await request.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('lcb_node_rel_ok');
    String? installedPath;
    try {
      final release = NodeRelease(
        client: HttpClient(),
        urls: ['http://127.0.0.1:${server.port}/zip'],
        install: (path) async {
          installedPath = path;
          return fakeState();
        },
      );
      final state = await release.downloadAndInstall(targetDir: dir.path);
      expect(state.ready, isTrue);
      expect(installedPath, isNotNull);
      expect(p.basename(installedPath!), NodeRelease.asset);
      expect(File(installedPath!).lengthSync(), 2048);
    } finally {
      await server.close();
      dir.deleteSync(recursive: true);
    }
  });

  test('首个地址 500 时回退到下一个可用地址', () async {
    final good = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    good.listen((request) async {
      request.response.add(List<int>.filled(1024, 0x50));
      await request.response.close();
    });
    // A server that always 500s stands in for a broken proxy.
    final bad = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    bad.listen((request) async {
      request.response.statusCode = HttpStatus.internalServerError;
      await request.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('lcb_node_rel_fb');
    var attempts = 0;
    try {
      final release = NodeRelease(
        client: HttpClient(),
        urls: [
          'http://127.0.0.1:${bad.port}/zip',
          'http://127.0.0.1:${good.port}/zip',
        ],
        install: (path) async {
          attempts++;
          return fakeState();
        },
      );
      final state = await release.downloadAndInstall(targetDir: dir.path);
      expect(state.ready, isTrue);
      expect(attempts, 1, reason: 'only the successful candidate reaches install');
    } finally {
      await good.close();
      await bad.close();
      dir.deleteSync(recursive: true);
    }
  });

  test('install 原生校验失败时不吞错、不在其它代理上重试', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      request.response.add(List<int>.filled(2048, 0x50));
      await request.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('lcb_node_rel_verify');
    var attempts = 0;
    try {
      final release = NodeRelease(
        client: HttpClient(),
        urls: [
          'http://127.0.0.1:${server.port}/zip',
          'http://127.0.0.1:${server.port}/zip',
        ],
        install: (path) async {
          attempts++;
          throw const NodeChannelException('校验不通过');
        },
      );
      await expectLater(
        release.downloadAndInstall(targetDir: dir.path),
        throwsA(isA<NodeChannelException>().having(
          (e) => e.toString(),
          'message',
          contains('校验不通过'),
        )),
      );
      // install is reached once: a verify failure must NOT be masked by a
      // retry on the next candidate (that would hide a tampered package).
      expect(attempts, 1);
    } finally {
      await server.close();
      dir.deleteSync(recursive: true);
    }
  });

  test('全部地址失败时抛真实错误，不假装安装成功', () async {
    final dir = await Directory.systemTemp.createTemp('lcb_node_rel_fail');
    var installCalls = 0;
    try {
      final release = NodeRelease(
        client: HttpClient(),
        urls: ['http://127.0.0.1:1/zip'],
        install: (path) async {
          installCalls++;
          return fakeState();
        },
      );
      await expectLater(
        release.downloadAndInstall(targetDir: dir.path),
        throwsA(isA<NodeReleaseException>().having(
          (e) => e.message,
          'message',
          contains('下载失败'),
        )),
      );
      expect(installCalls, 0);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
