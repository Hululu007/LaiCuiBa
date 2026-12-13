import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/android_quickjs_host.dart';
import 'package:lai_cui_ba/services/script_runtime.dart';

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
  test('QuickJS host speaks the shared SourceHost protocol', () async {
    final bridge = _Bridge({
      'ping': jsonEncode('quickjs-1.1.9'),
      'port': 'null',
      'call': jsonEncode('{"list":[]}'),
      'release': 'null',
    });
    final host = AndroidQuickJsHost(exec: bridge.call);

    await host.start(dartPort: 12345);

    final result = await host.call(
      key: 'site|1',
      path: '/data/js/site.js',
      method: 'home',
      ext: '{"flag":"1"}',
    );
    expect(result, '{"list":[]}');

    final call = bridge.requests.firstWhere((r) => r['op'] == 'call');
    expect(call['key'], 'site|1');
    expect(call['path'], '/data/js/site.js');
    expect(call['method'], 'home');
    expect(call['ext'], '{"flag":"1"}');

    await host.release('site|1');
    expect(bridge.requests.any((r) => r['op'] == 'release'), isTrue);
  });

  test('QuickJS host decodes proxy replies like every other host', () async {
    final proxyResult = jsonEncode({
      'status': 200,
      'mime': 'application/json',
      'body': base64.encode(utf8.encode('{"ok":1}')),
      'headers': {'X-Test': 'yes'},
    });
    final bridge = _Bridge({
      'ping': jsonEncode('quickjs'),
      'proxy': proxyResult,
    });
    final host = AndroidQuickJsHost(exec: bridge.call);
    await host.start();

    final reply = await host.proxy({'do': 'test'});
    expect(reply.status, 200);
    expect(reply.mime, 'application/json');
    expect(utf8.decode(reply.body), '{"ok":1}');
    expect(reply.headers['X-Test'], ['yes']);
  });

  test('Android js host is selected by kind, without node.exe', () async {
    final seen = <String>[];
    final runtime = ScriptRuntime(
      pythonPath: '',
      hostScript: '',
      cacheDir: Directory.systemTemp,
      androidJsHost: true,
      hostFactory: (kind) {
        seen.add(kind);
        return AndroidQuickJsHost(
          exec: (request) async => jsonEncode({
            'id': jsonDecode(request)['id'],
            'ok': true,
            'result': 'quickjs',
          }),
        );
      },
    );

    // No nodePath / jsHostScript at all: must still report js support.
    expect(runtime.supportsJs, isTrue);
    await runtime.dispose();
  });

  test('desktop path still needs node.exe and js_site_host.js', () {
    final runtime = ScriptRuntime(
      pythonPath: '',
      hostScript: '',
      cacheDir: Directory.systemTemp,
    );
    expect(runtime.supportsJs, isFalse);
  });
}
