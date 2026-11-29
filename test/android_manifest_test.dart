import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Android release manifest', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml');

    test('exists', () {
      expect(manifest.existsSync(), isTrue);
    });

    test('declares INTERNET so a release APK can reach any source', () {
      // debug/ and profile/ declare this for hot reload, but a release APK is
      // built from main/ only. Missing it makes every HTTP call fail with
      // "No address associated with hostname", which reads like a dead mirror.
      final xml = manifest.readAsStringSync();
      expect(
        xml.contains('<uses-permission android:name="android.permission.INTERNET"/>'),
        isTrue,
        reason: 'release APK needs INTERNET for sources, Node downloads and playback',
      );
    });
  });
}
