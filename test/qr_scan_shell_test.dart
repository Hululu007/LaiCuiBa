import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/widgets/qr_scan_shell.dart';

void main() {
  testWidgets('扫码通用外壳复用标题、预览与底部说明', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var backCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: LcbQrScanShell(
          title: '扫描同步码',
          onBack: () => backCount++,
          preview: const ColoredBox(
            key: Key('scan_preview'),
            color: Colors.black,
          ),
          bottom: const Text('底部说明内容', key: Key('scan_bottom')),
        ),
      ),
    );

    expect(find.text('扫描同步码'), findsOneWidget);
    final title = tester.widget<Text>(find.byKey(const Key('qr_scan_title')));
    expect(title.style?.fontSize, 18);
    expect(title.style?.fontWeight, FontWeight.w700);
    expect(find.byKey(const Key('scan_bottom')), findsOneWidget);
    expect(find.text('底部说明内容'), findsOneWidget);

    // 预览区左右各留 18，底部说明在预览下方。
    final preview = tester.getRect(find.byKey(const Key('scan_preview')));
    expect(preview.left, 18);
    expect(preview.right, 342);
    expect(
      tester.getRect(find.byKey(const Key('scan_bottom'))).top,
      greaterThan(preview.bottom),
    );

    await tester.tap(find.byKey(const Key('qr_scan_back')));
    expect(backCount, 1);
  });
}
