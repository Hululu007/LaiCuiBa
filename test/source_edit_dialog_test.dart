import 'dart:async' show Completer;
import 'dart:ui' show Size;

import 'package:flutter/cupertino.dart'
    show CupertinoActivityIndicator, CupertinoSwitch;
import 'package:flutter/material.dart'
    show
        Builder,
        Center,
        Icons,
        MaterialApp,
        Row,
        Scaffold,
        Text,
        TextButton,
        TextField;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/models/models.dart';
import 'package:lai_cui_ba/services/site_probe.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/ui/widgets/choice_dialog.dart'
    show LcbChoiceDialog;
import 'package:lai_cui_ba/ui/widgets/source_dialogs.dart';

/// 编辑资源弹框：改名称/地址要保存，但绝不能把下面站点开关的结果覆盖回去。
/// 站点开关是直接写进 store 的，保存若从弹框打开时的旧快照 copyWith，就会把
/// 刚关掉的 Emby / Alist 重新打开——这正是本测试要钉住的行为。
void main() {
  Future<AppStore> storeWithSource() async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    await store.addSource(
      const SourceInfo(
        id: 'edit-sites',
        type: 'tvbox',
        name: '豆儿猫源',
        url: 'https://example.com/config.js',
        homeSite: 'emby',
        sites: [
          SiteInfo(key: 'emby', name: 'Emby', api: 'emby', enabled: true),
          SiteInfo(key: 'alist', name: 'Alist', api: 'alist', enabled: true),
        ],
      ),
    );
    return store;
  }

  testWidgets('closing a site then saving keeps it disabled', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await storeWithSource();
    final source = store.sources.firstWhere((s) => s.id == 'edit-sites');

    await tester.pumpWidget(
      StoreScope(
        store: store,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showEditSourceDialog(context, source),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // 平台列表默认展开，直接按行关掉 Emby（不用 switch index：解析出来的源
    // 平台数可能比这里塞的两条多）。
    expect(find.text('搜索平台'), findsOneWidget);
    final embySwitch = find.descendant(
      of: find.ancestor(
        of: find.text('Emby'),
        matching: find.byType(Row),
      ),
      matching: find.byType(CupertinoSwitch),
    );
    expect(embySwitch, findsOneWidget);
    await tester.tap(embySwitch);
    await tester.pumpAndSettle();

    // Also rename the source so we prove name/url still save on the same path.
    final nameField = find.byWidgetPredicate(
      (w) => w is TextField && w.controller?.text == '豆儿猫源',
    );
    await tester.enterText(nameField, '改名后的源');
    await tester.pumpAndSettle();

    // The sheet now has the 1.1.9 fixed height, so the expanded site list
    // pushes 保存 below the scroll fold, exactly like the original sheet.
    await tester.ensureVisible(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = store.sources.firstWhere((s) => s.id == 'edit-sites');
    expect(saved.name, '改名后的源');
    expect(
      saved.sites.firstWhere((s) => s.key == 'emby').enabled,
      isFalse,
      reason: '保存不能把刚关掉的 Emby 重新打开',
    );
    expect(
      saved.sites.firstWhere((s) => s.key == 'alist').enabled,
      isTrue,
    );
  });

  Future<void> openEdit(WidgetTester tester, AppStore store) async {
    final source = store.sources.firstWhere((s) => s.id == 'edit-sites');
    await tester.pumpWidget(
      StoreScope(
        store: store,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => showEditSourceDialog(context, source),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Finder probeButtonOf(String siteName) => find.descendant(
    of: find.ancestor(
      of: find.text(siteName),
      matching: find.byType(Row),
    ),
    matching: find.text('检测'),
  );

  testWidgets('changing the address drops sites parsed from the old line',
      (tester) async {
    final store = await storeWithSource();
    await store.updateSource(
      store.sources.first.copyWith(
        checkedAt: 123456,
        latencyMs: 99,
        movieCount: 5,
        showCount: 3,
      ),
    );
    await openEdit(tester, store);

    final urlField = find.byWidgetPredicate(
      (w) => w is TextField &&
          w.controller?.text == 'https://example.com/config.js',
    );
    expect(urlField, findsOneWidget);
    await tester.enterText(urlField, 'https://example.com/new.json');
    await tester.pumpAndSettle();
    // 平台列表默认展开，保存按钮落在内容滚动区下方。
    await tester.ensureVisible(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = store.sources.firstWhere((s) => s.id == 'edit-sites');
    expect(saved.url, 'https://example.com/new.json');
    expect(saved.sites, isEmpty, reason: '换线后不能留着旧地址解析出的站点');
    expect(saved.homeSite, isEmpty);
    expect(saved.checkedAt, 0);
    expect(saved.latencyMs, 0);
    expect(saved.movieCount, 0);
    expect(saved.showCount, 0);
  });

  testWidgets('editing the name alone keeps the parsed sites', (tester) async {
    final store = await storeWithSource();
    await openEdit(tester, store);

    final nameField = find.byWidgetPredicate(
      (w) => w is TextField && w.controller?.text == '豆儿猫源',
    );
    await tester.enterText(nameField, '只是改名');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final saved = store.sources.firstWhere((s) => s.id == 'edit-sites');
    expect(saved.name, '只是改名');
    expect(saved.sites, hasLength(2));
    expect(saved.homeSite, 'emby');
  });

  testWidgets('edit dialog offers 一键检测 and one 检测 per site', (tester) async {
    final store = await storeWithSource();
    await openEdit(tester, store);

    expect(find.text('一键检测'), findsOneWidget);
    // 平台列表默认展开，无需再点摘要。
    expect(probeButtonOf('Emby'), findsOneWidget);
    expect(probeButtonOf('Alist'), findsOneWidget);
  });

  testWidgets('a dead site is switched off by its own 检测', (tester) async {
    final store = await storeWithSource();
    store.siteProbeStub = (source, site) async => site.key == 'emby'
        ? SiteProbeReport.failure('请求超时', latencyMs: 1200)
        : SiteProbeReport.success(latencyMs: 80, count: 3);
    await openEdit(tester, store);

    // 展开态上部内容超出滚动区，检测按钮要先滚进可视区再点。
    await tester.ensureVisible(probeButtonOf('Emby'));
    await tester.pumpAndSettle();
    await tester.tap(probeButtonOf('Emby'));
    await tester.pumpAndSettle();

    final saved = store.sources.firstWhere((s) => s.id == 'edit-sites');
    expect(
      saved.sites.firstWhere((s) => s.key == 'emby').enabled,
      isFalse,
      reason: '检测失败必须关掉这一行的开关',
    );
    expect(saved.sites.firstWhere((s) => s.key == 'alist').enabled, isTrue);
    expect(find.text('失效'), findsOneWidget);
  });

  testWidgets('一键检测 walks every site and only closes the dead ones',
      (tester) async {
    final store = await storeWithSource();
    store.siteProbeStub = (source, site) async => site.key == 'alist'
        ? SiteProbeReport.failure('没有返回分类')
        : SiteProbeReport.success(latencyMs: 60, count: 4);
    await openEdit(tester, store);

    await tester.tap(find.text('一键检测'));
    await tester.pumpAndSettle();

    final saved = store.sources.firstWhere((s) => s.id == 'edit-sites');
    expect(saved.sites.firstWhere((s) => s.key == 'emby').enabled, isTrue);
    expect(saved.sites.firstWhere((s) => s.key == 'alist').enabled, isFalse);
  });

  testWidgets('一键检测 shows a global overlay that blocks other edits',
      (tester) async {
    final store = await storeWithSource();
    final gate = Completer<SiteProbeReport>();
    store.siteProbeStub = (_, __) => gate.future;
    await openEdit(tester, store);

    await tester.tap(find.text('一键检测'));
    await tester.pump();

    expect(find.textContaining('正在检测'), findsOneWidget);
    // The overlay absorbs taps: 保存 must not close the dialog mid-run.
    // warnIfMissed: the overlay is supposed to eat this tap.
    await tester.tap(find.text('保存'), warnIfMissed: false);
    await tester.pump();
    expect(find.text('编辑资源'), findsOneWidget);

    gate.complete(SiteProbeReport.success(latencyMs: 12, count: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('正在检测'), findsNothing);
  });

  testWidgets('single-site loading keeps the other rows tappable',
      (tester) async {
    final store = await storeWithSource();
    final gate = Completer<SiteProbeReport>();
    store.siteProbeStub = (_, site) async => site.key == 'emby'
        ? gate.future
        : SiteProbeReport.success(latencyMs: 20, count: 1);
    await openEdit(tester, store);

    await tester.ensureVisible(probeButtonOf('Emby'));
    await tester.pumpAndSettle();
    await tester.tap(probeButtonOf('Emby'));
    await tester.pump();
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);

    // Emby is still in flight (its spinner animates forever, so no
    // pumpAndSettle here), but Alist's own button must answer.
    await tester.ensureVisible(probeButtonOf('Alist'));
    await tester.pump();
    await tester.tap(probeButtonOf('Alist'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('20ms'), findsOneWidget);

    gate.complete(SiteProbeReport.failure('请求超时'));
    await tester.pumpAndSettle();
    final saved = store.sources.firstWhere((s) => s.id == 'edit-sites');
    expect(saved.sites.firstWhere((s) => s.key == 'emby').enabled, isFalse);
  });

  testWidgets('导出 / 分享这个源 opens the 1.1.9 two-action sheet',
      (tester) async {
    final store = await storeWithSource();
    await openEdit(tester, store);

    expect(find.text('导出 / 分享这个源'), findsOneWidget);
    await tester.ensureVisible(find.text('导出 / 分享这个源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出 / 分享这个源'));
    await tester.pumpAndSettle();

    expect(find.text('导出「豆儿猫源」'), findsOneWidget);
    // 选项只留动作名：括号里的 .bcl 说明整段去掉。
    expect(find.text('保存资源包'), findsOneWidget);
    expect(find.text('复制地址'), findsOneWidget);
    // 复用通用白色选择框外壳：浅灰选项区 + 分隔线，但两行没有当前值勾选。
    expect(find.byKey(LcbChoiceDialog.shellKey), findsOneWidget);
    expect(find.byKey(LcbChoiceDialog.optionsKey), findsOneWidget);
    expect(find.byKey(LcbChoiceDialog.dividerKey(0)), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);
  });
}
