import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/app_info.dart' show LcbAppInfo;
import 'package:lai_cui_ba/core/platform_info.dart'
    show debugMobilePlatformOverride, debugPlatformOverride, LcbPlatform;
import 'package:lai_cui_ba/core/store_scope.dart';
import 'package:lai_cui_ba/core/theme.dart' show LcbColors, LcbMetrics;
import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/player_button_layout.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/tv_lan_control_session.dart'
    show TvLanControlSession, TvLanDevice;
import 'package:lai_cui_ba/services/tv_lan_host.dart' show TvLanHost;
import 'package:lai_cui_ba/services/tv_lan_input_session.dart'
    show TvLanInputSession;
import 'package:lai_cui_ba/services/tv_lan_input_settings.dart'
    show TvLanInputSettings;
import 'package:lai_cui_ba/services/tv_lan_pairing.dart'
    show
        TvLanAction,
        TvLanActionType,
        TvLanClient,
        TvLanMode,
        TvLanPairingServer;
import 'package:lai_cui_ba/services/tvbox_host.dart'
    show TvBoxHost, TvBoxPhase, TvBoxStatus;
import 'package:lai_cui_ba/services/ui_locale.dart';
import 'package:lai_cui_ba/ui/pages/settings_page.dart'
    show
        aiTranslationDialogCloseKey,
        aiTranslationDialogConfirmKey,
        aiTranslationDialogShellKey,
        widgetAddressDialogCloseKey,
        widgetAddressDialogShellKey;
import 'package:lai_cui_ba/ui/widgets/choice_dialog.dart' show LcbChoiceDialog;
import 'package:lai_cui_ba/ui/widgets/input_dialog.dart' show LcbInputDialog;
import 'package:lai_cui_ba/ui/widgets/input_number_dialog.dart'
    show LcbNumberInputDialog;
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart'
    show LcbDialogShell;
import 'package:qr_flutter/qr_flutter.dart' show QrImageView;

import 'package:lai_cui_ba/ui/widgets/qr_scanner_page.dart'
    show LcbQrScanResult, debugQrScanOverride;
import 'package:lai_cui_ba/ui/widgets/subtitle_sites_settings.dart'
    show
        subtitleSiteDialogCloseKey,
        subtitleSiteDialogConfirmKey,
        subtitleSiteDialogShellKey;

Future<void> _pumpApp(
  WidgetTester tester, {
  double height = 1040,
  double width = 1920,
  Map<String, Object> prefs = const {},
}) async {
  // 每个用例都从默认简体中文起步，避免前一个用例切到英文污染界面文案。
  UiLocale.debugReset();
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  SharedPreferences.setMockInitialValues(prefs);
  final store = await AppStore.load();
  await tester.pumpWidget(LcbApp(store: store));
  await tester.pump(const Duration(milliseconds: 900));
}

Future<void> _openPlayback(WidgetTester tester) async {
  await tester.tap(find.text('设置').first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('播放'));
  await tester.pumpAndSettle();
}

