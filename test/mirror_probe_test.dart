import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/github_mirrors.dart';
import 'package:lai_cui_ba/services/mirror_probe.dart';
import 'package:lai_cui_ba/services/network_settings.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GitHubMirrors.resetForTest();
    MirrorProbe.resetForTest();
    NetworkSettings.inheritSystemProxy = false;
  });

  tearDown(() {
    GitHubMirrors.resetForTest();
    MirrorProbe.resetForTest();
  });

  group('probePrefix', () {
    Future<HttpServer> serve(
      Future<void> Function(HttpRequest request) handler,
    ) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        unawaited(
          Future(() async {
            try {
              await handler(request);
            } on Object {
              // 客户端读满采样字节后会主动断开，写入失败无需处理。
            }
          }),
        );
      });
      return server;
    }

    test('读取 Range 响应，记录延迟与吞吐', () async {
      String? range;
      final payload = List<int>.filled(128 * 1024, 7);
      final server = await serve((request) async {
        range = request.headers.value(HttpHeaders.rangeHeader);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.contentType = ContentType(
          'application',
          'octet-stream',
        );
        request.response.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      });
      addTearDown(server.close);

      final prefix = 'http://127.0.0.1:${server.port}/';
      final result = await MirrorProbe.probePrefix(prefix);
      expect(result.ok, isTrue);
      expect(result.prefix, prefix);
      expect(result.latencyMs, isNotNull);
      expect(result.latencyMs!, greaterThanOrEqualTo(0));
      expect(result.speedBytesPerSecond, greaterThan(0));
      expect(range, 'bytes=0-${128 * 1024 - 1}');
    });

    test('不支持 Range 的 200 响应也能测速，且只读取采样上限', () async {
      final payload = List<int>.filled(400 * 1024, 3);
      final server = await serve((request) async {
        request.response.statusCode = HttpStatus.ok;
        request.response.headers.contentType = ContentType(
          'application',
          'octet-stream',
        );
        request.response.contentLength = payload.length;
        request.response.add(payload);
        await request.response.close();
      });
      addTearDown(server.close);

      final result = await MirrorProbe.probePrefix(
        'http://127.0.0.1:${server.port}/',
      );
      expect(result.ok, isTrue);
      expect(result.speedBytesPerSecond, greaterThan(0));
    });

    test('HTTP 错误标记为不可用', () async {
      final server = await serve((request) async {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      });
      addTearDown(server.close);

      final result = await MirrorProbe.probePrefix(
        'http://127.0.0.1:${server.port}/',
      );
      expect(result.ok, isFalse);
      expect(result.error, 'HTTP 404');
    });

    test('返回网页的 200 视为不可用', () async {
      final server = await serve((request) async {
        request.response.headers.contentType = ContentType.html;
        request.response.write('<html>blocked</html>');
        await request.response.close();
      });
      addTearDown(server.close);

      final result = await MirrorProbe.probePrefix(
        'http://127.0.0.1:${server.port}/',
      );
      expect(result.ok, isFalse);
      expect(result.error, '返回了网页');
    });

    test('连接失败标记为不可用', () async {
      // 先绑定再立刻关闭，拿到一个几乎肯定拒绝连接的端口。
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      final result = await MirrorProbe.probePrefix('http://127.0.0.1:$port/');
      expect(result.ok, isFalse);
      expect(result.error, isNotNull);
    });
  });

  group('measure', () {
    test('可用项按速度降序，不可用项排在后面，第一名写入自动偏好', () async {
      final results = await MirrorProbe.measure(
        prefixes: const [
          'https://a.test/',
          'https://b.test/',
          'https://c.test/',
        ],
        probe: (prefix) async => switch (prefix) {
          'https://a.test/' => const MirrorProbeResult(
            prefix: 'https://a.test/',
            latencyMs: 100,
            speedBytesPerSecond: 100 * 1024,
          ),
          'https://b.test/' => MirrorProbeResult.unavailable(
            prefix,
            'HTTP 502',
          ),
          _ => const MirrorProbeResult(
            prefix: 'https://c.test/',
            latencyMs: 300,
            speedBytesPerSecond: 500 * 1024,
          ),
        },
      );
      expect(results.map((r) => r.prefix), [
        'https://c.test/',
        'https://a.test/',
        'https://b.test/',
      ]);
      expect(MirrorProbe.bestPrefix, 'https://c.test/');
      expect(GitHubMirrors.autoBestPrefix, 'https://c.test/');
      expect(MirrorProbe.isFresh, isTrue);
      // 自动模式下，接下来下载的第一候选就是测速第一名。
      expect(
        GitHubMirrors.downloadUrls('https://github.com/x/y'),
        contains('https://c.test/https://github.com/x/y'),
      );
    });

    test('探测抛异常视为不可用，不中断其它镜像', () async {
      final results = await MirrorProbe.measure(
        prefixes: const ['https://bad.test/', 'https://good.test/'],
        probe: (prefix) async {
          if (prefix.contains('bad')) throw StateError('boom');
          return const MirrorProbeResult(
            prefix: 'https://good.test/',
            latencyMs: 50,
            speedBytesPerSecond: 2048,
          );
        },
      );
      expect(results.first.ok, isTrue);
      expect(results.first.prefix, 'https://good.test/');
      expect(results.last.ok, isFalse);
      expect(results.last.error, isNotNull);
    });

    test('全部不可用时 bestPrefix 为空且不会记录最差为最优', () async {
      final results = await MirrorProbe.measure(
        prefixes: const ['https://a.test/'],
        probe: (prefix) async => MirrorProbeResult.unavailable(prefix, '超时'),
      );
      expect(results.single.ok, isFalse);
      expect(MirrorProbe.bestPrefix, isNull);
      expect(GitHubMirrors.autoBestPrefix, isNull);
    });

    test('测速第一名持久化后可在新会话恢复，超过 24 小时作废', () async {
      await MirrorProbe.measure(
        prefixes: const ['https://fast.test/'],
        probe: (prefix) async => const MirrorProbeResult(
          prefix: 'https://fast.test/',
          latencyMs: 40,
          speedBytesPerSecond: 999999,
        ),
      );
      // 模拟重启：清内存状态，保留 SharedPreferences。
      MirrorProbe.resetForTest();
      GitHubMirrors.resetForTest();
      await MirrorProbe.restore();
      expect(GitHubMirrors.autoBestPrefix, 'https://fast.test/');

      // 写入过期时间后再恢复，应丢弃。
      MirrorProbe.resetForTest();
      GitHubMirrors.resetForTest();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        'lcb_github_mirror_probe_at',
        DateTime.now()
            .subtract(const Duration(hours: 25))
            .millisecondsSinceEpoch,
      );
      await MirrorProbe.restore();
      expect(GitHubMirrors.autoBestPrefix, isNull);
    });
  });

  test('formatSpeed 按 KB/s 与 MB/s 展示', () {
    expect(MirrorProbe.formatSpeed(175 * 1024), '175 KB/s');
    expect(MirrorProbe.formatSpeed(2 * 1024 * 1024), '2.0 MB/s');
  });
}
