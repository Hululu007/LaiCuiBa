import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/cat_panel_session.dart';
import 'package:lai_cui_ba/services/cat_panel_proxy.dart';

/// Offline tests for the local reverse proxy that keeps CatPawOpen's 「源仓库」
/// working when the 猫源 runtime's bare axios call to raw.githubusercontent.com
/// hangs. The upstream here is a loopback HttpServer, and the mirror fetcher is
/// injected so no public network is touched.
void main() {
  HttpServer? upstream;
  CatPanelProxy? proxy;
  final mirrorFiles = <String, List<int>>{};

  Future<void> startUpstream(
    Future<void> Function(HttpRequest request) handler,
  ) async {
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    upstream!.listen((request) async {
      try {
        await handler(request);
      } on Object {
        try {
          request.response.statusCode = 500;
          await request.response.close();
        } on Object {
          // Already closed.
        }
      }
    });
  }

  Future<String> baseUrl() async {
    final uri = await proxy!.start(upstream!.port);
    return uri!.toString().replaceFirst('/website', '');
  }

  Future<Map<String, dynamic>> get(String path) async {
    final uri = Uri.parse('${await baseUrl()}$path');
    final client = HttpClient();
    try {
      final request = await client.getUrl(uri);
      final response = await request.close();
      return {
        'status': response.statusCode,
        'body': jsonDecode(utf8.decode(await response.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        ))) as Map<String, dynamic>,
      };
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> post(String path, Object body) async {
    final uri = Uri.parse('${await baseUrl()}$path');
    final client = HttpClient();
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
      final response = await request.close();
      return {
        'status': response.statusCode,
        'body': jsonDecode(utf8.decode(await response.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        ))) as Map<String, dynamic>,
      };
    } finally {
      client.close(force: true);
    }
  }

  List<int> manifest(List<Map<String, dynamic>> entries) =>
      utf8.encode(jsonEncode(entries));

  Map<String, dynamic> entry(String key, String filename, List<int> js) => {
        'key': key,
        'type': 3,
        'name': '演示源',
        'filename': filename,
        'revision': crypto.sha256.convert(js).toString().substring(0, 16),
      };

  setUp(() {
    mirrorFiles.clear();
  });

  tearDown(() async {
    await proxy?.stop();
    await upstream?.close(force: true);
    proxy = null;
    upstream = null;
  });

  test('binds all IPv4 interfaces so LAN QR clients can reach the panel',
      () async {
    await startUpstream((request) async {
      request.response.write('ok');
      await request.response.close();
    });
    proxy = CatPanelProxy();
    final uri = await proxy!.start(upstream!.port);
    expect(uri.toString(), startsWith('http://127.0.0.1:'));
    expect(proxy!.address?.address, '0.0.0.0');
  });

  test('passes ordinary panel routes and working repository replies through',
      () async {
    var mirrors = 0;
    await startUpstream((request) async {
      final response = request.response;
      if (request.uri.path == '/website/hello') {
        response.headers.set('set-cookie', 'panel=abc');
        response.write('hello panel');
      } else {
        response.write(jsonEncode({'code': 0, 'data': [
          {'key': 'native', 'filename': 'native.js'}
        ]}));
      }
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorFetcher: (_, __) async {
        mirrors++;
        return null;
      },
    );

    final client = HttpClient();
    final helloRequest = await client.getUrl(
      Uri.parse('${await baseUrl()}/website/hello'),
    );
    final helloResponse = await helloRequest.close();
    final helloBody = utf8.decode(
      await helloResponse.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      ),
    );
    client.close(force: true);
    expect(helloResponse.statusCode, 200);
    expect(helloBody, 'hello panel');
    expect(helloResponse.headers.value('set-cookie'), 'panel=abc');
    final repo = await get('/website/local-js/repository');
    expect(repo['status'], 200);
    expect((repo['body']['data'] as List).single['key'], 'native');
    expect(mirrors, 0);
  });

  test('falls back to mirrors with installed info when repository returns 502',
      () async {
    final js = utf8.encode('var meta = { key: "demo", name: "演示", type: 3 };');
    final item = entry('demo', 'demo.js', js);
    mirrorFiles['index.json'] = manifest([item]);
    mirrorFiles['demo.js'] = js;

    await startUpstream((request) async {
      final response = request.response;
      if (request.uri.path == '/website/local-js/repository') {
        response.statusCode = 502;
        response.write(jsonEncode({
          'statusCode': 502,
          'error': 'Bad Gateway',
          'message': '下载 index.json 失败：timeout of 20000ms exceeded',
        }));
      } else if (request.uri.path == '/website/local-js/list') {
        response.write(jsonEncode({
          'code': 0,
          'data': {
            'files': [
              {
                'name': 'demo.js',
                'revision': item['revision'],
                'sourceKey': 'demo',
                'sourceType': 3,
              }
            ]
          }
        }));
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorFetcher: (name, _) async => mirrorFiles[name],
    );

    final repo = await get('/website/local-js/repository');
    expect(repo['status'], 200);
    expect(repo['body']['code'], 0);
    final data = (repo['body']['data'] as List).single as Map<String, dynamic>;
    expect(data['key'], 'demo');
    expect(data['revision'], item['revision']);
    expect(data['installedFile'], 'demo.js');
    expect(data['installedRevision'], item['revision']);
  });

  test('falls back promptly when the repository endpoint hangs', () async {
    final item = {
      'key': 'demo',
      'type': 3,
      'name': '演示源',
      'filename': 'demo.js',
      'revision': '0123456789abcdef',
    };
    mirrorFiles['index.json'] = manifest([item]);

    await startUpstream((request) async {
      if (request.uri.path == '/website/local-js/repository') {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      try {
        request.response.write(jsonEncode({'code': 0, 'data': []}));
        await request.response.close();
      } on Object {
        // Already closed.
      }
    });
    proxy = CatPanelProxy(
      upstreamTimeout: const Duration(milliseconds: 100),
      mirrorFetcher: (name, _) async => mirrorFiles[name],
    );

    final sw = Stopwatch()..start();
    final repo = await get('/website/local-js/repository');
    sw.stop();
    expect(repo['status'], 200);
    expect((repo['body']['data'] as List), hasLength(1));
    expect(sw.elapsedMilliseconds, lessThan(1500));
  });

  test('import falls back to mirrors, verifies sha256 and uploads via panel',
      () async {
    final js = utf8.encode('''
import _axios from "axios";
var demo = {
  meta: {
    key: "demo",
    name: "演示",
    type: 3
  }
};
export default demo;
''');
    final item = entry('demo', 'demo.js', js);
    mirrorFiles['index.json'] = manifest([item]);
    mirrorFiles['demo.js'] = js;
    final uploaded = <String, List<int>>{};

    await startUpstream((request) async {
      final response = request.response;
      if (request.uri.path == '/website/local-js/repository/import') {
        response.statusCode = 502;
        response.write(jsonEncode({'message': 'timeout of 20000ms exceeded'}));
      } else if (request.uri.path == '/website/local-js/list') {
        response.write(jsonEncode({'code': 0, 'data': {'files': []}}));
      } else if (request.uri.path == '/website/local-js/upload') {
        final bytes = await request.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        );
        uploaded[request.uri.toString()] = bytes;
        response.write(jsonEncode({'code': 0}));
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorFetcher: (name, _) async => mirrorFiles[name],
    );

    final res = await post('/website/local-js/repository/import', item);
    expect(res['status'], 200);
    expect(res['body']['code'], 0);
    final data = res['body']['data'] as Map<String, dynamic>;
    expect(data['filename'], 'demo.js');
    expect(data['revision'], item['revision']);
    expect(data['unchanged'], false);
    expect(uploaded.keys.single, contains('name=demo.js&overwrite=false'));
    expect(uploaded.values.single, js);
  });

  test('import rejects a mirror file whose sha256 disagrees with the manifest',
      () async {
    final js = utf8.encode('meta: { key: "demo", name: "演示", type: 3 }');
    final item = entry('demo', 'demo.js', js);
    // Simulate a corrupt mirror response by swapping the revision.
    final mismatched = {...item, 'revision': '0000000000000000'};
    mirrorFiles['demo.js'] = js;
    var uploads = 0;

    await startUpstream((request) async {
      final response = request.response;
      if (request.uri.path == '/website/local-js/repository/import') {
        response.statusCode = 502;
      } else if (request.uri.path == '/website/local-js/upload') {
        uploads++;
      }
      response.write(jsonEncode({'code': 0}));
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorFetcher: (name, _) async => mirrorFiles[name],
    );

    final res = await post('/website/local-js/repository/import', mismatched);
    expect(res['status'], 502);
    expect(res['body']['message'], contains('JS 内容与清单版本不一致'));
    expect(uploads, 0);
  });

  test('skips a mirror that answers 200 with an error page for index.json',
      () async {
    final js = utf8.encode('var meta = { key: "demo", name: "演示", type: 3 };');
    final item = entry('demo', 'demo.js', js);
    final validManifest = manifest([item]);
    var badHits = 0;
    var goodHits = 0;
    final mirror = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => mirror.close(force: true));
    mirror.listen((request) async {
      if (request.uri.path.startsWith('/bad')) {
        badHits++;
        request.response.write('<html><body>mirror rate limited</body></html>');
      } else {
        goodHits++;
        request.response.add(validManifest);
      }
      await request.response.close();
    });
    await startUpstream((request) async {
      final response = request.response;
      if (request.uri.path == '/website/local-js/list') {
        response.write(jsonEncode({'code': 0, 'data': {'files': []}}));
      } else {
        response.statusCode = 502;
        response.write(jsonEncode({'message': 'timeout'}));
      }
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorCandidates: (_) => [
        'http://127.0.0.1:${mirror.port}/bad/index.json',
        'http://127.0.0.1:${mirror.port}/good/index.json',
      ],
    );

    final repo = await get('/website/local-js/repository');
    expect(repo['status'], 200);
    expect((repo['body']['data'] as List).single['key'], 'demo');
    expect(badHits, 1, reason: '第一个镜像返回了 200 错误页，仍应尝试下一个');
    expect(goodHits, 1);
  });

  test('skips a mirror that answers 200 with error HTML for a source file',
      () async {
    final js = utf8.encode('''
import _axios from "axios";
var demo = {
  meta: {
    key: "demo",
    name: "演示",
    type: 3
  }
};
export default demo;
''');
    final item = entry('demo', 'demo.js', js);
    final uploaded = <String, List<int>>{};
    var badHits = 0;
    var goodHits = 0;
    final mirror = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async => mirror.close(force: true));
    mirror.listen((request) async {
      if (request.uri.path.startsWith('/bad')) {
        badHits++;
        request.response.write('<html><body>rate limited</body></html>');
      } else {
        goodHits++;
        request.response.add(js);
      }
      await request.response.close();
    });
    await startUpstream((request) async {
      final response = request.response;
      if (request.uri.path == '/website/local-js/repository/import') {
        response.statusCode = 502;
        response.write(jsonEncode({'message': 'timeout of 20000ms exceeded'}));
      } else if (request.uri.path == '/website/local-js/list') {
        response.write(jsonEncode({'code': 0, 'data': {'files': []}}));
      } else if (request.uri.path == '/website/local-js/upload') {
        final bytes = await request.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        );
        uploaded[request.uri.toString()] = bytes;
        response.write(jsonEncode({'code': 0}));
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorCandidates: (_) => [
        'http://127.0.0.1:${mirror.port}/bad/demo.js',
        'http://127.0.0.1:${mirror.port}/good/demo.js',
      ],
    );

    final res = await post('/website/local-js/repository/import', item);
    expect(res['status'], 200);
    expect(res['body']['code'], 0);
    expect(badHits, 1);
    expect(goodHits, 1);
    expect(uploaded.values.single, js);
  });

  test('rejects a manifest with duplicate keys', () async {
    final item = {
      'key': 'demo',
      'type': 3,
      'name': '演示源',
      'filename': 'demo.js',
      'revision': '0123456789abcdef',
    };
    mirrorFiles['index.json'] = manifest([item, {...item, 'filename': 'other.js'}]);

    await startUpstream((request) async {
      request.response.statusCode = 502;
      await request.response.close();
    });
    proxy = CatPanelProxy(
      mirrorFetcher: (name, _) async => mirrorFiles[name],
    );

    final repo = await get('/website/local-js/repository');
    expect(repo['status'], 502);
    expect(repo['body']['message'], contains('源仓库清单格式无效'));
  });

  test('repository import persists the panel site list and notifies the app',
      () async {
    final js = utf8.encode(
      'var demo = { meta: { key: "demo", name: "演示", type: 3 } };',
    );
    final item = entry('demo', 'demo.js', js);
    mirrorFiles['demo.js'] = js;
    var changed = 0;
    final session = CatPanelSession();
    session.onPanelChanged = () => changed++;
    List? persisted;

    await startUpstream((request) async {
      final response = request.response;
      final path = request.uri.path;
      if (path == '/website/local-js/repository/import') {
        response.statusCode = 502;
      } else if (path == '/website/local-js/upload') {
        response.write(jsonEncode({'code': 0}));
      } else if (path == '/website/local-js/list') {
        response.write(jsonEncode({
          'code': 0,
          'data': {
            'files': [
              {
                'name': 'demo.js',
                'sourceKey': 'demo',
                'sourceType': 3,
                'sourceName': '演示源',
              },
            ],
          },
        }));
      } else if (path == '/full-config') {
        response.write(jsonEncode({
          'video': {
            'sites': [
              {'key': 'nodejs_static', 'name': '静态站'},
            ],
          },
        }));
      } else if (path == '/website/sites/list') {
        if (request.method == 'PUT') {
          final raw = await request.fold<List<int>>(
            <int>[],
            (acc, chunk) => acc..addAll(chunk),
          );
          persisted = (jsonDecode(utf8.decode(raw)) as Map)['list'] as List;
        } else {
          response.write(jsonEncode({
            'code': 0,
            'data': [
              {'key': 'nodejs_static', 'name': '静态站', 'enable': false},
            ],
          }));
        }
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorFetcher: (name, _) async => mirrorFiles[name],
      session: session,
    );

    final res = await post('/website/local-js/repository/import', item);
    expect(res['status'], 200, reason: 'response=$res');
    await proxy!.lastImportFollowUp;
    expect(changed, 1);
    expect(persisted, isNotNull);
    final list = persisted!.cast<Map<String, dynamic>>();
    expect(
      list.map((s) => s['key']),
      ['nodejs_static', 'demo'],
    );
    expect(list.first['enable'], false);
    expect(list.last['name'], '演示源');
    expect(list.last['enable'], true);
    expect(list.last['localJsFile'], 'demo.js');
  });

  test('failed repository import neither persists nor notifies', () async {
    final js = utf8.encode('var meta = { key: "demo", type: 3 };');
    final item = {...entry('demo', 'demo.js', js), 'revision': '0000000000000000'};
    mirrorFiles['demo.js'] = js;
    var changed = 0;
    var writes = 0;
    final session = CatPanelSession();
    session.onPanelChanged = () => changed++;

    await startUpstream((request) async {
      final response = request.response;
      if (request.uri.path == '/website/local-js/repository/import') {
        response.statusCode = 502;
      } else if (request.method == 'PUT' &&
          request.uri.path == '/website/sites/list') {
        writes++;
      }
      await response.close();
    });
    proxy = CatPanelProxy(
      mirrorFetcher: (name, _) async => mirrorFiles[name],
      session: session,
    );

    final res = await post('/website/local-js/repository/import', item);
    expect(res['status'], 502);
    await proxy!.lastImportFollowUp;
    expect(writes, 0);
    expect(changed, 0);
  });

  test('mirrors panel password 401 and login state into the session', () async {
    await startUpstream((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (request.uri.path == '/website/sites/list') {
        response.statusCode = 401;
        response.write(jsonEncode({
          'code': 'PANEL_LOGIN_REQUIRED',
          'message': '请先登录配置面板',
        }));
      } else if (request.uri.path == '/website/panel-auth/login') {
        response.write(jsonEncode({
          'code': 0,
          'data': {
            'enabled': true,
            'source': 'local',
            'authenticated': true,
          },
        }));
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    final session = CatPanelSession();
    addTearDown(session.dispose);
    proxy = CatPanelProxy(session: session);

    expect((await get('/website/sites/list'))['status'], 401);
    expect(session.panelLoginRequired, isTrue);

    final login = await post('/website/panel-auth/login', {
      'password': 'demo-password',
    });
    expect(login['status'], 200);
    expect(session.panelLoginRequired, isFalse);
    expect(session.panelAuthEnabled, isTrue);
  });

  test('refreshAuthStatus reads panel-auth/status without faking a 401',
      () async {
    await startUpstream((request) async {
      final response = request.response;
      response.headers.contentType = ContentType.json;
      if (request.uri.path == '/website/panel-auth/status') {
        response.write(jsonEncode({
          'code': 0,
          'data': {
            'enabled': true,
            'source': 'local',
            'authenticated': false,
          },
        }));
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    final session = CatPanelSession();
    addTearDown(session.dispose);
    proxy = CatPanelProxy(session: session);
    await proxy!.start(upstream!.port);

    await proxy!.refreshAuthStatus();
    expect(session.panelAuthEnabled, isTrue);
    expect(session.panelLoginRequired, isFalse);
  });

  test('successful backup restore notifies once and failed restore does not',
      () async {
    var restores = 0;
    var received = <int>[];
    var failNext = false;
    await startUpstream((request) async {
      final response = request.response;
      if (request.method == 'PUT' && request.uri.path == '/website/backup') {
        received = await request.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        );
        if (failNext) {
          response.statusCode = 500;
        } else {
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode({'code': 0}));
        }
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    final session = CatPanelSession();
    addTearDown(session.dispose);
    session.onBackupRestored = () async => restores++;
    proxy = CatPanelProxy(session: session);
    final base = await baseUrl();

    Future<int> putBackup(List<int> bytes) async {
      final client = HttpClient();
      try {
        final request = await client.putUrl(
          Uri.parse('$base/website/backup'),
        );
        request.headers.set('content-type', 'application/octet-stream');
        request.add(bytes);
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    final archive = List<int>.generate(1024, (i) => i % 251);
    expect(await putBackup(archive), 200);
    expect(received, archive, reason: '恢复压缩包必须原样转发');
    await Future<void>.delayed(Duration.zero);
    expect(restores, 1);

    failNext = true;
    expect(await putBackup(archive), 500);
    await Future<void>.delayed(Duration.zero);
    expect(restores, 1, reason: '失败的恢复不能触发重载');
  });
}
