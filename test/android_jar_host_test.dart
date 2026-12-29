import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/android_jar_host.dart';
import 'package:lai_cui_ba/services/script_runtime.dart';

import 'dart:io';

/// Fakes the JNI bridge so the wire protocol can be tested on the desktop.
class _Bridge {
  final List<Map<String, dynamic>> requests = [];
  final Map<String, String> canned;

  _Bridge(this.canned);

  Future<String> call(String request) async {
    final decoded = jsonDecode(request) as Map<String, dynamic>;
    requests.add(decoded);
    final op = decoded['op'] as String;
    final result = canned[op];
    if (result == null) {
      return jsonEncode({
        'id': decoded['id'],
        'ok': false,
        'error': 'no canned reply for $op',
      });
    }
    return jsonEncode({
      'id': decoded['id'],
      'ok': true,
      'result': jsonDecode(result),
    });
  }
}

void main() {
  test('jar host sends bound jar/api on every call', () async {
    final bridge = _Bridge({
      'ping': jsonEncode('jar-1.1.9'),
      'call': jsonEncode('{"list":[]}'),
      'release': 'null',
    });
    final host = AndroidJarHost(exec: bridge.call);
    await host.start();

    host.bind('src|site', jar: 'https://x/spider.jpg;md5;abc', api: 'csp_DouDouGuard');
    final result = await host.call(
      key: 'src|site',
      path: 'https://x/spider.jpg;md5;abc',
      method: 'home',
      ext: '{"flag":"1"}',
    );
    expect(result, '{"list":[]}');

    final call = bridge.requests.firstWhere((r) => r['op'] == 'call');
    expect(call['key'], 'src|site');
    expect(call['jar'], 'https://x/spider.jpg;md5;abc');
    expect(call['api'], 'csp_DouDouGuard');
    expect(call['method'], 'home');
    expect(call['ext'], '{"flag":"1"}');
  });

  test('start surfaces the real ping failure instead of a bare answer', () async {
    final host = AndroidJarHost(
      exec: (request) async => throw StateError(
        'JClass.forName: app/laicuiba/jar/JarBridge not found',
      ),
    );
    await expectLater(
      host.start(),
      throwsA(
        predicate<Object>((e) => '$e'.contains('JarBridge not found')),
      ),
    );
  });

  test('unbound key falls back to path, no api', () async {
    final bridge = _Bridge({'ping': jsonEncode('jar'), 'call': jsonEncode('{}')});
    final host = AndroidJarHost(exec: bridge.call);
    await host.start();
    await host.call(key: 'k', path: 'https://x/jar', method: 'home');
    final call = bridge.requests.firstWhere((r) => r['op'] == 'call');
    expect(call['jar'], 'https://x/jar');
    expect(call['api'], '');
  });

  test('release clears the binding for that key', () async {
    final bridge = _Bridge({
      'ping': jsonEncode('jar'),
      'call': jsonEncode('{}'),
      'release': 'null',
    });
    final host = AndroidJarHost(exec: bridge.call);
    await host.start();
    host.bind('k', jar: 'jar1', api: 'csp_A');
    await host.release('k');
    await host.call(key: 'k', path: 'fallback', method: 'home');
    final call = bridge.requests.lastWhere((r) => r['op'] == 'call');
    expect(call['jar'], 'fallback');
  });

  test('jar host decodes proxy replies', () async {
    final proxyResult = jsonEncode({
      'status': 200,
      'mime': 'application/json',
      'body': base64.encode(utf8.encode('{"ok":1}')),
      'headers': {'X-Test': 'yes'},
    });
    final bridge = _Bridge({'ping': jsonEncode('jar'), 'proxy': proxyResult});
    final host = AndroidJarHost(exec: bridge.call);
    await host.start();
    final reply = await host.proxy({'do': 'test'});
    expect(reply.status, 200);
    expect(utf8.decode(reply.body), '{"ok":1}');
    expect(reply.headers['X-Test'], ['yes']);
  });

  test('ScriptRuntime routes csp_ sites to a jar host', () async {
    final kinds = <String>[];
    final runtime = ScriptRuntime(
      pythonPath: '',
      hostScript: '',
      cacheDir: Directory.systemTemp,
      hostFactory: (kind) {
        kinds.add(kind);
        return AndroidJarHost(
          exec: (request) async => jsonEncode({
            'id': jsonDecode(request)['id'],
            'ok': true,
            'result': 'jar-1.1.9',
          }),
        );
      },
    );

    final source = _sourceWithJar();
    final client = await runtime.sourceFor(
      source: source,
      site: const SiteInfo(key: 'd1', name: '点播', api: 'csp_DouDouGuard'),
    );
    expect(client, isNotNull, reason: runtime.lastError);
    expect(kinds, contains('jar'));
    expect(client!.path, 'https://x/spider.jpg;md5;abc');
    await runtime.dispose();
  });

  test('csp_ api without a jar address fails honestly', () async {
    final runtime = ScriptRuntime(
      pythonPath: '',
      hostScript: '',
      cacheDir: Directory.systemTemp,
      hostFactory: (kind) => AndroidJarHost(
        exec: (request) async => jsonEncode({
          'id': jsonDecode(request)['id'],
          'ok': true,
          'result': 'jar',
        }),
      ),
    );
    const source = SourceInfo(id: 's', type: 'tvbox', name: 'x', url: '');
    final client = await runtime.sourceFor(
      source: source,
      site: const SiteInfo(key: 'k', name: 'x', api: 'csp_X'),
    );
    expect(client, isNull);
    expect(runtime.lastError, contains('jar 地址'));
    await runtime.dispose();
  });

  test('desktop still refuses a jar site', () async {
    final runtime = ScriptRuntime(
      pythonPath: '',
      hostScript: '',
      cacheDir: Directory.systemTemp,
    );
    final client = await runtime.sourceFor(
      source: _sourceWithJar(),
      site: const SiteInfo(key: 'k', name: 'x', api: 'csp_X'),
    );
    expect(client, isNull);
    expect(runtime.lastError, contains('当前平台不支持 jar'));
    await runtime.dispose();
  });

  test('desktop accepts a jar site when the factory supplies a host', () async {
    final kinds = <String>[];
    final runtime = ScriptRuntime(
      pythonPath: '',
      hostScript: '',
      cacheDir: Directory.systemTemp,
      hostFactory: (kind) {
        kinds.add(kind);
        // Only jar is overridden; js/py fall back to _buildHost (null here).
        return kind == 'jar'
            ? AndroidJarHost(
                exec: (request) async => jsonEncode({
                  'id': jsonDecode(request)['id'],
                  'ok': true,
                  'result': 'jar',
                }),
              )
            : null;
      },
    );
    expect(runtime.supportsJar, isTrue);

    final client = await runtime.sourceFor(
      source: _sourceWithJar(),
      site: const SiteInfo(key: 'k', name: 'x', api: 'csp_X'),
    );
    expect(client, isNotNull, reason: runtime.lastError);
    expect(kinds, contains('jar'));
    await runtime.dispose();
  });

  group('spider resolver at the shared sourceFor entry', () {
    const fresh =
        'https://x/spider-2026-12-18.jpg;md5;eccfaa9c0123456789abcdef01234567';
    const snapshot =
        'https://x/spider-old.jpg;md5;7fc767590123456789abcdef01234567';

    ScriptRuntime runtimeWith(Future<String?> Function(SourceInfo) resolver) =>
        ScriptRuntime(
          pythonPath: '',
          hostScript: '',
          cacheDir: Directory.systemTemp,
          hostFactory: (kind) => AndroidJarHost(
            exec: (request) async => jsonEncode({
              'id': jsonDecode(request)['id'],
              'ok': true,
              'result': 'jar-1.1.9',
            }),
          ),
          spiderResolver: resolver,
        );

    SourceInfo sourceWith(String jar) => SourceInfo(
      id: 's1',
      type: 'tvbox',
      name: '王二小源',
      url: 'https://subscribe.invalid/newwex.json',
      spider: jar,
    );

    const site = SiteInfo(key: 'k', name: '名师', api: 'csp_Test');

    test('binds the freshly resolved address, not the stored snapshot', () async {
      final runtime = runtimeWith((source) async => fresh);
      addTearDown(runtime.dispose);

      final client = await runtime.sourceFor(
        source: sourceWith(snapshot),
        site: site,
      );

      expect(client, isNotNull, reason: runtime.lastError);
      // sourceFor feeds `path` into host.bind; both desktop and Android hosts
      // receive this value, so one assertion covers the shared entry point.
      expect(client!.path, fresh);
    });

    test('falls back to the snapshot when the resolver fails', () async {
      final runtime = runtimeWith((source) async => throw StateError('offline'));
      addTearDown(runtime.dispose);

      final client = await runtime.sourceFor(
        source: sourceWith(snapshot),
        site: site,
      );

      expect(client, isNotNull, reason: runtime.lastError);
      expect(client!.path, snapshot);
    });

    test('falls back to the snapshot on an empty refresh', () async {
      final runtime = runtimeWith((source) async => null);
      addTearDown(runtime.dispose);

      final client = await runtime.sourceFor(
        source: sourceWith(snapshot),
        site: site,
      );

      expect(client!.path, snapshot);
    });

    test('falls back to the snapshot when the refresh is malformed', () async {
      var pulls = 0;
      final runtime = runtimeWith((source) async {
        pulls++;
        return 'https://x/spider.jpg;md5;not-hex';
      });
      addTearDown(runtime.dispose);

      final source = sourceWith(snapshot);
      final first = await runtime.sourceFor(source: source, site: site);
      final second = await runtime.sourceFor(source: source, site: site);

      expect(first!.path, snapshot);
      expect(second!.path, snapshot);
      expect(pulls, 1, reason: 'malformed refresh uses the short failure cache');
    });

    test('caches a refresh across sites of one source', () async {
      var pulls = 0;
      final runtime = runtimeWith((source) async {
        pulls++;
        return fresh;
      });
      addTearDown(runtime.dispose);

      final source = sourceWith(snapshot);
      await runtime.sourceFor(
        source: source,
        site: const SiteInfo(key: 'a', name: 'A', api: 'csp_A'),
      );
      await runtime.sourceFor(
        source: source,
        site: const SiteInfo(key: 'b', name: 'B', api: 'csp_B'),
      );

      expect(pulls, 1);
    });

    test('a changed snapshot resolves again instead of serving the TTL cache',
        () async {
      const newer =
          'https://x/spider-2026-12-19.jpg;md5;0123456789abcdef0123456789abcdef';
      var pulls = 0;
      final runtime = runtimeWith((source) async {
        pulls++;
        return source.spider == newer ? newer : fresh;
      });
      addTearDown(runtime.dispose);

      final first = await runtime.sourceFor(
        source: sourceWith(snapshot),
        site: site,
      );
      expect(first!.path, fresh);
      expect(pulls, 1);

      final second = await runtime.sourceFor(
        source: sourceWith(newer),
        site: site,
      );
      expect(second!.path, newer);
      expect(pulls, 2);
    });

    test('a synchronous resolver throw falls back to the snapshot', () async {
      final runtime = runtimeWith((source) => throw StateError('sync'));
      addTearDown(runtime.dispose);

      final client = await runtime.sourceFor(
        source: sourceWith(snapshot),
        site: site,
      );

      expect(client, isNotNull, reason: runtime.lastError);
      expect(client!.path, snapshot);
    });

    test('a failed refresh is cached briefly instead of retried per call',
        () async {
      var pulls = 0;
      final runtime = runtimeWith((source) async {
        pulls++;
        throw StateError('offline');
      });
      addTearDown(runtime.dispose);

      final source = sourceWith(snapshot);
      final first = await runtime.sourceFor(source: source, site: site);
      final second = await runtime.sourceFor(source: source, site: site);

      expect(first!.path, snapshot);
      expect(second!.path, snapshot);
      expect(pulls, 1);
    });

    test('concurrent calls for one source share a single in-flight pull',
        () async {
      final gate = Completer<String?>();
      var pulls = 0;
      final runtime = runtimeWith((source) {
        pulls++;
        return gate.future;
      });
      addTearDown(runtime.dispose);

      final source = sourceWith(snapshot);
      final a = runtime.sourceFor(
        source: source,
        site: const SiteInfo(key: 'a', name: 'A', api: 'csp_A'),
      );
      final b = runtime.sourceFor(
        source: source,
        site: const SiteInfo(key: 'b', name: 'B', api: 'csp_B'),
      );
      expect(pulls, 1);

      gate.complete(fresh);
      final first = await a;
      final second = await b;
      expect(first!.path, fresh);
      expect(second!.path, fresh);
      expect(pulls, 1);
    });

    test('switching to a freshly resolved jar keeps api bound on the client',
        () async {
      final calls = <Map<String, dynamic>>[];
      final runtime = ScriptRuntime(
        pythonPath: '',
        hostScript: '',
        cacheDir: Directory.systemTemp,
        hostFactory: (kind) => AndroidJarHost(
          exec: (request) async {
            final decoded = jsonDecode(request) as Map<String, dynamic>;
            final op = decoded['op'] as String;
            if (op == 'call') {
              calls.add(Map<String, dynamic>.from(decoded));
            }
            final canned = switch (op) {
              'ping' => jsonEncode('jar'),
              'call' => jsonEncode('{"class":[]}'),
              _ => 'null',
            };
            return jsonEncode({
              'id': decoded['id'],
              'ok': true,
              'result': jsonDecode(canned),
            });
          },
        ),
        spiderResolver: (source) async =>
            source.spider == snapshot ? snapshot : fresh,
      );
      addTearDown(runtime.dispose);

      final first = await runtime.sourceFor(
        source: sourceWith(snapshot),
        site: site,
      );
      await first!.home();

      final second = await runtime.sourceFor(
        source: sourceWith(fresh),
        site: site,
      );
      expect(second!.path, fresh);
      await second.home();

      expect(calls, hasLength(2));
      expect(calls.last['jar'], fresh);
      expect(calls.last['api'], 'csp_Test');
    });

    test('changing api under the same jar releases and rebinds the spider',
        () async {
      final ops = <String>[];
      final calls = <Map<String, dynamic>>[];
      final runtime = ScriptRuntime(
        pythonPath: '',
        hostScript: '',
        cacheDir: Directory.systemTemp,
        hostFactory: (kind) => AndroidJarHost(
          exec: (request) async {
            final decoded = jsonDecode(request) as Map<String, dynamic>;
            final op = decoded['op'] as String;
            ops.add(op);
            if (op == 'call') {
              calls.add(Map<String, dynamic>.from(decoded));
            }
            final canned = switch (op) {
              'ping' => jsonEncode('jar'),
              'call' => jsonEncode('{"class":[]}'),
              _ => 'null',
            };
            return jsonEncode({
              'id': decoded['id'],
              'ok': true,
              'result': jsonDecode(canned),
            });
          },
        ),
      );
      addTearDown(runtime.dispose);

      final source = sourceWith(snapshot);
      final first = await runtime.sourceFor(
        source: source,
        site: site,
      );
      await first!.home();

      final second = await runtime.sourceFor(
        source: source,
        site: const SiteInfo(key: 'k', name: '名师', api: 'csp_Renamed'),
      );
      expect(identical(second, first), isFalse);
      expect(second!.api, 'csp_Renamed');
      await second.home();

      expect(ops.where((op) => op == 'release'), hasLength(1));
      expect(calls.last['jar'], snapshot);
      expect(calls.last['api'], 'csp_Renamed');
    });
  });
}

SourceInfo _sourceWithJar() => const SourceInfo(
  id: 's1',
  type: 'tvbox',
  name: '饭太硬',
  url: 'http://www.xn--sss604efuw.cc/tv',
  spider: 'https://x/spider.jpg;md5;abc',
);
