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
}
