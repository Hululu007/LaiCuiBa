import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Android Node runtime packaging', () {
    const libs = {
      'arm64-v8a': 0x02, // ELFCLASS64
      'armeabi-v7a': 0x01, // ELFCLASS32
    };

    final runtime = File(
      'android/app/src/main/kotlin/app/laicuiba/NodeRuntime.kt',
    );

    test('loads libc++_shared before the Node shim', () {
      // The official nodejs-mobile libnode.so has DT_NEEDED libc++_shared.so.
      // Android only exposes the system copy under /system_ext to some
      // namespaces, so relying on it fails on real devices with
      // "not accessible for the namespace clns-N". The APK must supply the
      // library itself, and it must be loaded before libnode is dlopen()ed.
      final source = runtime.readAsStringSync();
      final cpp = source.indexOf('System.loadLibrary("c++_shared")');
      final shim = source.indexOf('System.loadLibrary("nodeshim")');
      expect(cpp, greaterThanOrEqualTo(0));
      expect(shim, greaterThan(cpp));
    });

    test('picks the primary ABI and rejects unsupported hosts early', () {
      // MuMu lists arm64-v8a after x86_64 but runs an x86_64 process. A
      // bitness-only check installed an ARM libnode there, state said 已安装,
      // and each source check died on libc++_shared instead of saying the
      // device has no corresponding runtime.
      final source = runtime.readAsStringSync();
      final abiStart = source.indexOf('private fun abi()');
      final abiEnd = source.indexOf('/**', abiStart);
      final abiBody = source.substring(abiStart, abiEnd);
      expect(abiBody, contains('Build.SUPPORTED_ABIS.firstOrNull()'));
      expect(abiBody, isNot(contains('Process.is64Bit()')));
      final start = source.indexOf('private fun ensureStarted');
      final supported = source.indexOf('LIB_HASHES.containsKey', start);
      final installed = source.indexOf('if (!installed(context))', start);
      expect(supported, greaterThanOrEqualTo(0));
      expect(installed, greaterThan(supported));
    });

    test('passes the message bridge port to cat_host.js', () {
      final source = runtime.readAsStringSync();
      expect(source, contains('"setMessageBridge"'));
      expect(source, contains('val port = call.argument<Int>("port")'));
      expect(source, contains('token.isNotEmpty()'));
      final start = source.indexOf('private fun ensureStarted');
      final argv = source.indexOf('val argv = arrayOf(', start);
      final tail = source.substring(argv, source.indexOf('val rc = nativeStart', argv));
      // Android has no persistent stdin: passing the stdin watch flag makes
      // cat_host.js call process.exit(0) and kills the whole app.
      expect(tail, isNot(contains('"stdin"')));
      expect(tail, contains('"none"'));
      expect(tail, contains(r'"$messagePort"'));
      final host = File('android/app/src/main/assets/cat_host.js').readAsStringSync();
      expect(host, contains('const [controlPort, token, tmpDir, watch, messagePort]'));
      expect(host, contains("if (watch === 'stdin')"));
      expect(host, contains('messagePort: Number(messagePort) || 0'));
    });

    for (final entry in libs.entries) {
      test('bundles a real ${entry.key} libc++_shared.so', () {
        final file = File(
          'android/app/src/main/jniLibs/${entry.key}/libc++_shared.so',
        );
        expect(file.existsSync(), isTrue, reason: 'libnode needs this at runtime');
        final bytes = file.readAsBytesSync();
        expect(bytes.length, greaterThan(100 * 1024));
        expect(bytes.sublist(0, 4), [0x7f, 0x45, 0x4c, 0x46]); // \x7fELF
        expect(bytes[4], entry.value, reason: 'wrong ELF class for ${entry.key}');
        final machine = ByteData.sublistView(bytes, 18, 20).getUint16(0, Endian.little);
        expect(
          machine,
          entry.key == 'arm64-v8a' ? 183 : 40, // EM_AARCH64 / EM_ARM
          reason: 'wrong architecture for ${entry.key}',
        );
      });
    }
  });

  group('Android Node project runner', () {
    final runner = File('android/app/src/main/jni/node_project_runner.c');

    test('clears host-only env vars before starting Node', () {
      // child_process.fork() re-execs /proc/self/exe (= libnode_runner.so)
      // with the inherited environment. Leaving LCB_OWNER_PID/LCB_PID_FILE
      // set makes each project-spawned child fail the top-level owner guard
      // with exit code 137 and loop forever.
      final source = runner.readAsStringSync();
      final ownerCheck = source.indexOf('LCB_OWNER_PID');
      final unsetOwner = source.indexOf('unsetenv("LCB_OWNER_PID")');
      final unsetPidFile = source.indexOf('unsetenv("LCB_PID_FILE")');
      final start = source.indexOf('return start(argc, argv);');
      expect(ownerCheck, greaterThanOrEqualTo(0));
      expect(unsetOwner, greaterThan(ownerCheck));
      expect(unsetPidFile, greaterThan(ownerCheck));
      expect(unsetOwner, lessThan(start));
      expect(unsetPidFile, lessThan(start));
      // Runtime library paths must survive for child processes.
      expect(source, contains('getenv("LCB_NODE_LIBRARY")'));
      expect(source, isNot(contains('unsetenv("LCB_NODE_LIBRARY")')));
    });

    test('spawns from a persistent thread, not a timed-out cached pool', () {
      // PR_SET_PDEATHSIG fires on parent-thread exit; a cached pool retires
      // idle threads after 60s and SIGKILLs the project with exit code 137.
      final host = File(
        'android/app/src/main/kotlin/app/laicuiba/NodeProjectRuntime.kt',
      ).readAsStringSync();
      expect(host, contains('Executors.newSingleThreadExecutor'));
      expect(host, contains('spawner.execute {'));
      final start = host.indexOf('private fun start(');
      final respond = host.indexOf('spawner.execute {');
      expect(start, greaterThan(respond));
    });
  });
}
