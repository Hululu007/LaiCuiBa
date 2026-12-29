import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/android_jar_host.dart';
import 'package:lai_cui_ba/services/android_quickjs_host.dart';
import 'package:lai_cui_ba/services/chaquopy_py_host.dart';
import 'package:lai_cui_ba/services/js_host.dart';
import 'package:lai_cui_ba/services/py_host.dart';
import 'package:lai_cui_ba/services/remote_jar_host.dart';
import 'package:lai_cui_ba/services/source_host.dart';

/// The home catalogue decides whether to send categories one at a time or as
/// a concurrent batch from [SourceHost.serializesCalls]. These assertions pin
/// each real host to the scheduling its runtime actually has, and pin the
/// bridge-call budgets that keep Dart from abandoning calls the native
/// bridges are still running.
void main() {
  test('only runtimes that answer calls in order are marked serial', () {
    expect(
      SourceHost(executable: '', script: '', label: 'test').serializesCalls,
      isFalse,
    );
    // Python host: one thread per request.
    expect(
      PyHost(pythonPath: 'python', hostScript: 'py_host.py').serializesCalls,
      isFalse,
    );
    expect(
      ChaquopyPyHost(exec: (_) async => '{}').serializesCalls,
      isFalse,
    );
    // Jar host: catvod's shared fixed(5) pool.
    expect(AndroidJarHost(exec: (_) async => '{}').serializesCalls, isFalse);

    // Node `.js` host: single promise queue.
    expect(
      JsHost(
        nodePath: 'node',
        hostScript: 'js_site_host.js',
        dataDir: 'data',
      ).serializesCalls,
      isTrue,
    );
    // Compat guest: one RPC at a time.
    expect(
      RemoteJarHost(
        rpcUri: Uri.parse('http://127.0.0.1:9979/rpc'),
        token: 'token',
        jarPathFor: (_) async => '/guest/a.jar',
      ).serializesCalls,
      isTrue,
    );
    // QuickJS: script calls run on one owner queue.
    expect(
      AndroidQuickJsHost(exec: (_) async => '{}').serializesCalls,
      isTrue,
    );
  });

  test('Android jar and QuickJS budgets outlast their 30s bridges', () {
    final jar = AndroidJarHost(exec: (_) async => '{}');
    final quickjs = AndroidQuickJsHost(exec: (_) async => '{}');

    expect(jar.categoryCallTimeout, const Duration(seconds: 34));
    expect(quickjs.categoryCallTimeout, const Duration(seconds: 34));
    // Hosts without a native bridge budget keep the 15s default.
    expect(
      PyHost(pythonPath: 'python', hostScript: 'py_host.py')
          .categoryCallTimeout,
      const Duration(seconds: 15),
    );
    expect(
      ChaquopyPyHost(exec: (_) async => '{}').categoryCallTimeout,
      const Duration(seconds: 15),
    );
  });
}
