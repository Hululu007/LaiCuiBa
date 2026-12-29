import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/core/theme.dart'
    show LcbColors, lightPalette, darkPalette;
import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/services/store.dart';
import 'package:lai_cui_ba/services/user_agreement.dart'
    show
        UserAgreementStore,
        kAgreementAcceptedKey,
        kUserAgreementVersion;
import 'package:lai_cui_ba/ui/pages/search_page.dart';
import 'package:lai_cui_ba/ui/shell.dart' show Shell;
import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart'
    show LcbDialogButton;
import 'package:lai_cui_ba/ui/widgets/user_agreement_gate.dart'
    show UserAgreementGate;

class _RecordingAgreementStore extends UserAgreementStore {
  int acceptCalls = 0;

  @override
  Future<void> accept() async {
    acceptCalls++;
    await super.accept();
  }
}

Future<AppStore> _pumpGate(
  WidgetTester tester, {
  required _RecordingAgreementStore agreementStore,
  required List<String> exits,
  Size size = const Size(1080, 1400),
  bool failExit = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final store = await AppStore.load();
  await tester.pumpWidget(
    LcbApp(
      store: store,
      initialAgreementAccepted: false,
      agreementStore: agreementStore,
      agreementExit: () async {
        exits.add('exit');
        if (failExit) throw StateError('exit failed');
      },
    ),
  );
  await tester.pump();
  return store;
}

bool _acceptEnabled(WidgetTester tester) => tester
        .widget<LcbDialogButton>(find.byKey(const Key('user_agreement_accept')))
        .onPressed !=
    null;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('协议版本按日期写入 agreementAccepted，旧版本视为未阅读', () async {
    const gate = UserAgreementStore();
    expect(await gate.isAccepted(), isFalse);

    await gate.accept();
    expect(await gate.isAccepted(), isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kAgreementAcceptedKey), kUserAgreementVersion);

    await prefs.setString(kAgreementAcceptedKey, '2020-01-01');
    expect(await gate.isAccepted(), isFalse);
  });

  testWidgets('首次启动强制读完协议才解锁同意，接受后写入版本并进入主壳',
      (tester) async {
    final agreementStore = _RecordingAgreementStore();
    final exits = <String>[];
    await _pumpGate(tester, agreementStore: agreementStore, exits: exits);

    expect(find.byType(Shell), findsOneWidget);
    expect(find.text('用户协议'), findsOneWidget);
    expect(find.text('最后更新：$kUserAgreementVersion'), findsOneWidget);
    expect(find.text('1. 接受条款'), findsOneWidget);
    expect(find.text('9. 协议变更'), findsOneWidget);
    expect(find.text('不同意并退出'), findsOneWidget);
    expect(find.text('同意并继续'), findsOneWidget);
    expect(_acceptEnabled(tester), isFalse, reason: '未读完协议不应能同意');

    await tester.drag(
      find.byKey(const Key('user_agreement_scroll')),
      const Offset(0, -12000),
    );
    await tester.pumpAndSettle();
    expect(_acceptEnabled(tester), isTrue, reason: '滚到末尾应解锁同意');

    await tester.tap(find.byKey(const Key('user_agreement_accept')));
    await tester.pumpAndSettle();

    expect(agreementStore.acceptCalls, 1);
    expect(find.byType(Shell), findsOneWidget);
    expect(find.byType(UserAgreementGate), findsNothing);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kAgreementAcceptedKey), kUserAgreementVersion);
    expect(exits, isEmpty);
  });

  testWidgets('不同意并退出调用退出动作且不写入已接受', (tester) async {
    final agreementStore = _RecordingAgreementStore();
    final exits = <String>[];
    await _pumpGate(tester, agreementStore: agreementStore, exits: exits);

    await tester.tap(find.byKey(const Key('user_agreement_decline')));
    await tester.pump();
    // 防重入：退出流程发起后再点一次不应重复关窗/退出。
    await tester.tap(find.byKey(const Key('user_agreement_decline')));
    await tester.pump();

    expect(exits, ['exit']);
    expect(agreementStore.acceptCalls, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(kAgreementAcceptedKey), isNull);
    expect(find.byType(UserAgreementGate), findsOneWidget);
  });

  testWidgets('退出动作异步失败被门禁吞掉，不成为未捕获异常', (tester) async {
    final exits = <String>[];
    await _pumpGate(
      tester,
      agreementStore: _RecordingAgreementStore(),
      exits: exits,
      failExit: true,
    );

    await tester.tap(find.byKey(const Key('user_agreement_decline')));
    await tester.pump();

    expect(exits, ['exit']);
    expect(find.byType(UserAgreementGate), findsOneWidget);
  });

  testWidgets('协议页屏蔽 Ctrl+K，接受后停在首页而不是搜索页', (tester) async {
    final agreementStore = _RecordingAgreementStore();
    final exits = <String>[];
    await _pumpGate(tester, agreementStore: agreementStore, exits: exits);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
    await tester.pump();

    expect(find.byType(SearchPage), findsNothing);
    expect(find.byType(UserAgreementGate), findsOneWidget);

    await tester.drag(
      find.byKey(const Key('user_agreement_scroll')),
      const Offset(0, -12000),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('user_agreement_accept')));
    await tester.pumpAndSettle();

    expect(find.byType(UserAgreementGate), findsNothing);
    expect(find.byType(SearchPage), findsNothing);
  });

  testWidgets('协议只在首页显示，侧栏可切换且切走不写入已接受', (tester) async {
    final agreementStore = _RecordingAgreementStore();
    await _pumpGate(tester, agreementStore: agreementStore, exits: []);

    expect(find.byType(UserAgreementGate), findsOneWidget);

    await tester.tap(find.text('设置').first);
    await tester.pumpAndSettle();
    expect(find.byType(UserAgreementGate), findsNothing);
    expect(find.text('同意并继续'), findsNothing);
    expect(agreementStore.acceptCalls, 0);
    expect(
      (await SharedPreferences.getInstance())
          .getString(kAgreementAcceptedKey),
      isNull,
    );

    await tester.tap(find.text('首页').first);
    await tester.pumpAndSettle();
    expect(find.byType(UserAgreementGate), findsOneWidget);
  });

  testWidgets('手机底部导航切走再回首页仍显示协议且不写入已接受', (tester) async {
    final agreementStore = _RecordingAgreementStore();
    await _pumpGate(
      tester,
      agreementStore: agreementStore,
      exits: [],
      size: const Size(390, 844),
    );

    expect(find.byKey(const ValueKey('shell-bottom-nav')), findsOneWidget);
    expect(find.byType(UserAgreementGate), findsOneWidget);

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.byType(UserAgreementGate), findsNothing);
    expect(agreementStore.acceptCalls, 0);

    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(find.byType(UserAgreementGate), findsOneWidget);
    expect(
      (await SharedPreferences.getInstance())
          .getString(kAgreementAcceptedKey),
      isNull,
    );
  });

  testWidgets('协议卡片内边距与底部 1:2 按钮分宽对齐 1.1.9', (tester) async {
    await _pumpGate(
      tester,
      agreementStore: _RecordingAgreementStore(),
      exits: [],
    );

    final dateCard = tester.widget<Container>(
      find.ancestor(
        of: find.text('最后更新：$kUserAgreementVersion'),
        matching: find.byType(Container),
      ).first,
    );
    expect(dateCard.padding, const EdgeInsets.fromLTRB(22, 15, 22, 15));
    expect(
      tester
          .widget<Text>(find.text('最后更新：$kUserAgreementVersion'))
          .style!
          .fontWeight,
      FontWeight.w600,
    );

    final sectionCard = tester.widget<Container>(
      find.ancestor(
        of: find.text('1. 接受条款'),
        matching: find.byType(Container),
      ).first,
    );
    expect(sectionCard.padding, const EdgeInsets.fromLTRB(22, 20, 22, 20));

    // 页面底色必须是白色 surface，才能与 dialogGroup 卡片形成可见对比。
    final scaffold = tester.widget<Scaffold>(
      find.ancestor(
        of: find.byKey(const Key('user_agreement_scroll')),
        matching: find.byType(Scaffold),
      ).first,
    );
    expect(scaffold.backgroundColor, LcbColors.surface);
    final cardColor = (sectionCard.decoration! as BoxDecoration).color;
    expect(cardColor, LcbColors.dialogGroup);
    expect(cardColor, isNot(scaffold.backgroundColor));

    final decline = tester.getRect(
      find.byKey(const Key('user_agreement_decline')),
    );
    final accept = tester.getRect(
      find.byKey(const Key('user_agreement_accept')),
    );
    expect(decline.height, 50);
    expect(accept.height, 50);
    expect(accept.width / decline.width, closeTo(2.0, 0.02));
  });

  testWidgets('手机窄屏两按钮等宽不折行，且不叠加首页分类悬浮按钮',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final store = await AppStore.load();
    await tester.pumpWidget(
      LcbApp(
        store: store,
        initialAgreementAccepted: false,
        agreementStore: _RecordingAgreementStore(),
        agreementExit: () async {},
      ),
    );
    await tester.pump();

    final decline = tester.getRect(
      find.byKey(const Key('user_agreement_decline')),
    );
    final accept = tester.getRect(
      find.byKey(const Key('user_agreement_accept')),
    );
    expect(decline.width, closeTo(accept.width, 1.0));
    expect(decline.width, greaterThan(140));
    expect(
      tester
          .widget<LcbDialogButton>(find.byKey(const Key('user_agreement_decline')))
          .fontSize,
      14,
    );
    for (final (key, label) in const [
      ('user_agreement_decline', '不同意并退出'),
      ('user_agreement_accept', '同意并继续'),
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byKey(Key(key)),
          matching: find.text(label),
        ),
      );
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: paragraph.text.toPlainText().length,
        ),
      );
      expect(
        boxes.map((box) => box.top).toSet().length,
        1,
        reason: '手机窄屏「$label」按钮文字不应折行',
      );
    }
    expect(find.byKey(const ValueKey('home-category-fab')), findsNothing);
    expect(find.byType(UserAgreementGate), findsOneWidget);
  });

  testWidgets('门禁标题与按钮随深浅主题和自定义强调色联动', (tester) async {
    tester.view.physicalSize = const Size(1080, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => LcbColors.applyTheme());

    void expectThemeColors({
      required Color acceptFill,
      required Color textColor,
    }) {
      final accept = tester.widget<LcbDialogButton>(
        find.byKey(const Key('user_agreement_accept')),
      );
      final decline = tester.widget<LcbDialogButton>(
        find.byKey(const Key('user_agreement_decline')),
      );
      expect(accept.fill, acceptFill);
      expect(decline.fill, LcbColors.dialogField);
      expect(decline.foreground, LcbColors.dialogTitle);
      expect(tester.widget<Text>(find.text('用户协议')).style!.color, textColor);
    }

    final store = await AppStore.load();
    await tester.pumpWidget(
      LcbApp(store: store, initialAgreementAccepted: false),
    );
    await tester.pump();

    // 默认浅色：断言浅色板的具体色值。
    expectThemeColors(
      acceptFill: lightPalette.primaryDim,
      textColor: lightPalette.text,
    );

    // 经 store 更新驱动整条 _onStoreChanged → buildBclTheme 联动链路。
    await store.updateSettings(store.settings.copyWith(themeMode: 'dark'));
    await tester.pump();
    expect(LcbColors.isDark, isTrue);
    expectThemeColors(
      acceptFill: darkPalette.primaryDim,
      textColor: darkPalette.text,
    );
    expect(darkPalette.primaryDim, isNot(lightPalette.primaryDim));

    const accent = 0xFF00A8FF;
    await store.updateSettings(
      store.settings.copyWith(themeMode: 'dark', customAccent: accent),
    );
    await tester.pump();
    final expectedDarkAccent = darkPalette.withAccent(accent);
    expect(expectedDarkAccent.primaryDim, isNot(darkPalette.primaryDim));
    expectThemeColors(
      acceptFill: expectedDarkAccent.primaryDim,
      textColor: expectedDarkAccent.text,
    );

    await store.updateSettings(
      store.settings.copyWith(themeMode: 'light', customAccent: accent),
    );
    await tester.pump();
    final expectedLightAccent = lightPalette.withAccent(accent);
    expect(expectedLightAccent.primaryDim, isNot(lightPalette.primaryDim));
    expectThemeColors(
      acceptFill: expectedLightAccent.primaryDim,
      textColor: expectedLightAccent.text,
    );
  });
}
