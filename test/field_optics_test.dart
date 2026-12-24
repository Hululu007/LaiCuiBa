// 桌面端输入框垂直补偿：只有带前缀图标的 LcbDialogField 需要下移，
// 普通输入框与搜索框保持原样（Android 一律不位移）。
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/widgets/lcb_dialog_shell.dart';
import 'package:lai_cui_ba/ui/widgets/search_field.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(
    body: Center(child: SizedBox(width: 300, child: child)),
  ),
);

/// 在指定目标平台下执行用例；`debugDefaultTargetPlatformOverride` 必须在用例体内
/// 复位，否则测试框架会在收尾校验中报 debug 变量被改动。
Future<void> _onPlatform(
  TargetPlatform platform,
  Future<void> Function() body,
) async {
  debugDefaultTargetPlatformOverride = platform;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// 输入框文字区相对输入框外框中线的垂直位移：口径取自 `TextField` 的渲染盒，
/// 它包含 `LcbFieldOptics.nudgeText` 施加的绘制平移（布局框本身不变）。
double _textShift(WidgetTester tester, Finder field) {
  final box = tester.getRect(field);
  final text = tester.getCenter(find.byType(TextField));
  return text.dy - box.center.dy;
}

void main() {
  testWidgets('Windows：带图标的 LcbDialogField 文字下移 3px，图标仍居中', (tester) async {
    await _onPlatform(TargetPlatform.windows, () async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          LcbDialogField(
            controller: controller,
            hint: '名称（如：某某接口）',
            icon: CupertinoIcons.at,
          ),
        ),
      );
      await tester.pump();

      final field = find.byType(LcbDialogField);
      final box = tester.getRect(field);
      expect(
        _textShift(tester, field),
        closeTo(3, 0.01),
        reason: '前缀图标与输入行按基线对齐，Windows 上汉字偏上 3px',
      );
      expect(
        tester.getCenter(find.byIcon(CupertinoIcons.at)).dy,
        closeTo(box.center.dy, 0.5),
        reason: '前缀图标需反向抵消位移，保持输入框中线',
      );
    });
  });

  testWidgets('Android：带图标的 LcbDialogField 文字不位移', (tester) async {
    await _onPlatform(TargetPlatform.android, () async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          LcbDialogField(
            controller: controller,
            hint: '名称（如：某某接口）',
            icon: CupertinoIcons.at,
          ),
        ),
      );
      await tester.pump();

      final field = find.byType(LcbDialogField);
      final box = tester.getRect(field);
      expect(_textShift(tester, field), closeTo(0, 0.01));
      expect(
        tester.getCenter(find.byIcon(CupertinoIcons.at)).dy,
        closeTo(box.center.dy, 0.5),
      );
    });
  });

  testWidgets('Windows：不带图标的 LcbDialogField（多行粘贴框）不位移', (tester) async {
    await _onPlatform(TargetPlatform.windows, () async {
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        _host(
          LcbDialogField(
            controller: controller,
            hint: '粘贴配置内容',
            maxLines: 8,
            height: 190,
          ),
        ),
      );
      await tester.pump();

      expect(
        _textShift(tester, find.byType(LcbDialogField)),
        closeTo(0, 0.01),
        reason: '没有前缀图标时输入行本来就居中，不能跟着下移',
      );
    });
  });

  testWidgets('Windows：LcbSearchField 文字不位移', (tester) async {
    await _onPlatform(TargetPlatform.windows, () async {
      String query = '';
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, setState) => LcbSearchField(
              query: query,
              hintText: '搜索',
              onChanged: (value) => setState(() => query = value),
            ),
          ),
        ),
      );
      await tester.pump();

      final field = find.byType(LcbSearchField);
      final box = tester.getRect(field);
      expect(
        _textShift(tester, field),
        closeTo(0, 0.01),
        reason: '16px 搜索框在 Windows 上墨迹本就在中线附近，不需要位移',
      );
      expect(
        tester.getCenter(find.byIcon(CupertinoIcons.search)).dy,
        closeTo(box.center.dy, 0.5),
      );
    });
  });

  testWidgets('Android：LcbSearchField 文字不位移', (tester) async {
    await _onPlatform(TargetPlatform.android, () async {
      await tester.pumpWidget(
        _host(
          LcbSearchField(query: '', hintText: '搜索', onChanged: (_) {}),
        ),
      );
      await tester.pump();

      expect(_textShift(tester, find.byType(LcbSearchField)), closeTo(0, 0.01));
    });
  });

  testWidgets('文字位移不改变输入框外框高度', (tester) async {
    Future<double> heightOn(TargetPlatform platform) async {
      double height = 0;
      await _onPlatform(platform, () async {
        final controller = TextEditingController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _host(
            LcbDialogField(
              controller: controller,
              hint: '名称',
              icon: CupertinoIcons.at,
            ),
          ),
        );
        await tester.pump();
        height = tester.getSize(find.byType(LcbDialogField)).height;
      });
      return height;
    }

    final android = await heightOn(TargetPlatform.android);
    final windows = await heightOn(TargetPlatform.windows);
    expect(windows, closeTo(android, 0.01));
  });
}