Future<void> _openWebPage(
  WidgetTester tester, {
  double width = 393,
  double height = 873,
}) async {
  await _pumpApp(tester, width: width, height: height);
  await tester.tap(find.text('设置').first);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('TV友好功能'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('TV友好功能'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('网页端'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('网页端'));
  await tester.pumpAndSettle();
}

int _switchCount(WidgetTester tester) => find
    .byWidgetPredicate((widget) => widget is AnimatedAlign)
    .evaluate()
    .length;

void main() {
  // 「第三方环境插件配置」的文案取决于本机是否装过插件：开发机装过就会显示
  // 「已安装」，整套 1.1.9 文案断言随之失败。把探测结果钉死在未安装，让这个
  // 文件不依赖测试机的磁盘状态。
  setUp(() {
    TvBoxHost.debugProbedStatus = const TvBoxStatus(
      phase: TvBoxPhase.notInstalled,
    );
  });
  tearDown(() => TvBoxHost.debugProbedStatus = null);

  testWidgets('外观 → 语言 弹框的选项行按 1.1.9 半粗体', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('语言'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('语言'));
    await tester.pumpAndSettle();

    expect(find.byKey(LcbChoiceDialog.shellKey), findsOneWidget);
    for (final label in UiLocale.options.map((o) => o.label)) {
      final row = tester.widget<Text>(
        find.descendant(
          of: find.byKey(LcbChoiceDialog.optionsKey),
          matching: find.text(label),
        ),
      );
      expect(
        row.style?.fontWeight,
        FontWeight.w600,
        reason: '语言选项 $label 必须半粗体',
      );
    }
  });

  testWidgets('设置子页再点侧栏「设置」回根列表，不只回标题', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(find.text('轮椅加载动画'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();

    expect(find.text('通用'), findsOneWidget);
    expect(find.text('外观'), findsOneWidget);
    expect(find.text('轮椅加载动画'), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
  });

  testWidgets('播放 → 字幕 → 字幕网站三级可达，逐级返回不跳级', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);

    // 入口行被 53a6acb 误删后，这两行在播放页完全消失。
    expect(find.text('字幕'), findsOneWidget);
    await tester.ensureVisible(find.text('字幕'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕'));
    await tester.pumpAndSettle();

    expect(find.text('默认字幕'), findsOneWidget);
    await tester.ensureVisible(find.text('字幕网站'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕网站'));
    await tester.pumpAndSettle();

    expect(find.text('添加字幕网站'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('默认字幕'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('默认倍速'), findsOneWidget);
  });

  testWidgets('播放 → 字幕 → AI 翻译弹框复用共享外壳，保存写回真实配置', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    await tester.ensureVisible(find.text('字幕'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('AI 翻译'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AI 翻译'));
    await tester.pumpAndSettle();

    expect(find.byKey(aiTranslationDialogShellKey), findsOneWidget);
    expect(find.byKey(aiTranslationDialogCloseKey), findsOneWidget);
    expect(find.byKey(aiTranslationDialogConfirmKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(aiTranslationDialogShellKey),
        matching: find.text('取消'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byKey(aiTranslationDialogShellKey),
        matching: find.byType(TextField),
      ),
      findsNWidgets(4),
    );

    final keyField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          (widget.decoration?.labelText ?? '').contains('API Key'),
    );
    await tester.enterText(keyField, 'translation-key');
    await tester.tap(find.byKey(aiTranslationDialogConfirmKey));
    await tester.pumpAndSettle();

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.aiApiKey, 'translation-key');
    expect(find.byKey(aiTranslationDialogShellKey), findsNothing);
  });

  testWidgets('字幕网站 → 添加字幕网站弹框复用共享外壳，保存写入真实配置', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    await tester.ensureVisible(find.text('字幕'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('字幕网站'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字幕网站'));
    await tester.pumpAndSettle();

    expect(find.text('添加字幕网站'), findsOneWidget);
    await tester.tap(find.text('添加字幕网站'));
    await tester.pumpAndSettle();

    expect(find.byKey(subtitleSiteDialogShellKey), findsOneWidget);
    expect(find.byKey(subtitleSiteDialogCloseKey), findsOneWidget);
    expect(find.byKey(subtitleSiteDialogConfirmKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(subtitleSiteDialogShellKey),
        matching: find.text('取消'),
      ),
      findsNothing,
    );
    final nameField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '名称',
    );
    final urlField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.labelText == '搜索地址',
    );
    await tester.enterText(nameField, '测试站');
    await tester.enterText(urlField, 'https://example.com/api?q={query}');
    await tester.tap(find.byKey(subtitleSiteDialogConfirmKey));
    await tester.pumpAndSettle();

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.subtitleSites.any((e) => e['name'] == '测试站'), isTrue);
    expect(find.byKey(subtitleSiteDialogShellKey), findsNothing);
  });

  testWidgets('数据与存储 → 下载管理说明可达，逐级返回', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    // 1.1.9 aligns the 账号与服务 group with one more row (第三方环境插件配置),
    // so 数据与存储 now sits below the first screen; scroll before tapping.
    await tester.ensureVisible(find.text('数据与存储'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('数据与存储'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('下载管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('下载管理'));
    await tester.pumpAndSettle();

    expect(find.text('还没有下载'), findsOneWidget);
    expect(find.textContaining('逐集复制播放地址'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('清除图片缓存'), findsOneWidget);
  });

  testWidgets('账号管理 → TMDB 子页保存真实 Key，回列表显示已配置', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号管理'));
    await tester.pumpAndSettle();

    expect(find.text('资料与网络'), findsOneWidget);
    expect(find.text('影视服务'), findsOneWidget);
    expect(find.text('未配置'), findsOneWidget);

    await tester.tap(find.text('TMDB'));
    await tester.pumpAndSettle();

    expect(find.text('TMDB 接口地址'), findsOneWidget);
    expect(find.text('API 代理地址（可选）'), findsOneWidget);
    expect(find.text('图片代理地址（可选）'), findsOneWidget);
    expect(find.text('详情元数据刮削'), findsOneWidget);
    expect(find.text('保存并测试'), findsOneWidget);

    final keyField = find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == 'API Key (v3)',
    );
    await tester.enterText(keyField, 'tmdb-key');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.tmdbApiKey, 'tmdb-key');
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('已配置'), findsOneWidget);
  });

  testWidgets('AI 大模型是完整设置子页，四组与五个弹框入口都在', (tester) async {
    await _pumpApp(tester, height: 2600);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('AI 大模型'));
    await tester.tap(find.text('AI 大模型'));
    await tester.pumpAndSettle();

    // 1.1.9 四个分组标题与全部设置项。
    expect(find.text('大模型'), findsOneWidget);
    expect(find.text('服务商'), findsOneWidget);
    expect(find.text('OpenAI'), findsOneWidget);
    expect(find.text('集名与标题净化'), findsOneWidget);
    expect(find.text('详情页集名净化'), findsOneWidget);
    expect(find.text('集名乱序自动整理'), findsOneWidget);
    expect(find.text('显示方式'), findsOneWidget);
    expect(find.text('保留资源大小'), findsOneWidget);
    expect(find.text('搜索结果标题净化'), findsOneWidget);
    expect(find.text('资源安全检测'), findsOneWidget);
    expect(find.text('检测 Py 源安全性'), findsOneWidget);
    expect(find.text('字幕翻译'), findsOneWidget);
    expect(find.text('原文语言'), findsOneWidget);
    expect(find.text('翻译成'), findsOneWidget);
    expect(find.text('双语显示'), findsOneWidget);
    expect(find.text('清除 AI 整理缓存'), findsOneWidget);

    // 接口地址 / Key / 模型三个输入框 + 选模型 + 两个按钮。
    expect(find.byType(TextField), findsNWidgets(3));
    expect(find.text('选模型'), findsOneWidget);
    expect(find.text('保存'), findsOneWidget);
    expect(find.text('保存并测试'), findsOneWidget);

    // 逐字说明，确认不是旧的单行占位。
    expect(find.textContaining('网盘资源常常把剧名乱来乱序审核'), findsOneWidget);
    expect(find.textContaining('代码没变不会重复检测'), findsOneWidget);
    expect(find.textContaining('费用按服务商的计价'), findsOneWidget);
  });

  testWidgets('弹幕开关并入播放设置；弹幕源直达且不重复', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);

    expect(find.text('屏蔽顶部弹幕'), findsOneWidget);
    expect(find.text('屏蔽底部弹幕'), findsOneWidget);
    expect(find.text('弹幕来源'), findsNothing);
    expect(find.text('显示弹幕'), findsNothing);

    await tester.ensureVisible(find.text('弹幕源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('弹幕源'));
    await tester.pumpAndSettle();

    expect(find.text('添加弹幕源'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('屏蔽顶部弹幕'), findsOneWidget);
  });

  testWidgets('关于页没有假子页：说明直接摊在标题下面', (tester) async {
    await _pumpApp(tester, height: 2000);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();

    expect(find.text('匿名启动统计'), findsOneWidget);
    expect(find.text('联系我们'), findsOneWidget);
    expect(find.text('启动时弹出通知'), findsNothing);
    expect(find.text('历史通知'), findsNothing);
    expect(find.text('本版未接入'), findsNothing);
    expect(_switchCount(tester), 0);

    expect(find.text('用户协议'), findsOneWidget);
    expect(find.text('最后更新：2026-12-04'), findsOneWidget);

    // 联系我们走真实加群链接（见 contact_us_test），不打开假子页。
    // 这里不点它，避免测试进程真的拉起浏览器。
    expect(
      find.text('QQ 群 ${LcbAppInfo.qqGroupNumber} · 点击加群，长按复制群号'),
      findsOneWidget,
    );
  });

  testWidgets('外观页只保留真实开关，假入口不再显示状态文字', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    expect(find.text('本版未接入'), findsNothing);
    // 四个真实开关：「轮椅加载动画」「自适应颜色」「液态玻璃」「隐藏状态栏」。
    expect(_switchCount(tester), 4);
  });

  testWidgets('外观页 11 项与 1.1.9 同序：模式/强调色弹框，背景/我的界面子页', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    for (final title in [
      '外观模式',
      '强调色',
      '自定义背景',
      '语言',
      '字体与字号',
      '轮椅加载动画',
      '自适应颜色',
      '液态玻璃',
      '我的界面',
      '电视模式',
      '隐藏状态栏',
    ]) {
      expect(find.text(title), findsOneWidget, reason: '外观页缺少 $title');
    }
    expect(find.text('自动'), findsOneWidget);
    expect(find.text('未设置'), findsOneWidget);
    expect(find.text('自动（非电视）'), findsOneWidget);
    expect(find.text('首页加载时显示轮椅动图，关掉改用普通转圈'), findsOneWidget);
    expect(find.text('首页配色跟随顶部推荐封面的主色'), findsOneWidget);
    expect(find.text('播放页底栏、浮层与悬浮按钮使用背景模糊'), findsOneWidget);
    expect(find.text('让首页封面延伸到屏幕顶端'), findsOneWidget);
    expect(_switchCount(tester), 4);

    // 外观模式 / 强调色在 1.1.9 是弹框，不是子页：点开验证弹框选项。
    await tester.tap(find.text('外观模式'));
    await tester.pumpAndSettle();
    for (final label in ['浅色', '深色', '自动']) {
      expect(find.text(label), findsWidgets, reason: '外观模式弹框缺少 $label');
    }
    expect(find.text('外观模式'), findsWidgets);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
    expect(find.text('浅色'), findsNothing, reason: '外观模式弹框已关闭');

    await tester.tap(find.text('强调色'));
    await tester.pumpAndSettle();
    expect(find.text('强调色'), findsWidgets);
    // 16 色 + 1 个带勾默认项；1.1.9 实测色点是 44×44 的圆点，8 列排布。
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.constraints ==
                const BoxConstraints.tightFor(width: 44, height: 44) &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).shape == BoxShape.circle,
      ),
      findsNWidgets(17),
    );
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();

    // 电视模式在 1.1.9 也是弹框：自动 / 开启 / 关闭，自动打勾。
    await tester.tap(find.text('电视模式'));
    await tester.pumpAndSettle();
    for (final label in ['自动', '开启', '关闭']) {
      expect(find.text(label), findsWidgets, reason: '电视模式弹框缺少 $label');
    }
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pumpAndSettle();
    expect(find.text('开启'), findsNothing, reason: '电视模式弹框已关闭');

    // 自定义背景 / 我的界面是真正的子页，内容按 1.1.9 形态落地。
    for (final (title, note) in [('自定义背景', '选一张图片垫在整个应用下面'), ('我的界面', '追剧')]) {
      await tester.ensureVisible(find.text(title));
      await tester.pumpAndSettle();
      await tester.tap(find.text(title));
      await tester.pumpAndSettle();
      expect(find.textContaining(note), findsOneWidget, reason: '$title 子页内容');
      await tester.tap(find.byIcon(Icons.arrow_back));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('自适应颜色是真开关，默认关闭，写入设置并持久化', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    expect(store.settings.adaptiveColor, isFalse, reason: '原版默认关闭');
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('自适应颜色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自适应颜色'));
    await tester.pumpAndSettle();

    expect(store.settings.adaptiveColor, isTrue);
    final reloaded = await AppStore.load();
    expect(reloaded.settings.adaptiveColor, isTrue, reason: '开关持久化');
  });

  testWidgets('轮椅加载动画是真开关，写入设置并持久化', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    expect(store.settings.wheelchairLoading, isTrue, reason: '原版默认开');
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('轮椅加载动画'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('轮椅加载动画'));
    await tester.pumpAndSettle();

    expect(store.settings.wheelchairLoading, isFalse);
    final reloaded = await AppStore.load();
    expect(reloaded.settings.wheelchairLoading, isFalse, reason: '开关持久化');
  });

  testWidgets('隐藏状态栏切换写入设置并通知系统 UI 模式', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    final applied = <bool>[];
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      LcbApp(store: store, statusBarApplier: (hide) async => applied.add(hide)),
    );
    await tester.pump(const Duration(milliseconds: 900));

    expect(applied, isEmpty);
    expect(statusBarModeFor(true), SystemUiMode.immersiveSticky);
    expect(statusBarModeFor(false), SystemUiMode.edgeToEdge);

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('隐藏状态栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐藏状态栏'));
    await tester.pumpAndSettle();

    expect(store.settings.hideStatusBar, isTrue);
    expect(applied, [true]);

    await tester.tap(find.text('隐藏状态栏'));
    await tester.pumpAndSettle();

    expect(store.settings.hideStatusBar, isFalse);
    expect(applied, [true, false]);
  });

  testWidgets('跳过片头片尾从「更多」恢复，开关写回全局设置', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;

    for (final label in ['跳过片头片尾', '片头时长', '片尾时长']) {
      await tester.ensureVisible(find.text(label));
      expect(find.text(label), findsOneWidget, reason: '更多分组缺少 $label');
    }
    // 这一行只能批量清除、不展示具体剧目，已从设置页隐藏。
    expect(find.text('本剧单独设置'), findsNothing);
    expect(store.settings.skipIntroOutro, isTrue);

    await tester.ensureVisible(find.text('跳过片头片尾'));
    await tester.tap(find.text('跳过片头片尾'));
    await tester.pumpAndSettle();

    expect(store.settings.skipIntroOutro, isFalse);
    expect(find.text('已关闭'), findsOneWidget);
  });

  testWidgets('跳过片头片尾关闭后，片头/片尾时长禁用并在重开后保留已设值', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;

    // 先设好片头 90 秒。
    await tester.ensureVisible(find.text('片头时长'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('片头时长'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(LcbNumberInputDialog.presetKey(2)));
    await tester.pump();
    await tester.tap(find.byKey(LcbNumberInputDialog.confirmKey));
    await tester.pumpAndSettle();
    expect(store.settings.introSkipMs, 90000);
    expect(find.text('90 秒'), findsOneWidget);

    // 关闭总开关：两行变「未启用」且去掉可点箭头，点击不再弹输入框。
    await tester.ensureVisible(
      find.byKey(const Key('lcb_row_skip_intro_outro')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过片头片尾'));
    await tester.pumpAndSettle();
    expect(store.settings.skipIntroOutro, isFalse);
    expect(find.text('未启用'), findsNWidgets(2));
    expect(find.text('需先开启「跳过片头片尾」'), findsNWidgets(2));
    expect(find.text('90 秒'), findsNothing);
    for (final key in ['lcb_row_skip_intro', 'lcb_row_skip_outro']) {
      expect(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byIcon(CupertinoIcons.chevron_forward),
        ),
        findsNothing,
        reason: '$key 禁用时不应显示可点箭头',
      );
    }
    await tester.ensureVisible(find.text('片头时长'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('片头时长'));
    await tester.pumpAndSettle();
    expect(find.byKey(LcbNumberInputDialog.fieldKey), findsNothing);
    expect(store.settings.introSkipMs, 90000);

    // 重新打开后恢复可设置，之前设的 90 秒仍在。
    await tester.ensureVisible(
      find.byKey(const Key('lcb_row_skip_intro_outro')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('跳过片头片尾'));
    await tester.pumpAndSettle();
    expect(store.settings.skipIntroOutro, isTrue);
    expect(find.text('未启用'), findsNothing);
    expect(find.text('90 秒'), findsOneWidget);
  });

  testWidgets('片头/片尾时长走通用数值弹框，预设保存回全局设置', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.introSkipMs, 0);

    await tester.ensureVisible(find.text('片头时长'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('片头时长'));
    await tester.pumpAndSettle();

    expect(find.byKey(LcbNumberInputDialog.fieldKey), findsOneWidget);
    expect(find.byKey(LcbInputDialog.inputKey), findsNothing);
    expect(find.text('秒'), findsOneWidget);

    // presetKey(2) = 90 秒。
    await tester.tap(find.byKey(LcbNumberInputDialog.presetKey(2)));
    await tester.pump();
    await tester.tap(find.byKey(LcbNumberInputDialog.confirmKey));
    await tester.pumpAndSettle();

    expect(store.settings.introSkipMs, 90000);
    expect(find.text('片头已设为 90 秒'), findsOneWidget);
  });

  testWidgets('播放页四项假开关不再显示状态值', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);

    expect(find.text('本版未接入'), findsNothing);
    expect(find.text('播放失败自动切换内核'), findsOneWidget);
    // 1.1.9 无明文、无实现的两个不可用占位已从「更多」删除。
    expect(find.text('直播切换样式'), findsNothing);
    expect(find.text('韩国版视频布局'), findsNothing);
    expect(find.text('后台播放'), findsOneWidget);
  });

  testWidgets('外观 → 语言弹窗：七种界面语言可选并持久化', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('语言'));
    await tester.pumpAndSettle();
    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.uiLanguage, 'zh');
    expect(store.settings.language, 'zh');

    await tester.tap(find.text('语言'));
    await tester.pumpAndSettle();

    // 标题照原版 Language / 语言；七个选项是界面语言，不是资料语言。
    expect(find.text('Language / 语言'), findsOneWidget);
    // 原版 crop_language_full.png 量的就是标准 558 单选弹框：白卡圆角16、
    // 右上28灰圆关闭、浅灰选项组、紫色勾选。直接走共享组件，不再自拼变体。
    final shell = find.byKey(LcbChoiceDialog.shellKey);
    final dialog = find.byKey(LcbChoiceDialog.optionsKey);
    expect(shell, findsOneWidget);
    expect(tester.getSize(shell).width, 558);
    expect(find.byKey(LcbChoiceDialog.closeKey), findsOneWidget);
    expect(
      tester.getSize(find.byKey(LcbChoiceDialog.closeKey)),
      const Size(28, 28),
    );
    expect(dialog, findsOneWidget);
    final optionsBox =
        tester.widget<Container>(dialog).decoration as BoxDecoration;
    expect(optionsBox.color, const Color(0xFFF6F6F8));
    expect(optionsBox.borderRadius, BorderRadius.circular(16));
    expect(
      find.descendant(
        of: dialog,
        matching: find.byWidgetPredicate(
          (w) => w is Icon && w.color == const Color(0xFF9186C2),
        ),
      ),
      findsOneWidget,
    );
    for (final label in [
      '简体中文',
      '繁體中文',
      'English',
      '日本語',
      'Español',
      'Italiano',
      'Русский',
    ]) {
      expect(
        find.descendant(of: dialog, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(of: dialog, matching: find.text('简体中文（中国大陆）')),
      findsNothing,
    );
    expect(find.text('简体中文（中国大陆）'), findsNothing);
    expect(find.text('跟随系统'), findsNothing);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    expect(store.settings.uiLanguage, 'en');
    // 界面语言与资料语言互不干扰。
    expect(store.settings.language, 'zh');
  });

  testWidgets('账号管理 → 资料语言 / 地区：取资料语言仍可切繁体', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('账号管理'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TMDB'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('资料语言 / 地区'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('资料语言 / 地区'));
    await tester.pumpAndSettle();

    expect(find.textContaining('搜索匹配仍按简体中文'), findsOneWidget);

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.language, 'zh');

    await tester.tap(find.text('资料语言'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('繁体中文'));
    await tester.pumpAndSettle();

    expect(store.settings.language, 'zh-TW');
    expect(store.settings.uiLanguage, 'zh');
    expect(find.textContaining('新打开的页面按新语言取资料'), findsWidgets);
  });

  testWidgets('外观 → 字体与字号：单页滑块、字形占位与 + 导入对齐 1.1.9', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('字体与字号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('字体与字号'));
    await tester.pumpAndSettle();

    expect(find.text('字号'), findsOneWidget);
    expect(
      find.text('永和九年，岁在癸丑。The quick brown fox 0123456789'),
      findsOneWidget,
    );
    expect(find.text('当前 100%'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget, reason: '页头 + 是原版导入入口');

    expect(find.text('字形'), findsOneWidget);
    for (final label in ['普通', '粗体', '斜体']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('默认'), findsOneWidget);
    expect(find.textContaining('字形切换在本版未接入'), findsOneWidget);

    expect(find.text('系统默认'), findsOneWidget);
    expect(find.text('导入字体文件'), findsOneWidget);
    expect(find.textContaining('点右上角 + 导入'), findsOneWidget);
    expect(find.textContaining('没有的字'), findsOneWidget);
    expect(find.textContaining('不进备份'), findsOneWidget);

    // 滑块回调真实写入设置，预览数字同步变化。
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(1.2);
    await tester.pumpAndSettle();
    expect(find.text('当前 120%'), findsOneWidget);
    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.fontScale, 1.2);
  });

  testWidgets('扫码控制分被控与控制两段，控制页有扫码行与说明', (tester) async {
    // 用假服务模拟「无局域网」：进入被控页不触发真实 socket，且显示原版提示。
    final fake = _FakeControlServer(
      Uri.parse('http://192.168.1.8:4321/?t=token123&m=control'),
    );
    await TvLanHost.instance.start(TvLanMode.control, server: fake);
    addTearDown(TvLanHost.instance.stop);

    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码控制'));
    await tester.pumpAndSettle();

    expect(find.text('被控（本机显示二维码）'), findsOneWidget);
    expect(find.text('控制（本机扫码）'), findsOneWidget);
    // 默认停在第二段「控制（本机扫码）」。
    expect(find.text('扫码'), findsOneWidget);
    expect(find.text('扫描被控设备显示的二维码'), findsOneWidget);
    expect(find.textContaining('连接后手机上显示对方当前的界面'), findsOneWidget);
    expect(find.text('用手机扫码控制本机'), findsNothing);

    await tester.tap(find.byKey(const Key('tv_control_tab:0')));
    await tester.pumpAndSettle();
    expect(find.text('用手机扫码控制本机'), findsOneWidget);
    expect(find.textContaining('没有连到局域网'), findsOneWidget);
    expect(find.byIcon(Icons.cast), findsOneWidget);
    expect(find.text('停止服务'), findsNothing);
    expect(find.textContaining('画面和操作在局域网里明文传输'), findsOneWidget);
  });

  testWidgets('扫码控制被控页：有网直接出二维码，两端均显示状态行且无复制地址条', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/?t=token123&m=control');
    final fake = _FakeLanControlServer(uri);
    await TvLanHost.instance.start(TvLanMode.control, server: fake);
    addTearDown(TvLanHost.instance.stop);

    Future<void> openControlled({double width = 1920}) async {
      await _pumpApp(tester, width: width);
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫码控制'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tv_control_tab:0')));
      await tester.pumpAndSettle();
    }

    await openControlled();
    expect(find.byKey(const Key('tv_control_qr')), findsOneWidget);
    // 复制地址条已整体移除：电脑端不再显示链接文本与复制图标。
    expect(find.byKey(const Key('tv_control_url')), findsNothing);
    expect(find.byKey(const Key('tv_control_url_box')), findsNothing);
    expect(find.byIcon(CupertinoIcons.doc_on_doc), findsNothing);
    expect(find.text('复制地址'), findsNothing);
    expect(find.text('停止服务'), findsNothing);
    expect(find.byIcon(Icons.cast), findsNothing);
    final cardRect = tester.getRect(find.byKey(const Key('tv_control_card')));
    final qrRect = tester.getRect(find.byKey(const Key('tv_control_qr')));
    final statusRect = tester.getRect(find.byKey(const Key('tv_control_status')));
    // 两端共用同一套样式：二维码白块 186（自带 4px 留白），宽屏只是横排，
    // 主内容（二维码与右侧文案列）整体在卡片内垂直居中。
    expect(qrRect.width, 186);
    expect(
      qrRect.top - cardRect.top,
      closeTo(cardRect.bottom - qrRect.bottom, 2),
    );
    expect(statusRect.bottom, lessThan(cardRect.bottom));
    final qrTop = qrRect.top;
    final titleTop = tester.getTopLeft(find.text('用手机扫码控制本机')).dy;
    expect(titleTop, closeTo(qrTop, 1));
    expect(
      tester.getSize(find.byKey(const Key('tv_control_card'))).height,
      308,
    );
    final title = tester.widget<Text>(find.text('用手机扫码控制本机'));
    expect(title.style?.fontSize, 20);
    expect(title.style?.height, 1.2);
    expect(find.byKey(const Key('tv_control_status')), findsOneWidget);
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);

    await TvLanHost.instance.stop();
    // 先卸载旧 Shell 再重启服务：Shell 销毁时会停掉它持有的常驻服务。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    debugMobilePlatformOverride = true;
    addTearDown(() => debugMobilePlatformOverride = null);
    await TvLanHost.instance.start(
      TvLanMode.control,
      server: _FakeLanControlServer(uri),
    );

    await openControlled(width: 420);
    expect(find.byKey(const Key('tv_control_qr')), findsOneWidget);
    expect(find.byKey(const Key('tv_control_url')), findsNothing);
    expect(find.byKey(const Key('tv_control_url_box')), findsNothing);
    expect(find.byIcon(CupertinoIcons.doc_on_doc), findsNothing);
    expect(find.text('停止服务'), findsNothing);
    // 手机端上下结构：大二维码居中在上，标题与要点依次在下，卡片内带本机地址状态行。
    final mobileQr = tester.getRect(find.byKey(const Key('tv_control_qr')));
    final mobileTitle = tester.getRect(find.text('用手机扫码控制本机'));
    expect(mobileQr.width, 186);
    expect(mobileTitle.top, greaterThan(mobileQr.bottom));
    expect(find.byKey(const Key('tv_control_status')), findsOneWidget);
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);
  });

  testWidgets('控制页：电脑端弹输入被控地址，手机端调用相机扫码', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/?t=token123&m=control');
    await TvLanHost.instance.start(
      TvLanMode.control,
      server: _FakeLanControlServer(uri),
    );
    addTearDown(TvLanHost.instance.stop);
    TvLanControlSession.instance.disconnect();
    addTearDown(TvLanControlSession.instance.disconnect);

    Future<void> openControlTab() async {
      await _pumpApp(tester);
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫码控制'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tv_control_tab:1')));
      await tester.pumpAndSettle();
      expect(find.text('扫码'), findsOneWidget);
    }

    var scannerCalls = 0;
    debugQrScanOverride = (context) async {
      scannerCalls++;
      return null;
    };
    addTearDown(() => debugQrScanOverride = null);

    // 电脑端没有相机扫码实现：不调用扫码页，直接弹输入被控地址。
    await openControlTab();
    await tester.tap(find.text('扫码'));
    await tester.pumpAndSettle();
    expect(scannerCalls, 0);
    expect(find.text('输入被控地址'), findsOneWidget);
    expect(find.byType(LcbInputDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(LcbInputDialog))).pop();
    await tester.pumpAndSettle();

    // 手机端：点击扫码先调用相机扫码，取消后不弹输入框。
    debugPlatformOverride = LcbPlatform.android;
    addTearDown(() => debugPlatformOverride = null);
    await tester.tap(find.text('扫码'));
    await tester.pumpAndSettle();
    expect(scannerCalls, 1);
    expect(find.byType(LcbInputDialog), findsNothing);

    // 扫码页回退「手动输入」时，打开输入被控地址弹框。
    debugQrScanOverride = (context) async => const LcbQrScanResult.manual();
    await tester.tap(find.text('扫码'));
    await tester.pumpAndSettle();
    expect(find.text('输入被控地址'), findsOneWidget);
    Navigator.of(tester.element(find.byType(LcbInputDialog))).pop();
    await tester.pumpAndSettle();

    // 扫到地址交给连接逻辑（非法地址走会话错误提示，不再弹输入框）。
    debugQrScanOverride = (context) async =>
        const LcbQrScanResult.scanned('not-a-pairing-url');
    await tester.tap(find.text('扫码'));
    await tester.pumpAndSettle();
    expect(find.byType(LcbInputDialog), findsNothing);
    expect(find.text('请粘贴被控设备二维码里的完整地址'), findsOneWidget);
  });

  testWidgets('控制页已记住的被控设备可删除，删除后清空记录并保留取消', (tester) async {
    final uri = Uri.parse('http://172.16.101.118:35775/?t=token123&m=control');
    await TvLanHost.instance.start(
      TvLanMode.control,
      server: _FakeLanControlServer(uri),
    );
    addTearDown(TvLanHost.instance.stop);
    final session = TvLanControlSession.instance;
    session.disconnect();
    addTearDown(session.disconnect);

    await _pumpApp(tester);
    // 预置一条已记住的被控设备（模拟上次扫码后留下的记录）。
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('tv_lan_remembered_control_devices', [
      jsonEncode(TvLanDevice(name: 'LaiCuiBa', uri: uri).toJson()),
    ]);

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码控制'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_control_tab:1')));
    await tester.pumpAndSettle();

    const deviceKey = Key('tv_control_device:172.16.101.118:35775');
    final deviceRow = find.byKey(deviceKey);
    expect(find.text('已配对的设备'), findsOneWidget);
    expect(deviceRow, findsOneWidget);
    expect(
      find.descendant(of: deviceRow, matching: find.text('LaiCuiBa')),
      findsOneWidget,
    );
    expect(find.text('172.16.101.118 · 未检测'), findsOneWidget);
    expect(find.text('点设备直接连接，长按移除。'), findsOneWidget);
    // 原版交互：点设备连接，长按弹出删除确认；没有额外的垃圾桶按钮。
    expect(find.byIcon(CupertinoIcons.trash), findsNothing);

    // 长按先弹删除确认；取消后设备仍在。
    await tester.longPress(deviceRow);
    await tester.pumpAndSettle();
    expect(find.text('删除被控设备'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(deviceRow, findsOneWidget);
    expect(session.remembered, hasLength(1));

    // 确认删除后列表移除该设备并写回本地存储。
    await tester.longPress(deviceRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(deviceRow, findsNothing);
    expect(find.text('已配对的设备'), findsNothing);
    expect(session.remembered, isEmpty);
    expect(
      prefs.getStringList('tv_lan_remembered_control_devices'),
      isEmpty,
    );
    expect(find.text('已删除被控设备「LaiCuiBa」'), findsOneWidget);
  });

  testWidgets('扫码输入页：本机接收输入卡片、二维码与两个开关', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/?t=token123&m=input');
    final fake = _FakeInputServer(uri);
    await TvLanHost.instance.start(TvLanMode.input, server: fake);
    addTearDown(TvLanHost.instance.stop);

    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码输入'));
    await tester.pumpAndSettle();

    expect(find.text('本机接收输入'), findsOneWidget);
    expect(find.text('用本机打字'), findsOneWidget);
    // 默认停在第二段「用本机打字」，不会自动开启本机接收服务。
    expect(find.byKey(const Key('tv_input_scan_row')), findsOneWidget);
    expect(find.byKey(const Key('tv_input_card')), findsNothing);

    await tester.tap(find.byKey(const Key('tv_input_tab:0')));
    await tester.pumpAndSettle();
    expect(find.text('用手机扫码，给本机打字'), findsOneWidget);
    expect(find.textContaining('本机出现输入框（搜索、填地址、登录…）时'), findsOneWidget);
    expect(find.textContaining('手机上用本应用扫：之后本机一出现输入框'), findsOneWidget);
    expect(find.textContaining('没装本应用的手机用微信或相机扫'), findsOneWidget);
    expect(find.text('输入时显示二维码'), findsOneWidget);
    expect(find.text('关闭后仍可在这个页面扫码配对'), findsOneWidget);
    expect(find.text('重置二维码'), findsOneWidget);
    expect(find.text('之前扫过码的手机全部失效，需要重新扫'), findsOneWidget);

    // 卡片与扫码控制完全同款：定高 308、186 二维码在左槽居中、标题与卡片
    // 左侧的距离（44 左内边距 + 186 二维码槽 + 44 间隔）。
    final card = tester.getRect(find.byKey(const Key('tv_input_card')));
    final qr = tester.getRect(find.byKey(const Key('tv_input_qr')));
    final title = tester.getRect(find.text('用手机扫码，给本机打字'));
    expect(card.height, 308);
    expect(qr.width, 186);
    expect(qr.left, greaterThan(card.left));
    expect(qr.right, lessThan(title.left));
    expect(title.left - card.left, 274);
    expect(qr.top, greaterThan(card.top + 60));
    expect(qr.bottom, lessThan(card.bottom - 60));
    final titleWidget = tester.widget<Text>(find.text('用手机扫码，给本机打字'));
    expect(titleWidget.style?.fontSize, 20);
    expect(titleWidget.style?.height, 1.2);
    expect(find.byKey(const Key('tv_input_status')), findsOneWidget);
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);

    // 输入时显示二维码：默认开，点一下落盘为关。
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(TvLanInputSettings.showQrKey), isNull);
    await tester.tap(find.byKey(const Key('tv_input_show_qr_row')));
    await tester.pumpAndSettle();
    expect(prefs.getBool(TvLanInputSettings.showQrKey), isFalse);

    // 重置二维码：确认弹框；取消不重启，确认后重新生成（旧二维码失效）。
    await tester.tap(find.byKey(const Key('tv_input_reset_row')));
    await tester.pumpAndSettle();
    expect(find.text('重置二维码？'), findsOneWidget);
    expect(find.text('之前扫过码的手机全部失效，需要重新扫。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(fake.starts, 1);

    await tester.tap(find.byKey(const Key('tv_input_reset_row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(fake.starts, 2);
    expect(fake.stops, greaterThanOrEqualTo(1));
    expect(find.text('二维码已重置，请重新扫码'), findsOneWidget);
    expect(find.byKey(const Key('tv_input_qr')), findsOneWidget);

    // 用本机打字：两行 + 底部说明，自动触发开关默认开且可关闭。
    await tester.tap(find.byKey(const Key('tv_input_tab:1')));
    await tester.pumpAndSettle();
    expect(find.text('扫码'), findsOneWidget);
    expect(find.text('扫电视上的二维码，直接在手机上打字'), findsOneWidget);
    expect(find.text('局域网自动触发'), findsOneWidget);
    expect(find.text('扫过码的电视一出现输入框，本机在前台时自动弹出输入窗口'), findsOneWidget);
    expect(
      find.text('在电视上打开搜索或任意输入框，扫它旁边的二维码；也可以在电视的这个页面里选“本机接收输入”显示二维码。'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tv_input_auto_trigger_row')));
    await tester.pumpAndSettle();
    expect(prefs.getBool(TvLanInputSettings.autoTriggerKey), isFalse);
  });

  testWidgets('扫码输入页手机端：与电脑端同款样式，仅竖排布局不同', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/input?token=token123');
    final fake = _FakeInputServer(uri);
    await TvLanHost.instance.start(TvLanMode.input, server: fake);
    addTearDown(TvLanHost.instance.stop);

    await _pumpApp(tester, width: 360, height: 1000);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码输入'));
    await tester.pumpAndSettle();
    // 进入默认是「用本机打字」，切回「本机接收输入」测二维码卡片布局。
    expect(find.byKey(const Key('tv_input_scan_row')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tv_input_tab:0')));
    await tester.pumpAndSettle();

    // 分段胶囊：54 高、4 内边距、选中段 46 高（与扫码控制页一致）；页面左右各留 16。
    final segments = tester.getRect(find.byKey(const Key('tv_input_segments')));
    expect(segments.height, 54);
    expect(segments.left, 16);
    expect(segments.width, 328);
    final tab0 = tester.getRect(find.byKey(const Key('tv_input_tab:0')));
    expect(tab0.height, 46);
    expect(tab0.width, 160);

    // 二维码卡片：与扫码控制同款 186 二维码、24 内边距与同一套卡片样式，
    // 窄屏仅改为竖排居中；标题与状态行左内边距 24，两端均有地址状态行。
    final card = tester.getRect(find.byKey(const Key('tv_input_card')));
    expect(card.left, 16);
    expect(card.width, 328);
    expect(card.height, greaterThan(460));
    expect(card.height, lessThan(560));
    final qr = tester.getRect(find.byKey(const Key('tv_input_qr')));
    expect(qr.width, 186);
    expect(qr.center.dx, closeTo(card.center.dx, 0.5));
    expect(qr.top - card.top, closeTo(24, 0.5));
    final title = tester.getRect(find.text('用手机扫码，给本机打字'));
    expect(title.left - card.left, 24);
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);
    final status = tester.getRect(find.byKey(const Key('tv_input_status')));
    expect(status.left - card.left, 24);

    // 设置行卡片：与电脑端共用 _Group/_Row，行高为全局设置行高。
    final showRow = tester.getRect(
      find.byKey(const Key('tv_input_show_qr_row')),
    );
    final resetRow = tester.getRect(find.byKey(const Key('tv_input_reset_row')));
    expect(showRow.height, LcbMetrics.settingsRowHeight);
    expect(resetRow.height, LcbMetrics.settingsRowHeight);
    expect(showRow.left, 16);
    expect(showRow.width, 328);
    expect(
      tester.getRect(find.byKey(const Key('tv_input_qr'))).bottom,
      lessThan(tester.getRect(find.byKey(const Key('tv_input_reset_row'))).top),
    );

    // 用本机打字：与电脑端同款行高，自动触发行说明最多两行不截断。
    await tester.tap(find.byKey(const Key('tv_input_tab:1')));
    await tester.pumpAndSettle();
    final scanRow = tester.getRect(find.byKey(const Key('tv_input_scan_row')));
    final autoRow = tester.getRect(
      find.byKey(const Key('tv_input_auto_trigger_row')),
    );
    expect(scanRow.height, LcbMetrics.settingsRowHeight);
    expect(autoRow.height, greaterThanOrEqualTo(LcbMetrics.settingsRowHeight));
    expect(
      find.text('在电视上打开搜索或任意输入框，扫它旁边的二维码；也可以在电视的这个页面里选“本机接收输入”显示二维码。'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tv_input_auto_trigger_row')));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(TvLanInputSettings.autoTriggerKey), isFalse);
  });

  testWidgets('扫码输入页：宽窄屏样式一致，仅横排/竖排方向不同', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/?t=token123&m=input');
    final fake = _FakeInputServer(uri);
    await TvLanHost.instance.start(TvLanMode.input, server: fake);
    addTearDown(TvLanHost.instance.stop);

    Future<void> openPage({required double width, required double height}) async {
      await _pumpApp(tester, width: width, height: height);
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫码输入'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tv_input_tab:0')));
      await tester.pumpAndSettle();
    }

    const titleText = '用手机扫码，给本机打字';
    const bulletText = '· 本机出现输入框（搜索、填地址、登录…）时，旁边都会显示这个二维码。';
    BoxDecoration cardDecoration() => tester.widget<DecoratedBox>(
      find.ancestor(
        of: find.byKey(const Key('tv_input_card')),
        matching: find.byType(DecoratedBox),
      ).first,
    ).decoration as BoxDecoration;

    await openPage(width: 1200, height: 800);
    final wideTitle = tester.widget<Text>(find.text(titleText)).style;
    final wideBullet = tester.widget<Text>(find.text(bulletText)).style;
    final wideRadius = cardDecoration().borderRadius;
    final wideQr = tester.getRect(find.byKey(const Key('tv_input_qr')));
    final wideCard = tester.getRect(find.byKey(const Key('tv_input_card')));
    final wideTitleRect = tester.getRect(find.text(titleText));
    final wideRow = tester.getRect(
      find.byKey(const Key('tv_input_show_qr_row')),
    );

    await openPage(width: 360, height: 1000);
    final narrowTitle = tester.widget<Text>(find.text(titleText)).style;
    final narrowBullet = tester.widget<Text>(find.text(bulletText)).style;
    final narrowRadius = cardDecoration().borderRadius;
    final narrowQr = tester.getRect(find.byKey(const Key('tv_input_qr')));
    final narrowCard = tester.getRect(find.byKey(const Key('tv_input_card')));
    final narrowTitleRect = tester.getRect(find.text(titleText));
    final narrowRow = tester.getRect(
      find.byKey(const Key('tv_input_show_qr_row')),
    );

    expect(narrowTitle, wideTitle);
    expect(narrowBullet, wideBullet);
    expect(narrowRadius, wideRadius);
    expect(narrowQr.width, wideQr.width);
    expect(narrowRow.height, wideRow.height);
    expect(find.byKey(const Key('tv_input_status')), findsOneWidget);

    // 仅方向不同：宽屏二维码在左、文案在右；窄屏二维码居中置顶、文案在下。
    expect(wideQr.right, lessThan(wideTitleRect.left));
    expect(wideQr.center.dy, greaterThan(wideCard.top + 60));
    expect(narrowQr.bottom, lessThan(narrowTitleRect.top));
    expect(narrowQr.center.dx, closeTo(narrowCard.center.dx, 0.5));

    // 窄屏 + 系统大字号：标题用 FittedBox scaleDown 保持单行，不折行也不溢出。
    final titleFit = find.ancestor(
      of: find.text(titleText),
      matching: find.byType(FittedBox),
    );
    expect(titleFit, findsOneWidget);
    expect(tester.widget<FittedBox>(titleFit).fit, BoxFit.scaleDown);
    expect(
      tester.widget<FittedBox>(titleFit).alignment,
      Alignment.centerLeft,
    );
  });

  testWidgets('扫码输入页无局域网：显示天线图标与提示，不出二维码', (tester) async {
    // 假服务没有局域网地址：模拟只有移动数据/VPN，不启动真实服务。
    final fake = _FakeControlServer(
      Uri.parse('http://127.0.0.1:4321/?t=token123&m=input'),
    );
    await TvLanHost.instance.start(TvLanMode.input, server: fake);
    addTearDown(TvLanHost.instance.stop);

    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_input_tab:0')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tv_input_card')), findsOneWidget);
    expect(find.byKey(const Key('tv_input_qr')), findsNothing);
    expect(
      find.byIcon(CupertinoIcons.antenna_radiowaves_left_right),
      findsOneWidget,
    );
    expect(find.textContaining('没有连到局域网'), findsOneWidget);
    expect(TvLanHost.instance.isRunning(TvLanMode.input), isFalse);
  });

  testWidgets('用本机打字：电脑弹输入地址，手机调扫码并校验二维码模式', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/?t=token123&m=input');
    await TvLanHost.instance.start(
      TvLanMode.input,
      server: _FakeLanControlServer(uri),
    );
    addTearDown(TvLanHost.instance.stop);

    var focused = false;
    final sent = <(String, bool)>[];
    final actions = <TvLanAction>[];
    TvLanClient.debugInfoFetchOverride = (uri, http) async => {
      'mode': 'input',
      'device': 'Redmi 22041216C',
      'inputFocused': focused,
    };
    TvLanClient.debugSendInputOverride = (uri, text, {bool confirm = false, http}) async {
      sent.add((text, confirm));
    };
    TvLanClient.debugFrameFetchOverride = (uri, http) async => null;
    TvLanClient.debugActionSendOverride = (uri, action, http) async {
      actions.add(action);
    };
    addTearDown(() {
      TvLanClient.debugInfoFetchOverride = null;
      TvLanClient.debugSendInputOverride = null;
      TvLanClient.debugFrameFetchOverride = null;
      TvLanClient.debugActionSendOverride = null;
      TvLanInputSession.instance.stopWatching();
    });
    final orientations = <List<String>>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            orientations.add((call.arguments as List).cast<String>());
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    Future<void> openTypingTab() async {
      await _pumpApp(tester);
      await tester.tap(find.text('设置').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('TV友好功能'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('扫码输入'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tv_input_tab:1')));
      await tester.pumpAndSettle();
    }

    var scannerCalls = 0;
    debugQrScanOverride = (context) async {
      scannerCalls++;
      return null;
    };
    addTearDown(() => debugQrScanOverride = null);

    // 电脑端无相机扫码通道：点「扫码」直接弹手动输入电视地址。
    await openTypingTab();
    await tester.tap(find.byKey(const Key('tv_input_scan_row')));
    await tester.pumpAndSettle();
    expect(scannerCalls, 0);
    expect(find.text('输入电视地址'), findsOneWidget);
    expect(find.byType(LcbInputDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(LcbInputDialog))).pop();
    await tester.pumpAndSettle();

    // 手机端：点「扫码」调用相机扫码，取消后不弹输入框。
    debugPlatformOverride = LcbPlatform.android;
    addTearDown(() => debugPlatformOverride = null);
    await tester.tap(find.byKey(const Key('tv_input_scan_row')));
    await tester.pumpAndSettle();
    expect(scannerCalls, 1);
    expect(find.byType(LcbInputDialog), findsNothing);

    // 扫码页回退手动输入：打开输入电视地址弹框。
    debugQrScanOverride = (context) async => const LcbQrScanResult.manual();
    await tester.tap(find.byKey(const Key('tv_input_scan_row')));
    await tester.pumpAndSettle();
    expect(find.text('输入电视地址'), findsOneWidget);
    Navigator.of(tester.element(find.byType(LcbInputDialog))).pop();
    await tester.pumpAndSettle();

    // 扫到扫码控制的二维码：提示不是扫码输入地址，不打开打字窗。
    debugQrScanOverride = (context) async => const LcbQrScanResult.scanned(
      'laicuiba-sync:http://192.168.1.8:4321/control?token=token',
    );
    await tester.tap(find.byKey(const Key('tv_input_scan_row')));
    await tester.pumpAndSettle();
    expect(find.text('这个二维码不是「扫码输入」的地址'), findsOneWidget);
    expect(find.byKey(const Key('tv_input_typing_field')), findsNothing);

    // 扫到扫码输入的二维码：打开打字弹框；接收端没聚焦输入框时禁用发送。
    debugQrScanOverride = (context) async => const LcbQrScanResult.scanned(
      'laicuiba-sync:http://192.168.1.8:4321/input?token=token',
    );
    await tester.tap(find.byKey(const Key('tv_input_scan_row')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_typing_field')), findsOneWidget);
    expect(find.text('输入到 Redmi 22041216C'), findsOneWidget);
    expect(
      find.text('对方现在没有输入框。在电视上打开搜索或任意输入框后，这里会自动接上。'),
      findsOneWidget,
    );
    expect(find.text('在这里输入'), findsOneWidget);
    ElevatedButton sendButton() => tester.widget<ElevatedButton>(
      find.descendant(
        of: find.byKey(const Key('tv_input_typing_send')),
        matching: find.byType(ElevatedButton),
      ),
    );
    expect(sendButton().onPressed, isNull);
    // 禁用时点了不弹错误。
    await tester.tap(find.byKey(const Key('tv_input_typing_send')));
    await tester.pumpAndSettle();
    expect(find.text('请输入要发送的文字'), findsNothing);

    // 接收端聚焦输入框后：副标题切换，发送按钮点亮；空文字提示先输入。
    focused = true;
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(find.text('对方已准备好输入，打完字点「发送并确认」送到电视。'), findsOneWidget);
    expect(sendButton().onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('tv_input_typing_send')));
    await tester.pumpAndSettle();
    expect(find.text('请输入要发送的文字'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('tv_input_typing_field')),
      '在手机上打的中文',
    );
    await tester.tap(find.byKey(const Key('tv_input_typing_send')));
    await tester.pumpAndSettle();
    expect(sent, [('在手机上打的中文', true)]);
    expect(find.text('已发送并确认'), findsOneWidget);

    // 接收端离开输入框：按钮重新禁用。
    focused = false;
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(sendButton().onPressed, isNull);

    // 点「遥控」进入画面遥控页：标题是对方设备名，有返回/全屏按钮与按键底板。
    await tester.tap(find.byKey(const Key('tv_input_typing_remote')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_remote_title')), findsOneWidget);
    expect(find.text('Redmi 22041216C'), findsOneWidget);
    expect(find.text('等待对方画面…'), findsOneWidget);
    expect(
      find.text('直接在画面上点、滑，就等于在电视上操作。视频画面不会传过来。'),
      findsOneWidget,
    );
    expect(
      find.text('对方出现输入框时，可以在这里直接打字'),
      findsOneWidget,
    );
    TextField remoteField() => tester.widget<TextField>(
      find.byKey(const Key('tv_input_remote_field')),
    );
    // 接收端没聚焦输入框时：打字卡片禁用并显示「（暂无输入框）」，点确认不发请求。
    expect(remoteField().enabled, isFalse);
    expect(remoteField().decoration?.hintText, '（暂无输入框）');
    await tester.tap(find.byKey(const Key('tv_input_remote_type_confirm')));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
    expect(sent, [('在手机上打的中文', true)]);

    // 底部按键：返回 / 上 / 菜单；左 / 确认 / 右；快退 / 下 / 快进；播放暂停。
    await tester.tap(find.byKey(const Key('tv_input_remote_key_ok')));
    await tester.pumpAndSettle();
    expect(actions.single.type, TvLanActionType.key);
    expect(actions.single.key, 'ok');
    for (final key in [
      'back',
      'up',
      'menu',
      'left',
      'right',
      'down',
      'rewind',
      'forward',
      'play_pause',
    ]) {
      await tester.tap(find.byKey(Key('tv_input_remote_key_$key')));
    }
    await tester.pumpAndSettle();
    expect(
      actions.skip(1).map((a) => a.key).toList(),
      ['back', 'up', 'menu', 'left', 'right', 'down', 'rewind', 'forward', 'play_pause'],
    );

    // 长按确认：按住后连发确认键，松开后停止。
    final beforeLong = actions.length;
    final longPress = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('tv_input_remote_long_ok'))),
    );
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 400));
    await longPress.up();
    await tester.pumpAndSettle();
    expect(
      actions.skip(beforeLong).where((a) => a.key == 'ok').length,
      greaterThanOrEqualTo(2),
    );
    final afterLong = actions.length;
    await tester.pump(const Duration(milliseconds: 800));
    expect(actions.length, afterLong);

    // 接收端聚焦输入框后：打字卡片点亮，输入文字点确认发到电视并清空。
    focused = true;
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(remoteField().enabled, isTrue);
    expect(remoteField().decoration?.hintText, '在这里输入');
    await tester.enterText(
      find.byKey(const Key('tv_input_remote_field')),
      '遥控里打的字',
    );
    await tester.tap(find.byKey(const Key('tv_input_remote_type_confirm')));
    await tester.pumpAndSettle();
    expect(sent.last, ('遥控里打的字', true));
    expect(find.text('遥控里打的字'), findsNothing);
    // 空着点确认相当于遥控确认键。
    final beforeEmpty = actions.length;
    await tester.tap(find.byKey(const Key('tv_input_remote_type_confirm')));
    await tester.pumpAndSettle();
    expect(actions.length, beforeEmpty + 1);
    expect(actions.last.key, 'ok');

    // 接收端离开输入框：打字卡片重新禁用。
    focused = false;
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpAndSettle();
    expect(remoteField().enabled, isFalse);
    expect(remoteField().decoration?.hintText, '（暂无输入框）');

    // 放大后切到横屏：黑底居中显示对方画面，右上角退出图标；退出后恢复竖屏。
    // 模拟手机竖屏（402×889）下点放大，缩小必须明确锁回 portraitUp，而不是
    // 交回空列表（Android 关闭自动旋转时会继续停在横屏）。
    tester.view.physicalSize = const Size(402, 889);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_input_remote_expand')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.close_fullscreen), findsOneWidget);
    expect(find.byKey(const Key('tv_input_remote_title')), findsNothing);
    expect(find.byKey(const Key('tv_input_remote_type_card')), findsNothing);
    expect(orientations.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    await tester.tap(find.byKey(const Key('tv_input_remote_expand')));
    await tester.pumpAndSettle();
    // 退出放大锁回竖屏并恢复竖屏布局。
    expect(orientations.last, ['DeviceOrientation.portraitUp']);
    expect(find.byKey(const Key('tv_input_remote_title')), findsOneWidget);
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_input_remote_back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_typing_field')), findsOneWidget);

    Navigator.of(
      tester.element(find.byKey(const Key('tv_input_typing_field'))),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_typing_field')), findsNothing);

    // 本机接收输入链接（`/?t=...&lcb=1`）也识别为扫码输入并打开打字窗。
    debugQrScanOverride = (context) async => const LcbQrScanResult.scanned(
      'http://192.168.1.8:4321/?t=token&lcb=1',
    );
    await tester.tap(find.byKey(const Key('tv_input_scan_row')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_typing_field')), findsOneWidget);
    expect(find.text('输入到 Redmi 22041216C'), findsOneWidget);
    expect(sendButton().onPressed, isNull);
    Navigator.of(
      tester.element(find.byKey(const Key('tv_input_typing_field'))),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_typing_field')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    TvLanInputSession.instance.stopWatching();
  });

  testWidgets('扫码输入页：已配对设备、在线状态、点击打开与长按移除', (tester) async {
    TvLanClient.debugInfoFetchOverride = (uri, http) async => {
      'mode': 'input',
      'device': 'Redmi 22041216C',
      'inputFocused': false,
    };
    addTearDown(() {
      TvLanClient.debugInfoFetchOverride = null;
      TvLanInputSession.instance.stopWatching();
    });

    await _pumpApp(
      tester,
      width: 360,
      height: 1000,
      prefs: {
        'tv_lan_paired_input_devices': [
          jsonEncode({
            'name': '旧设备名',
            'uri': 'http://172.16.101.47:19980/?t=abc&lcb=1',
          }),
        ],
      },
    );
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_input_tab:1')));
    await tester.pumpAndSettle();

    expect(find.text('已配对的设备'), findsOneWidget);
    const pairedKey = Key('tv_input_paired:172.16.101.47:19980');
    expect(find.byKey(pairedKey), findsOneWidget);
    // 在线检测拿到真实设备名与绿色「在线」。
    expect(find.text('Redmi 22041216C'), findsOneWidget);
    expect(find.text('172.16.101.47 · 在线', findRichText: true), findsOneWidget);
    expect(
      find.text('点设备直接打开输入窗口，长按移除。只在本应用处于前台时检测。'),
      findsOneWidget,
    );
    final row = tester.getRect(find.byKey(pairedKey));
    expect(row.height, LcbMetrics.settingsRowHeight);
    expect(row.left, 16);
    expect(row.width, 328);

    // 点击设备直接打开输入窗口。
    await tester.tap(find.byKey(pairedKey));
    await tester.pumpAndSettle();
    expect(find.text('输入到 Redmi 22041216C'), findsOneWidget);
    expect(find.byKey(const Key('tv_input_typing_field')), findsOneWidget);
    expect(
      find.text('对方现在没有输入框。在电视上打开搜索或任意输入框后，这里会自动接上。'),
      findsOneWidget,
    );
    Navigator.of(
      tester.element(find.byKey(const Key('tv_input_typing_field'))),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_typing_field')), findsNothing);

    // 长按移除：先取消不移除，再确认移除并清掉落盘记录。
    await tester.longPress(find.byKey(pairedKey));
    await tester.pumpAndSettle();
    expect(find.text('移除已配对设备？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(pairedKey), findsOneWidget);

    await tester.longPress(find.byKey(pairedKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(find.byKey(pairedKey), findsNothing);
    expect(find.text('已配对的设备'), findsNothing);
    expect(find.text('已移除「Redmi 22041216C」'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('tv_lan_paired_input_devices'), isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    TvLanInputSession.instance.stopWatching();
  });

  testWidgets('扫码输入页接收端：手机连接后状态显示绿色已有手机连接', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/input?token=token123');
    final fake = _FakeInputServer(uri);
    await TvLanHost.instance.start(TvLanMode.input, server: fake);
    addTearDown(TvLanHost.instance.stop);

    await _pumpApp(tester, width: 360, height: 1000);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_input_tab:0')));
    await tester.pumpAndSettle();

    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);
    Text status() => tester.widget<Text>(
      find.byKey(const Key('tv_input_status')),
    );
    expect(status().style?.color, LcbColors.chevron);

    fake.connected = true;
    fake.onInputClientsChanged?.call();
    await tester.pump();
    expect(find.text('本机地址 192.168.1.8:4321 · 已有手机连接'), findsOneWidget);
    expect(status().style?.color, LcbColors.sysGreen);
    expect(status().style?.fontWeight, FontWeight.w600);

    fake.connected = false;
    fake.onInputClientsChanged?.call();
    await tester.pump();
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);
  });

  testWidgets('扫码输入与被控共用同一服务：两端同地址同二维码，连接状态互通', (tester) async {
    final uri = Uri.parse('http://192.168.1.8:4321/input?token=token123');
    final fake = _FakeInputServer(uri);
    await TvLanHost.instance.start(TvLanMode.input, server: fake);
    addTearDown(TvLanHost.instance.stop);

    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_input_tab:0')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('tv_input_qr')), findsOneWidget);
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);
    expect(fake.starts, 1);

    // 手机在扫码输入连上后，切到扫码控制「被控」：同一服务、同一二维码与连接状态。
    fake.connected = true;
    fake.onInputClientsChanged?.call();
    await tester.pump();
    expect(find.text('本机地址 192.168.1.8:4321 · 已有手机连接'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码控制'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_control_tab:0')));
    await tester.pumpAndSettle();

    expect(fake.starts, 1, reason: '共用服务不重启，也不换端口与口令');
    expect(TvLanHost.instance.server, same(fake));
    expect(TvLanHost.instance.isRunning(TvLanMode.input), isTrue);
    expect(TvLanHost.instance.isRunning(TvLanMode.control), isTrue);
    expect(find.byKey(const Key('tv_control_qr')), findsOneWidget);
    expect(find.text('本机地址 192.168.1.8:4321 · 已有手机连接'), findsOneWidget);
    final status = tester.widget<Text>(
      find.byKey(const Key('tv_control_status')),
    );
    expect(status.style?.color, LcbColors.sysGreen);
    expect(status.style?.fontWeight, FontWeight.w600);

    // 手机断开后，两个入口都回到等待扫码。
    fake.connected = false;
    fake.onInputClientsChanged?.call();
    await tester.pump();
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码输入'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_input_tab:0')));
    await tester.pumpAndSettle();
    expect(find.text('本机地址 192.168.1.8:4321 · 等待扫码…'), findsOneWidget);
    expect(fake.starts, 1);
  });

  testWidgets('控制页连接后进入共用画面遥控页：方向键可用，返回后设备仍在列表', (
    tester,
  ) async {
    final uri = Uri.parse('http://127.0.0.1:9/?t=token123&lcb=1');
    await TvLanHost.instance.start(
      TvLanMode.control,
      server: _FakeLanControlServer(uri),
    );
    addTearDown(TvLanHost.instance.stop);
    final session = TvLanControlSession.instance;
    session.disconnect();
    addTearDown(session.disconnect);
    final actions = <TvLanAction>[];
    TvLanClient.debugInfoFetchOverride = (uri, http) async => {
      'mode': 'control',
      'device': '测试电视',
    };
    TvLanClient.debugFrameFetchOverride = (uri, http) async => null;
    TvLanClient.debugActionSendOverride = (uri, action, http) async {
      actions.add(action);
    };
    addTearDown(() {
      TvLanClient.debugInfoFetchOverride = null;
      TvLanClient.debugFrameFetchOverride = null;
      TvLanClient.debugActionSendOverride = null;
    });

    await _pumpApp(
      tester,
      width: 420,
      height: 1100,
      prefs: {
        'tv_lan_remembered_control_devices': [
          jsonEncode(TvLanDevice(name: '测试电视', uri: uri).toJson()),
        ],
      },
    );
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('扫码控制'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tv_control_tab:1')));
    await tester.pumpAndSettle();

    // 点已配对设备直接连接，进入与扫码输入「遥控」按钮共用的画面遥控页。
    await tester.tap(find.byKey(const Key('tv_control_device:127.0.0.1:9')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_remote_title')), findsOneWidget);
    expect(find.text('测试电视'), findsOneWidget);
    expect(find.text('等待对方画面…'), findsOneWidget);
    // 被控模式没有 inputFocused，但打字卡片仍可直接输入（文字走 text 动作）。
    final field = tester.widget<TextField>(
      find.byKey(const Key('tv_input_remote_field')),
    );
    expect(field.enabled, isTrue);
    expect(field.decoration?.hintText, '在这里输入');

    Rect key(String name) =>
        tester.getRect(find.byKey(Key('tv_input_remote_key_$name')));
    final up = key('up');
    final left = key('left');
    final ok = key('ok');
    final right = key('right');
    final down = key('down');
    // 十字方向键：上/下与确认同列，左/右与确认同行。
    expect(up.center.dx, closeTo(ok.center.dx, 1));
    expect(down.center.dx, closeTo(ok.center.dx, 1));
    expect(left.center.dy, closeTo(ok.center.dy, 1));
    expect(right.center.dy, closeTo(ok.center.dy, 1));
    expect(up.top, lessThan(ok.top));
    expect(down.top, greaterThan(ok.top));
    expect(left.right, lessThan(ok.left));
    expect(ok.right, lessThan(right.left));

    await tester.tap(find.byKey(const Key('tv_input_remote_key_ok')));
    await tester.pumpAndSettle();
    expect(actions.single.type, TvLanActionType.key);
    expect(actions.single.key, 'ok');

    // 被控模式打字：先发 text 动作，再补确认键。
    await tester.enterText(
      find.byKey(const Key('tv_input_remote_field')),
      '客厅电视',
    );
    await tester.tap(find.byKey(const Key('tv_input_remote_type_confirm')));
    await tester.pumpAndSettle();
    final textAction = actions
        .where((a) => a.type == TvLanActionType.text)
        .single;
    expect(textAction.text, '客厅电视');
    expect(actions.last.key, 'ok');

    // 返回后设备仍在列表里，旧的会话连接状态已清掉。
    await tester.tap(find.byKey(const Key('tv_input_remote_back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tv_input_remote_title')), findsNothing);
    expect(find.text('测试电视'), findsOneWidget);
    expect(session.isConnected, isFalse);
    expect(session.remembered, hasLength(1));
  });

  testWidgets('1.1.9 设置文案：TV友好功能与第三方环境插件配置可达', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    expect(find.text('TV友好功能'), findsOneWidget);
    await tester.tap(find.text('TV友好功能'));
    await tester.pumpAndSettle();
    expect(find.text('多设备'), findsOneWidget);
    expect(find.text('接收配置'), findsOneWidget);
    expect(find.text('发送到其他设备'), findsOneWidget);
    expect(find.text('扫码输入'), findsOneWidget);
    expect(find.text('扫码控制'), findsOneWidget);
    expect(find.text('网页端'), findsOneWidget);
    expect(find.textContaining('两台设备需在同一局域网'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('第三方环境插件配置'));
    await tester.pumpAndSettle();
    expect(find.text('未安装'), findsOneWidget);
    await tester.tap(find.text('第三方环境插件配置'));
    await tester.pumpAndSettle();
    // 1.1.9 第一页：一行入口 + 原版说明，未安装是真实状态。
    expect(find.text('TVBox 兼容环境'), findsOneWidget);
    expect(find.text('jar / JS 站点与扫码登录，环境插件单独安装'), findsOneWidget);
    expect(find.text('TVBox 环境插件单独下载，从文件安装一次，软件更新后继续复用。'), findsOneWidget);
    expect(find.text('未安装'), findsOneWidget);

    await tester.tap(find.text('TVBox 兼容环境'));
    await tester.pumpAndSettle();
    // 未安装时只留安装入口：自动启动、状态、开窗、停止都是点了只会报错的
    // 死操作，组件整行隐藏——文案断言跟着这个事实走。
    expect(find.text('TVBox 环境插件'), findsOneWidget);
    expect(find.text('从文件安装环境插件'), findsOneWidget);
    expect(find.text('自动启动 TVBox 兼容环境'), findsNothing);
    expect(find.text('兼容环境状态'), findsNothing);
    expect(find.text('打开源配置窗口'), findsNothing);
    expect(find.text('停止 TVBox 兼容环境'), findsNothing);
    expect(find.textContaining('环境插件与主程序分开提供'), findsOneWidget);
    expect(find.text('已安装'), findsNothing);
    expect(find.text('运行中'), findsNothing);
  });

  testWidgets('1.1.9 设置文案：装好插件后详情页给出全部操作行', (tester) async {
    TvBoxHost.debugProbedStatus = const TvBoxStatus(
      phase: TvBoxPhase.installed,
    );
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('第三方环境插件配置'));
    await tester.pumpAndSettle();
    expect(find.text('已安装'), findsOneWidget);
    await tester.tap(find.text('第三方环境插件配置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TVBox 兼容环境'));
    await tester.pumpAndSettle();

    expect(find.text('TVBox 环境插件'), findsOneWidget);
    expect(find.text('从文件安装环境插件'), findsOneWidget);
    expect(find.text('自动启动 TVBox 兼容环境'), findsOneWidget);
    expect(find.text('兼容环境状态'), findsOneWidget);
    expect(find.text('打开源配置窗口'), findsOneWidget);
    expect(find.text('卸载环境插件'), findsOneWidget);
    expect(find.textContaining('环境插件与主程序分开提供'), findsOneWidget);
    expect(find.textContaining('源自带的原生配置、扫码登录'), findsOneWidget);
    // 装好但没启动：没有可选可停的东西，不摆死操作。
    expect(find.text('未安装'), findsNothing);
    expect(find.text('停止 TVBox 兼容环境'), findsNothing);
    expect(find.text('运行中'), findsNothing);
  });

  testWidgets('硬解兼容模式收进内核设置，空态给出清除重试说明', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);

    await tester.ensureVisible(find.text('内核设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内核设置'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('硬解兼容模式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('硬解兼容模式'));
    await tester.pumpAndSettle();

    expect(find.textContaining('这些视频用直出硬解时应用异常退出过'), findsOneWidget);
    expect(find.textContaining('清除记录后会再用直出硬解试一次'), findsOneWidget);
    expect(find.text('当前没有这类视频。'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('画面直出'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('默认倍速'), findsOneWidget);
  });

  testWidgets('首页与导航 5 项与 1.1.9 同序：导航栏进子页，布局/字数是弹框', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('首页与导航'));
    await tester.pumpAndSettle();

    for (final title in ['导航栏', '首页布局', '首页平台字数限制', '首页轮播海报', '第二媒体界面']) {
      expect(find.text(title), findsOneWidget, reason: '首页与导航缺少 $title');
    }
    expect(find.text('入口排序、显示哪些、底栏行为'), findsOneWidget);
    expect(find.text('4 个入口'), findsOneWidget);
    expect(find.text('设置分类、资源和平台入口'), findsOneWidget);
    expect(find.text('首页顶部中间按钮最多显示的文本数'), findsOneWidget);
    expect(find.text('10 字'), findsOneWidget);
    expect(find.text('关闭后首页直接展示内容分区'), findsOneWidget);
    expect(find.text('按住底栏“媒体”往上滑动切换，或在首页往右滑'), findsOneWidget);
    expect(_switchCount(tester), 2);

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;

    // 第二媒体界面是开关，默认开，切换后写入设置并持久化。
    expect(store.settings.secondHome, isTrue);
    await tester.tap(find.text('第二媒体界面'));
    await tester.pumpAndSettle();
    expect(store.settings.secondHome, isFalse);
    expect((await AppStore.load()).settings.secondHome, isFalse);

    // 首页平台字数限制弹框与标准白卡同宽。
    await tester.tap(find.text('首页平台字数限制'));
    await tester.pumpAndSettle();
    expect(tester.widget<LcbDialogShell>(find.byType(LcbDialogShell)).width, 558);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();

    // 导航栏是子页：居中说明 + 底栏行为 + 四个入口（开关 + 把手）。
    await tester.tap(find.text('导航栏'));
    await tester.pumpAndSettle();
    expect(find.textContaining('拖动右侧的把手调整顺序'), findsOneWidget);
    expect(find.text('始终显示'), findsOneWidget);
    expect(find.text('媒体'), findsOneWidget);
    expect(_switchCount(tester), 4);
    expect(find.byIcon(Icons.menu), findsNWidgets(4));

    // 底栏行为是弹框，三选项照 1.1.9，当前值打勾。
    await tester.tap(find.text('底栏行为'));
    await tester.pumpAndSettle();
    for (final label in ['始终显示', '滚动折叠（上滑时收成一个按钮，搜索保留）', '滚动隐藏（上滑时整个底栏藏起来）']) {
      expect(find.text(label), findsWidgets, reason: '底栏行为弹框缺少 $label');
    }
    expect(tester.widget<LcbDialogShell>(find.byType(LcbDialogShell)).width, 558);
    await tester.tap(find.text('滚动折叠（上滑时收成一个按钮，搜索保留）'));
    await tester.pumpAndSettle();
    expect(store.settings.navBehavior, 'fold');
    expect(find.text('滚动折叠'), findsOneWidget);

    // 入口行开关保存选择；显隐与排序尚未接入，只断言真实的持久化状态。
    await tester.tap(find.text('媒体'));
    await tester.pumpAndSettle();
    expect(store.settings.extra['navEntryMedia'], isFalse);
    expect((await AppStore.load()).settings.extra['navEntryMedia'], isFalse);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('首页轮播海报'), findsOneWidget);
  });

  testWidgets('组件页按 1.1.9 摆行：仓库占位、地址弹框、新建子页', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('组件'));
    await tester.tap(find.text('组件'));
    await tester.pumpAndSettle();

    for (final label in [
      '组件仓库',
      '豆瓣',
      'TMDB',
      'Bangumi 番组计划',
      '蜜柑计划',
      '导入',
      '从地址导入',
      '从本地文件导入',
      '自定义页面',
      '新建页面',
    ]) {
      expect(find.text(label), findsWidgets, reason: '组件页缺少 $label');
    }
    expect(find.text('v1.0.0 · 16 个数据源 · 内置'), findsOneWidget);
    expect(find.text('v1.0.0 · 8 个数据源 · 内置'), findsOneWidget);
    expect(find.text('v1.0.0 · 5 个数据源 · 内置'), findsOneWidget);
    expect(find.text('v1.0.0 · 4 个数据源 · 内置'), findsOneWidget);
    expect(
      find.text(
        '兼容 CapyPlayer / Forward 组件（WidgetMetadata + 数据源函数）。'
        '组件运行在沙箱里，但仍能访问网络，请只安装可信来源的组件。',
      ),
      findsOneWidget,
    );
    expect(find.text('页面由一个个组件区域组成，在首页左上角换源弹窗的“自定义组件”分组里切换。'), findsOneWidget);

    // 组件仓库本版没有接入：行按原版摆出，点选只给诚实说明，不做假详情。
    await tester.tap(find.text('豆瓣'));
    await tester.pumpAndSettle();
    expect(find.text('组件仓库尚未接入，暂不能查看内部数据源'), findsOneWidget);

    // 地址导入是弹框，不是子页；走与其它设置弹框一致的 LcbDialogShell。
    await tester.tap(find.text('从地址导入'));
    await tester.pumpAndSettle();
    expect(find.byKey(widgetAddressDialogShellKey), findsOneWidget);
    expect(find.text('安装'), findsOneWidget);
    expect(
      find.text(
        '填写组件脚本（.js / .rex）的地址，也可以是列出多个组件地址的 JSON 仓库索引。'
        'REXENC 模块会提交到 Rex 解密服务自动处理。只安装来源可信的组件：组件可以访问网络。',
      ),
      findsOneWidget,
    );
    final addrShell = tester.getRect(find.byKey(widgetAddressDialogShellKey));
    final addrClose = tester.getRect(find.byKey(widgetAddressDialogCloseKey));
    expect(addrShell.width, 558);
    expect(addrShell.right - addrClose.right, lessThan(24));
    await tester.tap(find.byKey(widgetAddressDialogCloseKey));
    await tester.pumpAndSettle();
    expect(find.byKey(widgetAddressDialogShellKey), findsNothing);

    // 新建页面是设置子页，右上 ✓ 保存。
    await tester.tap(find.text('新建页面'));
    await tester.pumpAndSettle();
    expect(find.text('0 个组件'), findsOneWidget);
    expect(find.text('页面外观'), findsOneWidget);
    expect(find.text('启用轮播图'), findsOneWidget);
    expect(
      find.text('点下方 + 新增组件区域：先选展示方式，再选数据来自哪个组件仓库、TMDB 或资源的分类。'),
      findsOneWidget,
    );
  });

  testWidgets('搜索与输入 3 项与 1.1.9 同序：布局/聚合是弹框，键盘占位', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('搜索与输入'));
    await tester.pumpAndSettle();

    for (final title in ['平台列表布局', '聚合搜索', '遥控器键盘']) {
      expect(find.text(title), findsOneWidget, reason: '搜索与输入缺少 $title');
    }
    // 分组标题与副标题逐字对齐原版截图。
    expect(find.text('搜索'), findsOneWidget);
    expect(find.text('输入'), findsOneWidget);
    expect(find.text('搜索结果按平台分组时的展示方式'), findsOneWidget);
    expect(find.text('当前资源是所选类型时，同时搜索该类型的全部资源'), findsOneWidget);
    expect(find.textContaining('开启后，点输入框会弹出应用自带的键盘'), findsOneWidget);
    expect(find.text('顶部横排'), findsOneWidget);
    expect(find.text('关闭'), findsNWidgets(2));

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.platformListLayout, 'preset2');
    expect(store.settings.aggregateSearchMode, 'off');

    // 平台列表布局是弹框，选左侧竖排后右侧值与设置同步。
    await tester.tap(find.text('平台列表布局'));
    await tester.pumpAndSettle();
    expect(find.text('左侧竖排'), findsOneWidget);
    await tester.tap(find.text('左侧竖排'));
    await tester.pumpAndSettle();
    expect(store.settings.platformListLayout, 'single');
    expect((await AppStore.load()).settings.platformListLayout, 'single');
    expect(find.text('左侧竖排'), findsOneWidget);

    // 聚合搜索是可空单选弹框（对齐原版截图）：Emby / TVBox-Py 两项带原版
    // 副标题与底部说明。
    await tester.tap(find.text('聚合搜索'));
    await tester.pumpAndSettle();
    expect(find.text('当前资源是 Emby 时，同时搜索全部 Emby 服务器'), findsOneWidget);
    expect(find.text('当前资源是 TVBox/Py 时，同时搜索全部 TVBox/Py 资源'), findsOneWidget);
    expect(find.textContaining('只聚合与当前资源同一类的资源'), findsOneWidget);
    expect(tester.widget<LcbDialogShell>(find.byType(LcbDialogShell)).width, 558);
    // 两项都未选（关闭态）：行尾是空心圆环单选钮。
    expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(2));
    await tester.tap(find.text('TVBox / Py'));
    await tester.pumpAndSettle();
    expect(store.settings.aggregateSearchMode, 'tvbox');
    expect((await AppStore.load()).settings.aggregateSearchMode, 'tvbox');
    expect(find.text('TVBox / Py'), findsOneWidget);

    // 重新打开：选中项实心圆点、另一项空心圆环（对齐原版单选钮形态）。
    await tester.tap(find.text('聚合搜索'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_unchecked), findsOneWidget);
    // 再点一次已选项 = 取消聚合（原版可空单选），写回「关闭」并持久化。
    await tester.tap(
      find.descendant(
        of: find.byKey(LcbChoiceDialog.optionsKey),
        matching: find.text('TVBox / Py'),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.settings.aggregateSearchMode, 'off');
    expect((await AppStore.load()).settings.aggregateSearchMode, 'off');

    // 遥控器键盘三选一形态；应用内键盘未接入，选非关闭项给诚实 toast 且不写值。
    await tester.tap(find.text('遥控器键盘'));
    await tester.pumpAndSettle();
    for (final label in ['关闭（用系统输入法）', '全键盘', '九宫格']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(tester.widget<LcbDialogShell>(find.byType(LcbDialogShell)).width, 558);
    await tester.tap(find.text('九宫格'));
    await tester.pumpAndSettle();
    expect(find.textContaining('尚未接入'), findsWidgets);
    expect(store.settings.extra.containsKey('remoteKeyboard'), isFalse);
  });

  testWidgets('旧版 bool 聚合搜索配置迁移为三态、不丢设置', (tester) async {
    SharedPreferences.setMockInitialValues({
      'settings': '{"aggregateSearch":true,"platformListLayout":"single"}',
    });
    final store = await AppStore.load();
    expect(store.settings.aggregateSearchMode, 'tvbox');
    expect(store.settings.platformListLayout, 'single');
    // 新键写入后优先于旧键。
    expect(
      store.settings.copyWith(aggregateSearchMode: 'emby').aggregateSearchMode,
      'emby',
    );
  });

  testWidgets('播放页三分组与 1.1.9 同序，文案与开关/弹框形态对齐', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;

    // 分组标题：播放内核 / 播放设置 / 电脑快捷键 / 更多。
    expect(find.text('播放内核'), findsOneWidget);
    expect(find.text('播放设置'), findsOneWidget);
    expect(find.text('电脑快捷键'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);

    // 播放内核组逐行文案（原版副标题一字不差）。
    for (final label in [
      '默认内核',
      '默认解码',
      '内核设置',
      '播放失败自动切换内核',
      '播放失败自动换线路',
      '去除 m3u8 插播广告',
      '播放页按钮样式',
      '播放页按钮布局',
      '浏览器 UA',
      '后台播放',
      '视频走系统代理',
    ]) {
      expect(find.text(label), findsOneWidget, reason: '播放内核缺少 $label');
    }
    expect(find.text('各内核的缓冲、磁盘缓存、渲染器、播放日志'), findsOneWidget);
    expect(find.text('系统没有开代理'), findsOneWidget);

    // 播放设置组关键行与副标题。
    for (final label in [
      '播放手势位置',
      '上下滑动换集',
      '双指滑动换集',
      '弹幕源',
      '默认显示弹幕',
      '屏蔽顶部弹幕',
      '屏蔽底部弹幕',
      '默认倍速',
      '长按倍速',
      '优先字幕',
      '短剧预载',
      '预载时长上限',
      '清理短剧预载缓存',
    ]) {
      expect(find.text(label), findsOneWidget, reason: '播放设置缺少 $label');
    }
    // 电脑快捷键两行。
    expect(find.text('老板键'), findsOneWidget);
    expect(find.text('摸鱼小窗快捷键'), findsOneWidget);
    // 「上下滑动换集」「双指滑动换集」是真实开关（后者依赖前者开启才可操作）。
    for (final key in [
      'lcb_row_vertical_episode_switch',
      'lcb_row_two_finger_episode_switch',
    ]) {
      expect(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.byWidgetPredicate(
            (w) =>
                w is AnimatedContainer &&
                w.constraints?.maxWidth == 50 &&
                w.constraints?.maxHeight == 30,
          ),
        ),
        findsOneWidget,
        reason: '$key 应是一枚占位开关',
      );
    }
    // 「自定义 mpv.conf」「硬解兼容模式」已搬进内核设置子页，播放主列表不重复。
    expect(find.text('自定义 mpv.conf'), findsNothing);
    expect(find.text('硬解兼容模式'), findsNothing);
    // 两条原版说明。
    expect(find.textContaining('每次打开视频、换集都从默认内核开始'), findsOneWidget);
    expect(find.textContaining('按键按键盘上的位置识别'), findsOneWidget);

    // 真开关默认与切换：去除 m3u8 插播广告默认开，点整行写入设置。
    expect(store.settings.m3u8AdFilter, isTrue);
    await tester.tap(find.text('去除 m3u8 插播广告'));
    await tester.pumpAndSettle();
    expect(store.settings.m3u8AdFilter, isFalse);
  });

  testWidgets('播放页按钮布局是子页：清单与播放页真实按钮一致，恢复默认写回设置', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    await tester.ensureVisible(find.text('播放页按钮布局'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放页按钮布局'));
    await tester.pumpAndSettle();

    // 原版是子页，标题右侧是文字动作「恢复默认」，不是图标按钮。
    expect(find.text('播放页按钮布局'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('settings-inline-action')),
      findsOneWidget,
    );
    expect(find.text('恢复默认'), findsOneWidget);

    for (final text in [
      '顶上一排',
      '横屏在标题右边；竖屏在标题下面另起一行',
      '底下一排',
      '进度条下面；竖屏放不下会自动换行',
      '不显示',
      '拖到这里的按钮不出现在播放页',
    ]) {
      expect(find.text(text), findsOneWidget, reason: '按钮布局缺少 $text');
    }

    final top = ['内核', '硬解 / 软解', '片头', '跳过片头片尾', '片尾', '评论', 'AI 诊断'];
    final bottom = [
      '倍速',
      '字幕',
      '比例',
      '画面',
      '信息',
      '投屏',
      '选集',
      '画中画',
      '音量',
      '全屏',
    ];
    // 截图默认收在「不显示」里。
    final hidden = ['截图'];
    for (final label in [...top, ...bottom, ...hidden]) {
      expect(
        find.byKey(Key('lcb_player_button_$label')),
        findsOneWidget,
        reason: '按钮布局缺少 $label',
      );
    }
    double yOf(String label) =>
        tester.getTopLeft(find.byKey(Key('lcb_player_button_$label'))).dy;
    for (var i = 1; i < top.length; i++) {
      expect(yOf(top[i]), greaterThan(yOf(top[i - 1])));
    }
    for (var i = 1; i < bottom.length; i++) {
      expect(yOf(bottom[i]), greaterThan(yOf(bottom[i - 1])));
    }
    expect(yOf(bottom.first), greaterThan(yOf(top.last)));
    expect(yOf(hidden.first), greaterThan(yOf(bottom.last)));
    // 右侧是拖拽把手，不是「还有下一页」的箭头。
    expect(
      find.byIcon(Icons.menu),
      findsNWidgets(top.length + bottom.length + hidden.length),
    );
    expect(find.byIcon(CupertinoIcons.chevron_forward), findsNothing);

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    expect(store.settings.playerButtonLayout.isDefault, isTrue);

    // 先改一次布局，再从页头恢复默认：确认后真写回默认并提示。
    await store.updatePlayerButtonLayout(
      PlayerButtonLayout.normalized(
        top: const [
          'comments',
          'kernel',
          'decoder',
          'intro',
          'skip',
          'diagnose',
        ],
        bottom: const [
          'rate',
          'subtitle',
          'aspect',
          'picture',
          'info',
          'cast',
          'episodes',
          'mini',
          'shot',
          'fullscreen',
        ],
        hidden: const ['outro'],
      ),
    );
    await tester.pumpAndSettle();
    expect(store.settings.playerButtonLayout.hidden, ['outro']);

    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(find.text('恢复默认布局？'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(LcbDialogShell),
        matching: find.text('恢复默认'),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.settings.playerButtonLayout.isDefault, isTrue);
    expect(find.text('已恢复默认布局'), findsOneWidget);
    expect(find.byKey(const Key('lcb_player_button_片尾')), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(find.text('播放设置'), findsOneWidget);
  });

  testWidgets('播放页按钮布局：拖动把手真切顺序，拖进不显示隐藏，还能拖回顶栏', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    await tester.ensureVisible(find.text('播放页按钮布局'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放页按钮布局'));
    await tester.pumpAndSettle();

    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;
    double yOf(String label) =>
        tester.getTopLeft(find.byKey(Key('lcb_player_button_$label'))).dy;
    Finder handleOf(String label) => find.descendant(
      of: find.byKey(Key('lcb_player_button_$label')),
      matching: find.byIcon(Icons.menu),
    );

    Future<void> dragHandleTo(String label, Offset target) async {
      final gesture = await tester.startGesture(
        tester.getCenter(handleOf(label)),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveBy(const Offset(0, 12));
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.moveTo(target);
      await tester.pump(const Duration(milliseconds: 20));
      await gesture.up();
      await tester.pumpAndSettle();
    }

    // 1) 把「倍速」拖到「字幕」下半部 → 底栏前两项变成 字幕、倍速。
    final subtitleRect = tester.getRect(
      find.byKey(const Key('lcb_player_button_字幕')),
    );
    await dragHandleTo(
      '倍速',
      Offset(subtitleRect.center.dx, subtitleRect.bottom - 6),
    );
    expect(store.settings.playerButtonLayout.bottom.take(3).toList(), [
      'subtitle',
      'rate',
      'aspect',
    ]);
    expect(yOf('字幕'), lessThan(yOf('倍速')));

    // 2) 把「评论」拖到「不显示」里截图那一行的下半部 → 顶栏拿掉，排在截图后面。
    final shotRect = tester.getRect(
      find.byKey(const Key('lcb_player_button_截图')),
    );
    await dragHandleTo('评论', Offset(shotRect.center.dx, shotRect.bottom - 8));
    expect(store.settings.playerButtonLayout.hidden, ['shot', 'comments']);
    expect(store.settings.playerButtonLayout.top.contains('comments'), isFalse);

    // 3) 从「不显示」拖回顶栏「片尾」上半部 → 恢复到片尾前面，截图仍留在隐藏区。
    final outroRect = tester.getRect(
      find.byKey(const Key('lcb_player_button_片尾')),
    );
    await dragHandleTo('评论', Offset(outroRect.center.dx, outroRect.top + 8));
    final top = store.settings.playerButtonLayout.top;
    expect(top.indexOf('comments'), top.indexOf('outro') - 1);
    expect(store.settings.playerButtonLayout.hidden, ['shot']);
    expect(yOf('评论'), lessThan(yOf('片尾')));
  });

  testWidgets('播放页解码/按钮样式/倍速等是单选弹框且写回真实设置', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    final store = tester.widget<StoreScope>(find.byType(StoreScope)).notifier!;

    // 默认解码弹框：标题「默认解码方式」，软件解码真写入。
    await tester.tap(find.text('默认解码'));
    await tester.pumpAndSettle();
    expect(find.text('默认解码方式'), findsOneWidget);
    expect(find.text('软件解码'), findsOneWidget);
    await tester.tap(find.text('软件解码'));
    await tester.pumpAndSettle();
    expect(store.settings.decoderMode, 'software');

    // 播放页按钮样式弹框：文字真写入。
    await tester.tap(find.text('播放页按钮样式'));
    await tester.pumpAndSettle();
    expect(find.text('文字'), findsOneWidget);
    await tester.tap(find.text('文字'));
    await tester.pumpAndSettle();
    expect(store.settings.playerButtons, 'text');

    // 优先字幕弹框：原版八项、真写字幕轨偏好。
    await tester.tap(find.text('优先字幕'));
    await tester.pumpAndSettle();
    final dialog = find.byType(Dialog);
    expect(dialog, findsOneWidget);
    for (final label in [
      '跟随片源',
      '简体中文',
      '繁體中文',
      '中文（简繁皆可）',
      'English',
      '日本語',
      '한국어',
      '关闭字幕',
    ]) {
      expect(
        find.descendant(of: dialog, matching: find.text(label)),
        findsOneWidget,
        reason: '字幕弹框缺少 $label',
      );
    }
    await tester.tap(find.descendant(of: dialog, matching: find.text('日本語')));
    await tester.pumpAndSettle();
    expect(store.settings.subtitlePref, 'ja');
  });

  testWidgets('播放页说明文字自适应内容区宽度，不被写死的 760 卡住换行', (tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);

    final note = find.text(
      '每次打开视频、换集都从默认内核开始。播放页临时选的内核只对当前播放有效；'
      '自动切换只在打开失败时按 MPV → ExoPlayer → MDK 依次尝试这一集。',
    );
    expect(note, findsOneWidget);
    await tester.ensureVisible(note);
    await tester.pumpAndSettle();

    // 1920 宽窗口内容区远大于 760：说明文字应铺满可用宽度。
    // 旧实现写死 maxWidth=760，末尾几个字被挤到第二行，右侧却留大片空白。
    expect(tester.getSize(note).width, greaterThan(760));
  });

  Future<void> openKernelSettings(WidgetTester tester) async {
    await _pumpApp(tester, height: 2600);
    await _openPlayback(tester);
    await tester.ensureVisible(find.text('内核设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内核设置'));
    await tester.pumpAndSettle();
  }

  testWidgets('内核设置是子页：电脑/MPV/MDK 三组与逐行文案对齐', (tester) async {
    await openKernelSettings(tester);

    expect(find.text('内核设置'), findsOneWidget);
    for (final label in [
      '改动对之后打开的视频生效，正在播放的需要重新打开。',
      '电脑',
      '画面直出',
      '硬解兼容模式',
      'MPV',
      '最大缓冲大小',
      '最大缓冲时长',
      '视频渲染器',
      '自定义 mpv.conf',
      '播放日志',
      '导出播放日志',
      'MDK',
    ]) {
      expect(find.text(label), findsWidgets, reason: '内核设置缺少 $label');
    }
    // 原来是弹框，现在整页都是子页内容，不该再有一个 Dialog。
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('内核设置：画面直出是关闭态占位开关，点击只提示不伪装开启', (tester) async {
    await openKernelSettings(tester);

    final title = find.text('画面直出');
    expect(title, findsOneWidget);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();

    // 这一行右侧是 50×30 的自绘开关（不是原来的点击箭头）。
    final row = find.ancestor(
      of: title,
      matching: find.byWidgetPredicate(
        (w) => w is Row && w.children.any((c) => c is Expanded),
      ),
    );
    final offSwitch = find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (w) =>
            w is AnimatedContainer &&
            w.constraints?.maxWidth == 50 &&
            w.constraints?.maxHeight == 30,
      ),
    );
    expect(offSwitch, findsOneWidget, reason: '画面直出应是一枚开关');

    // 点击占位开关：弹提示，但开关保持关闭，绝不伪装成已开启。
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(find.textContaining('画面直出尚未接入'), findsWidgets);
    final stillOff = find.descendant(
      of: row,
      matching: find.byWidgetPredicate(
        (w) =>
            w is AnimatedContainer &&
            w.constraints?.maxWidth == 50 &&
            w.constraints?.maxHeight == 30,
      ),
    );
    expect(stillOff, findsOneWidget);
  });

  testWidgets('内核设置：缓冲大小/时长滑块写真设置，渲染器单选诚实提示', (tester) async {
    await openKernelSettings(tester);

    // 缓冲大小：拉到 1000 MB 终点并保存。
    await tester.ensureVisible(find.text('最大缓冲大小').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('最大缓冲大小').first);
    await tester.pumpAndSettle();
    expect(find.text('最大缓冲大小'), findsWidgets);
    expect(find.text('50 MB'), findsOneWidget);
    expect(find.text('1000 MB'), findsOneWidget);
    expect(find.text('缓冲占用的是内存。内存小的设备（电视盒子等）设得太大可能被系统杀掉后台。'), findsOneWidget);
    final slider = find.byKey(const Key('lcb_slider_dialog_slider'));
    final box = tester.getRect(slider);
    // CupertinoSlider 走横向拖动（原版交互），且只从圆钮命中；从 400 MB
    // 对应的圆钮位置向右拖，把缓冲大小拉高。
    const fraction = (400 - 50) / (1000 - 50);
    final thumb = Offset(
      box.left + 22 + fraction * (box.width - 44),
      box.center.dy,
    );
    await tester.dragFrom(thumb, Offset(box.width * 0.3, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lcb_slider_dialog_confirm')));
    await tester.pumpAndSettle();
    expect((await AppStore.load()).settings.mpvMaxBufferMB, greaterThan(400));

    // 缓冲时长：确认写回。
    await tester.ensureVisible(find.text('最大缓冲时长').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('最大缓冲时长').first);
    await tester.pumpAndSettle();
    expect(find.text('缓冲大小和缓冲时长先到哪个就停在哪个。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lcb_slider_dialog_confirm')));
    await tester.pumpAndSettle();
    expect(
      (await AppStore.load()).settings.mpvMaxBufferSeconds,
      greaterThanOrEqualTo(10),
    );

    // 渲染器：gpu-next 选中写偏好，并提示 libmpv 未编入。
    await tester.ensureVisible(find.text('视频渲染器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('视频渲染器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('gpu-next'));
    await tester.pumpAndSettle();
    expect((await AppStore.load()).settings.mpvRenderer, 'gpu-next');
    expect(find.textContaining('没有编入 gpu-next'), findsOneWidget);
  });

  testWidgets('内核设置：mpv.conf 多行弹框与播放日志动作弹框', (tester) async {
    await openKernelSettings(tester);

    await tester.ensureVisible(find.text('自定义 mpv.conf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义 mpv.conf'));
    await tester.pumpAndSettle();
    expect(find.textContaining('一行一个，写法同 mpv.conf'), findsOneWidget);
    expect(find.byKey(const Key('lcb_text_area_dialog_field')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('lcb_text_area_dialog_field')),
      'hwdec=no',
    );
    await tester.tap(find.byKey(const Key('lcb_text_area_dialog_confirm')));
    await tester.pumpAndSettle();
    expect((await AppStore.load()).settings.mpvConfig, 'hwdec=no');

    await tester.ensureVisible(find.text('导出播放日志').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出播放日志').first);
    await tester.pumpAndSettle();
    expect(find.text('MPV 播放日志'), findsOneWidget);
    expect(find.text('导出全部日志（zip）'), findsOneWidget);
    expect(find.text('清空日志'), findsOneWidget);
  });
  testWidgets('网页端子页：开关启停常驻服务，运行时显示地址、6 位访问码、二维码与说明', (tester) async {
    await TvLanHost.instance.stop();
    final fake = _FakeWebServer(
      Uri.parse('http://192.168.31.156:8765/?token=token123'),
    );
    TvLanHost.debugServerOverride = fake;
    addTearDown(() async {
      await TvLanHost.instance.stop();
      TvLanHost.debugServerOverride = null;
    });

    await _openWebPage(tester);
    expect(find.text('网页端'), findsWidgets);
    expect(find.text('开启网页服务'), findsOneWidget);
    expect(find.byKey(const Key('tv_web_toggle')), findsOneWidget);
    expect(find.byKey(const Key('tv_web_intro')), findsOneWidget);
    expect(
      find.textContaining('开启后，同一局域网里的电脑可以用浏览器打开下面的地址'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('tv_web_card')), findsNothing);
    expect(find.byKey(const Key('tv_web_qr')), findsNothing);
    expect(find.byKey(const Key('tv_web_bullets')), findsNothing);
    // 开关行与扫码控制页一致：66 高。
    expect(
      tester.getSize(find.byKey(const Key('tv_web_toggle'))).height,
      66,
    );

    await tester.tap(find.byKey(const Key('tv_web_toggle')));
    await tester.pumpAndSettle();

    expect(fake.ports, [8765]);
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isTrue);
    expect(find.byKey(const Key('tv_web_card')), findsOneWidget);
    expect(find.text('在电脑浏览器里打开'), findsOneWidget);
    expect(find.text('http://192.168.31.156:8765'), findsOneWidget);
    expect(find.text('访问码'), findsOneWidget);
    expect(find.text('401 297'), findsOneWidget);
    expect(find.text('平板或另一台手机可以直接扫码打开'), findsOneWidget);

    expect(
      tester.widget(find.byKey(const Key('tv_web_qr'))),
      isA<QrImageView>(),
    );
    expect(tester.getSize(find.byKey(const Key('tv_web_qr'))), const Size(160, 160));
    final codeText = tester.widget<Text>(find.byKey(const Key('tv_web_code')));
    expect(codeText.style?.fontSize, 46);
    expect(codeText.style?.fontWeight, FontWeight.w800);
    final addressText = tester.widget<Text>(
      find.text('http://192.168.31.156:8765'),
    );
    expect(addressText.style?.fontSize, 20);
    expect(addressText.style?.color, LcbColors.primaryDim);

    for (final line in const [
      '使用期间请让本应用停留在前台、不要锁屏',
      '视频经由手机转发给电脑，会占用手机的网络和电量。',
      '浏览器能播放的格式比手机少',
      '访问码每次开启都会更换；连续输错多次也会自动更换。',
    ]) {
      expect(find.textContaining(line), findsOneWidget);
    }

    // 再点一次开关：停服并回到空闲态，只留开关与说明。
    await tester.tap(find.byKey(const Key('tv_web_toggle')));
    await tester.pumpAndSettle();
    expect(fake.stops, 1);
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isFalse);
    expect(find.byKey(const Key('tv_web_card')), findsNothing);
    expect(find.byKey(const Key('tv_web_bullets')), findsNothing);
  });

  testWidgets('网页端子页：点地址复制到剪贴板并提示，访问码轮换后刷新显示，宽窄屏同款', (tester) async {
    await TvLanHost.instance.stop();
    final fake = _FakeWebServer(
      Uri.parse('http://192.168.31.156:8765/?token=token123'),
    );
    TvLanHost.debugServerOverride = fake;
    addTearDown(() async {
      await TvLanHost.instance.stop();
      TvLanHost.debugServerOverride = null;
    });
    await TvLanHost.instance.start(
      TvLanMode.web,
      bindAddress: InternetAddress.loopbackIPv4,
    );

    String? copied;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await _openWebPage(tester);
    await tester.tap(find.byKey(const Key('tv_web_url')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(copied, 'http://192.168.31.156:8765');
    expect(find.text('地址已复制'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    // 连续输错触发轮换后，宿主通知设置页刷新访问码。
    fake.code = '654321';
    fake.onAccessCodeChanged?.call();
    await tester.pump();
    expect(find.text('654 321'), findsOneWidget);
    expect(find.text('401 297'), findsNothing);

    // 宽屏与窄屏共用同一套尺寸：二维码 160、访问码 46、地址 20。
    // Shell 卸载会停掉它持有的常驻服务，重建前重新开启。
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await TvLanHost.instance.start(
      TvLanMode.web,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    await _openWebPage(tester, width: 1280, height: 900);
    expect(find.byKey(const Key('tv_web_card')), findsOneWidget);
    expect(tester.getSize(find.byKey(const Key('tv_web_qr'))), const Size(160, 160));
    expect(
      tester.widget<Text>(find.byKey(const Key('tv_web_code'))).style?.fontSize,
      46,
    );
    expect(
      tester
          .widget<Text>(find.text('http://192.168.31.156:8765'))
          .style
          ?.fontSize,
      20,
    );
    expect(find.text('654 321'), findsOneWidget);
  });

}

class _FakeControlServer extends TvLanPairingServer {
  _FakeControlServer(this.fixedUri) : super(deviceName: '测试电视');

  final Uri fixedUri;

  @override
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
    String? token,
  }) async => fixedUri;

  @override
  Future<void> stop() async {}
}

class _FakeLanControlServer extends _FakeControlServer {
  _FakeLanControlServer(super.fixedUri);

  @override
  List<String> get addresses => const ['192.168.1.8'];
}

class _FakeInputServer extends _FakeLanControlServer {
  _FakeInputServer(super.fixedUri);

  int starts = 0;
  int stops = 0;
  bool connected = false;

  @override
  bool get hasInputClient => connected;

  @override
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
    String? token,
  }) async {
    starts++;
    return super.start(mode: mode, bindAddress: bindAddress, port: port);
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}


class _FakeWebServer extends TvLanPairingServer {
  _FakeWebServer(this.fixedUri) : super(deviceName: '测试电视');

  final Uri fixedUri;
  final List<int> ports = [];
  int stops = 0;
  String code = '401297';

  @override
  String get accessCode => code;

  @override
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
    String? token,
  }) async {
    ports.add(port);
    return fixedUri;
  }

  @override
  Future<void> stop() async {
    stops++;
  }
}
