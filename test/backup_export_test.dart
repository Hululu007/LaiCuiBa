import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/backup_export.dart';
import 'package:lai_cui_ba/services/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.laicuiba/backup_export');
  const saveChannel = MethodChannel('plugins.flutter.io/file_selector');
  late TestDefaultBinaryMessenger messenger;

  MethodChannel? previousChannel;
  bool? previousForceAndroid;

  setUp(() {
    messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    previousChannel = BackupExport.channelOverride;
    previousForceAndroid = BackupExport.forceAndroid;
    BackupExport.forceAndroid = true;
    BackupExport.channelOverride = channel;
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(saveChannel, null);
    BackupExport.channelOverride = previousChannel;
    BackupExport.forceAndroid = previousForceAndroid;
  });

  Future<AppStore> freshStore() async {
    SharedPreferences.setMockInitialValues({});
    return AppStore.load();
  }

  test('Android export sends the JSON bundle to the SAF channel', () async {
    final store = await freshStore();
    MethodCall? captured;
    messenger.setMockMethodCallHandler(channel, (call) async {
      captured = call;
      return <String, Object?>{
        'name': 'demo-backup.json',
        'uri': 'content://demo/document',
        'bytes': 2048,
      };
    });

    final result = await BackupExport.save(store);

    expect(captured, isNotNull);
    expect(captured!.method, 'saveBytes');
    final args = captured!.arguments as Map<dynamic, dynamic>;
    expect(args['fileName'], matches(r'^lcb-\d{8}-\d{6}\.json$'));
    final bytes = args['bytes'] as Uint8List;
    final bundle = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    expect(bundle['app'], 'LaiCuiBa');
    expect(bundle['exportedAt'], isA<String>());
    expect(result, isNotNull);
    expect(result!.name, 'demo-backup.json');
    expect(result.sizeLabel, '2.0 KB');
    expect(result.location, isEmpty);
    expect(result.message, '已导出 demo-backup.json（2.0 KB）');
    expect(result.message, isNot(contains('content://')));
  });

  test('Android export returns null when the user cancels', () async {
    final store = await freshStore();
    messenger.setMockMethodCallHandler(channel, (call) async => null);

    expect(await BackupExport.save(store), isNull);
  });

  test('Android channel errors propagate so the page can show them', () async {
    final store = await freshStore();
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'NO_PICKER',
        message: 'No system document picker',
      );
    });

    await expectLater(
      BackupExport.save(store),
      throwsA(isA<PlatformException>()),
    );
  });

  test('desktop export keeps using the save dialog and reports the path', () async {
    BackupExport.forceAndroid = false;
    final scratch = Directory.systemTemp.createTempSync('lcb_export_test_');
    addTearDown(() {
      try {
        scratch.deleteSync(recursive: true);
      } on FileSystemException {
        // ignore
      }
    });
    final chosen = '${scratch.path}${Platform.pathSeparator}chosen.json';
    messenger.setMockMethodCallHandler(
      saveChannel,
      (call) async => call.method == 'getSavePath' ? chosen : null,
    );

    final store = await freshStore();
    final result = await BackupExport.save(store);

    expect(result, isNotNull);
    expect(result!.location, chosen);
    expect(result.name, 'chosen.json');
    expect(File(chosen).existsSync(), isTrue);
    expect(
      result.message,
      '已导出 chosen.json（${result.sizeLabel}）\n$chosen',
    );
  });

  test('desktop export returns null when the save dialog is cancelled', () async {
    BackupExport.forceAndroid = false;
    messenger.setMockMethodCallHandler(saveChannel, (call) async => null);

    final store = await freshStore();
    expect(await BackupExport.save(store), isNull);
  });

  test('describeError turns native codes into readable text', () {
    expect(
      BackupExport.describeError(
        PlatformException(code: 'NO_PICKER', message: 'No system document picker'),
      ),
      '没有可用的系统文件选择器',
    );
    expect(
      BackupExport.describeError(
        PlatformException(code: 'WRITE_FAILED', message: 'disk full'),
      ),
      '写入所选文件失败',
    );
    expect(
      BackupExport.describeError(PlatformException(code: 'BUSY')),
      '已有导出正在进行',
    );
    expect(
      BackupExport.describeError(
        PlatformException(code: 'OTHER', message: 'provider gone'),
      ),
      'provider gone',
    );
    expect(
      BackupExport.describeError(const FormatException('bad bundle')),
      isA<String>(),
    );
  });

  testWidgets('a failed Android export shows an inline error instead of nothing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'NO_PICKER',
        message: 'No system document picker',
      );
    });

    final store = await freshStore();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('数据与存储'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('数据与存储'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('备份与恢复'));
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      await tester.tap(find.text('导出备份'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();

    expect(find.textContaining('备份失败：没有可用的系统文件选择器'), findsOneWidget);
    expect(find.text('导出备份'), findsOneWidget);
  });
}
