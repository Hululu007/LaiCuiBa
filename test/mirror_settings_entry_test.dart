// 设置页「版本更新」子页里的 GitHub 下载镜像入口：行必须显示当前选择，
// 点开弹窗确认后写回设置，并且同一份设置能在重启后读回。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/app_info.dart';
import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/github_mirrors.dart';
import 'package:lai_cui_ba/services/mirror_probe.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/mirror_settings_dialog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GitHubMirrors.resetForTest();
    MirrorProbe.resetForTest();
  });

  tearDown(() {
    GitHubMirrors.resetForTest();
    MirrorProbe.resetForTest();
  });

  testWidgets('镜像入口可打开弹窗并写回设置', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 预置一次“测速”结果，打开弹窗时直接用缓存，不发真实网络请求。
    await MirrorProbe.measure(
      probe: (prefix) async => MirrorProbeResult(
        prefix: prefix,
        latencyMs: 100,
        speedBytesPerSecond: prefix.contains('v4') ? 400 * 1024 : 100 * 1024,
      ),
    );

    final store = await AppStore.load();
    await store.updateSettings(store.settings.copyWith(autoCheckUpdate: false));
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining(LcbAppInfo.version),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(LcbAppInfo.version));
    await tester.pumpAndSettle();

    expect(find.text('GitHub 下载镜像'), findsOneWidget);
    // 入口行只显示状态，具体镜像留在弹窗里；标题单行不换行。
    expect(find.text('自动'), findsOneWidget);
    expect(tester.widget<Text>(find.text('GitHub 下载镜像')).maxLines, 1);

    await tester.ensureVisible(find.text('GitHub 下载镜像'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GitHub 下载镜像'));
    await tester.pumpAndSettle();

    expect(find.byKey(GitHubMirrorDialog.shellKey), findsOneWidget);
    await tester.tap(
      find.byKey(GitHubMirrorDialog.presetKey('https://v6.gh-proxy.org/')),
    );
    await tester.pump();
    await tester.tap(find.byKey(GitHubMirrorDialog.confirmKey));
    await tester.pumpAndSettle();

    expect(store.settings.githubMirror, 'https://v6.gh-proxy.org/');
    expect(GitHubMirrors.effectivePrefix, 'https://v6.gh-proxy.org/');
    expect(find.text('自定义'), findsOneWidget);
    expect(find.text('v6.gh-proxy.org'), findsNothing);

    final reloaded = await AppStore.load();
    expect(reloaded.settings.githubMirror, 'https://v6.gh-proxy.org/');
  });

  testWidgets('设置搜索能搜到 GitHub 下载镜像并跳到版本更新页', (tester) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    await store.updateSettings(store.settings.copyWith(autoCheckUpdate: false));
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-search-trigger')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('settings-search-field')),
      '镜像',
    );
    await tester.pumpAndSettle();

    final result = find.byKey(
      const ValueKey('settings-search-result-GitHub 下载镜像'),
    );
    expect(result, findsOneWidget);

    await tester.tap(result);
    await tester.pumpAndSettle();

    // 落在版本更新页，并显示新副标题说明影响范围。
    expect(find.text('GitHub 下载镜像'), findsOneWidget);
    expect(find.text('更新、配置抓取与运行时下载共用'), findsOneWidget);
  });
}
