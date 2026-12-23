import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/github_mirrors.dart';
import 'package:lai_cui_ba/services/mirror_probe.dart';
import 'package:lai_cui_ba/ui/widgets/input_dialog.dart' show LcbInputDialog;
import 'package:lai_cui_ba/ui/widgets/mirror_settings_dialog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GitHubMirrors.resetForTest();
    MirrorProbe.resetForTest();
  });

  final sampleResults = <MirrorProbeResult>[
    const MirrorProbeResult(
      prefix: 'https://cdn.gh-proxy.org/',
      latencyMs: 200,
      speedBytesPerSecond: 300 * 1024,
    ),
    const MirrorProbeResult(
      prefix: 'https://v4.gh-proxy.org/',
      latencyMs: 444,
      speedBytesPerSecond: 175 * 1024,
    ),
    MirrorProbeResult.unavailable('https://v6.gh-proxy.org/', '超时'),
  ];

  Future<ValueNotifier<String?>> openDialog(
    WidgetTester tester, {
    required String current,
    required Future<List<MirrorProbeResult>> Function() measure,
  }) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final picked = ValueNotifier<String?>(null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                picked.value = await showGitHubMirrorDialog(
                  context: context,
                  current: current,
                  measure: measure,
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return picked;
  }

  testWidgets('测速后按速度排序并标出最快与不可用项', (tester) async {
    var calls = 0;
    final picked = await openDialog(
      tester,
      current: GitHubMirrors.auto,
      measure: () async {
        calls++;
        return sampleResults;
      },
    );
    expect(calls, 1, reason: '打开面板且无缓存时自动测速一次');
    expect(find.text('GitHub 下载镜像'), findsOneWidget);
    expect(find.text('当前生效：gh-proxy.org'), findsOneWidget);
    expect(find.text('当前最快：cdn.gh-proxy.org'), findsOneWidget);
    expect(find.text('最快'), findsOneWidget);
    expect(find.text('延迟 200 ms · 下载 300 KB/s'), findsOneWidget);
    expect(find.text('延迟 444 ms · 下载 175 KB/s'), findsOneWidget);
    expect(find.text('不可用'), findsOneWidget);

    // 默认选中自动，确定返回 auto。
    await tester.tap(find.byKey(GitHubMirrorDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(picked.value, GitHubMirrors.auto);
  });

  testWidgets('选择内置镜像并确定返回该前缀', (tester) async {
    final picked = await openDialog(
      tester,
      current: GitHubMirrors.auto,
      measure: () async => sampleResults,
    );
    await tester.tap(
      find.byKey(GitHubMirrorDialog.presetKey('https://v4.gh-proxy.org/')),
    );
    await tester.pump();
    await tester.ensureVisible(find.byKey(GitHubMirrorDialog.confirmKey));
    await tester.tap(find.byKey(GitHubMirrorDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(picked.value, 'https://v4.gh-proxy.org/');
  });

  testWidgets('刷新测速会重新调用测速', (tester) async {
    var calls = 0;
    await openDialog(
      tester,
      current: GitHubMirrors.auto,
      measure: () async {
        calls++;
        return sampleResults;
      },
    );
    expect(calls, 1);
    await tester.tap(find.byKey(GitHubMirrorDialog.refreshKey));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('自定义前缀经过规范化后选中并返回', (tester) async {
    final picked = await openDialog(
      tester,
      current: GitHubMirrors.auto,
      measure: () async => sampleResults,
    );
    await tester.ensureVisible(find.byKey(GitHubMirrorDialog.customKey));
    await tester.tap(find.byKey(GitHubMirrorDialog.customKey));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('lcb_input_dialog_text_field')),
      'my-mirror.example.com',
    );
    await tester.tap(find.byKey(LcbInputDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(find.text('https://my-mirror.example.com/'), findsOneWidget);

    await tester.tap(find.byKey(GitHubMirrorDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(picked.value, 'https://my-mirror.example.com/');
  });

  testWidgets('非法的自定义前缀提示错误且不改变选择', (tester) async {
    final picked = await openDialog(
      tester,
      current: GitHubMirrors.auto,
      measure: () async => sampleResults,
    );
    await tester.ensureVisible(find.byKey(GitHubMirrorDialog.customKey));
    await tester.tap(find.byKey(GitHubMirrorDialog.customKey));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('lcb_input_dialog_text_field')),
      'ftp://bad.example/',
    );
    await tester.tap(find.byKey(LcbInputDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(find.text('格式不正确，示例：https://gh-proxy.org/'), findsOneWidget);

    await tester.tap(find.byKey(GitHubMirrorDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(picked.value, GitHubMirrors.auto);
  });

  testWidgets('已存在的自定义前缀打开时预填并选中', (tester) async {
    final picked = await openDialog(
      tester,
      current: 'https://my-mirror.example.com/',
      measure: () async => sampleResults,
    );
    expect(find.text('https://my-mirror.example.com/'), findsOneWidget);
    await tester.tap(find.byKey(GitHubMirrorDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(picked.value, 'https://my-mirror.example.com/');
  });

  testWidgets('取消返回 null', (tester) async {
    final picked = await openDialog(
      tester,
      current: GitHubMirrors.auto,
      measure: () async => sampleResults,
    );
    await tester.tap(find.byKey(GitHubMirrorDialog.cancelKey));
    await tester.pumpAndSettle();
    expect(picked.value, isNull);
  });
}
