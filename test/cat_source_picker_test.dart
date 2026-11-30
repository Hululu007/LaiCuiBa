import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/ui/widgets/cat_source_picker.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

Future<BuildContext> _hostContext(WidgetTester tester) async {
  await tester.pumpWidget(
    _wrap(const SizedBox.expand(key: ValueKey('host'))),
  );
  return tester.element(find.byKey(const ValueKey('host')));
}

void main() {
  testWidgets('选源弹窗使用原版文案并列出猫源', (tester) async {
    final context = await _hostContext(tester);
    final sources = <SourceInfo>[
      const SourceInfo(
        id: 'douer',
        type: 'js',
        name: '豆儿猫源',
        url: 'https://example.com/douer/index.js.md5',
      ),
      const SourceInfo(
        id: 'other',
        type: 'js',
        name: '另一个猫源',
        url: 'https://example.com/other/index.js.md5',
      ),
    ];

    final pickFuture = showCatSourcePicker(context, sources: sources);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('猫源配置与网盘登录'), findsOneWidget);
    expect(
      find.text('选择猫源，在浏览器中登录网盘或调整站点配置。登录由源自行保存。'),
      findsOneWidget,
    );
    expect(find.text('豆儿猫源'), findsOneWidget);
    expect(find.text('另一个猫源'), findsOneWidget);

    await tester.tap(find.text('豆儿猫源'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final pick = await pickFuture;

    expect(pick.source?.id, 'douer');
    expect(pick.manageRuntime, isFalse);
  });

  testWidgets('没有猫源时给诚实空态，不摆空列表', (tester) async {
    final context = await _hostContext(tester);

    final pickFuture = showCatSourcePicker(context, sources: const []);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(
      find.text('当前没有可配置的猫源；请先添加一个猫源订阅，再打开它的配置网页。'),
      findsOneWidget,
    );
    expect(find.byTooltip('关闭'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    final pick = await pickFuture;
    expect(pick.source, isNull);
  });

  testWidgets('runtime entry is returned separately, not as a source', (
    tester,
  ) async {
    final context = await _hostContext(tester);
    var managed = 0;

    final pickFuture = showCatSourcePicker(
      context,
      sources: const [],
      onManageRuntime: () => managed++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(find.text('Node 运行时状态'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final pick = await pickFuture;

    expect(pick.source, isNull);
    expect(pick.manageRuntime, isTrue);
    expect(managed, 1);
  });
}
