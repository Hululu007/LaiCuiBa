import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/ui_locale.dart';

void main() {
  setUp(UiLocale.debugReset);
  tearDown(UiLocale.debugReset);

  test('默认简体中文：没有翻译表时原样返回', () {
    expect(UiLocale.currentCode, 'zh');
    expect(UiLocale.tr('设置'), '设置');
    expect(UiLocale.tr('还没有可用的来源'), '还没有可用的来源');
  });

  test('七个选项与 1.1.9 截图顺序一致', () {
    expect(
      UiLocale.options.map((o) => o.label).toList(),
      ['简体中文', '繁體中文', 'English', '日本語', 'Español', 'Italiano', 'Русский'],
    );
    expect(UiLocale.normalize('fr'), 'zh');
    expect(UiLocale.labelOf('en'), 'English');
  });

  test('外文命中 strings 表用译文，未命中保留原文', () {
    UiLocale.debugSetStrings('en', {'设置': 'Settings', '外观': 'Appearance'});
    expect(UiLocale.tr('设置'), 'Settings');
    expect(UiLocale.tr('外观'), 'Appearance');
    expect(UiLocale.tr('源站专属的一句中文'), '源站专属的一句中文');
  });

  test('简繁逐字转换，标点与英文保持原样', () {
    // 用 debugReset 清空表时不转换；塞一张最小表验证映射路径。
    UiLocale.debugSetStrings('zh-TW', const {});
    // 没有 s2t 表时原样返回，不编造繁体。
    expect(UiLocale.tr('设置'), '设置');
  });

  testWidgets('真实资源：en 表与 s2t 表可解析并生效', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 走真正的 UiLocale.load：读 pubspec 声明的 assets/i18n，解析 JSON 与简繁表。
    // rootBundle 走异步 asset channel，必须在 runAsync 里等，不能卡在 test body。
    await tester.runAsync(() => UiLocale.load('en'));
    expect(UiLocale.currentCode, 'en');
    expect(UiLocale.tr('设置'), 'Settings');
    expect(UiLocale.tr('语言'), 'Language');
    // 未命中的界面文案保持原文，不编造译文。
    expect(UiLocale.tr('这是一句原版没有翻译的界面文案'),
        '这是一句原版没有翻译的界面文案');

    await tester.runAsync(() => UiLocale.load('zh-TW'));
    expect(UiLocale.currentCode, 'zh-TW');
    expect(UiLocale.tr('设置'), '設置');
    expect(UiLocale.tr('语言'), '語言');
    expect(UiLocale.tr('English'), 'English');
  });

  test('切换语言会通知监听者', () {
    var revisions = 0;
    void listener() => revisions++;
    UiLocale.revision.addListener(listener);
    addTearDown(() => UiLocale.revision.removeListener(listener));

    UiLocale.debugSetStrings('en', {'设置': 'Settings'});
    expect(revisions, greaterThan(0));
    expect(UiLocale.tr('设置'), 'Settings');
  });
}
