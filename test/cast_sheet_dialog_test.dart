import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/core/theme.dart';
import 'package:lai_cui_ba/services/cast/dlna.dart';
import 'package:lai_cui_ba/services/system_cast.dart';
import 'package:lai_cui_ba/ui/widgets/cast_sheet.dart';

void main() {
  Future<void> openCastSheet(
    WidgetTester tester,
    Future<DlnaDevice?> Function(BuildContext context) open, {
    bool settle = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildBclTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // 搜索中的转圈是无限动画，不能 pumpAndSettle。
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('投屏弹框对齐原版分组、重新搜索行与无 Wi-Fi 提示', (tester) async {
    var calls = 0;
    await openCastSheet(
      tester,
      (context) => showCastSheet(
        context,
        discovery: ({Duration timeout = const Duration(seconds: 3)}) async {
          calls++;
          return const [];
        },
        hasLan: () async => false,
      ),
    );

    expect(find.text('投屏'), findsOneWidget);
    expect(find.text('DLNA 设备'), findsOneWidget);
    expect(find.text('重新搜索'), findsOneWidget);
    expect(
      find.text('手机没有连接 Wi-Fi，找不到同一局域网里的电视'),
      findsOneWidget,
    );
    expect(calls, 1);

    await tester.tap(find.text('重新搜索'));
    await tester.pumpAndSettle();
    expect(calls, 2);
  });

  testWidgets('有局域网无设备显示原版提示，重新搜索可选择真实设备', (tester) async {
    var round = 0;
    late Future<DlnaDevice?> selected;
    const device = DlnaDevice(
      name: '客厅电视',
      location: 'http://192.168.1.9:1900/desc.xml',
      controlUrl: 'http://192.168.1.9:9090/control',
    );

    await openCastSheet(
      tester,
      (context) => selected = showCastSheet(
        context,
        discovery: ({Duration timeout = const Duration(seconds: 3)}) async {
          round++;
          return round == 1 ? const [] : const [device];
        },
        hasLan: () async => true,
      ),
    );

    expect(
      find.text(
        '没有找到设备。请确认电视/盒子和手机连着同一个 Wi-Fi，并已打开 DLNA（多屏互动、无线投屏）功能。',
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('重新搜索'));
    await tester.pumpAndSettle();
    expect(find.text('客厅电视'), findsOneWidget);

    await tester.tap(find.text('客厅电视'));
    await tester.pumpAndSettle();
    expect(await selected, device);
  });

  testWidgets('搜索中显示正在搜索与电视直连说明，安卓端可打开系统投屏', (
    tester,
  ) async {
    addTearDown(() => SystemCast.openerOverride = null);
    final pending = Completer<List<DlnaDevice>>();
    var opened = false;
    SystemCast.openerOverride = () async {
      opened = true;
      return false;
    };

    late Future<DlnaDevice?> selected;
    await openCastSheet(
      tester,
      (context) => selected = showCastSheet(
        context,
        discovery: ({Duration timeout = const Duration(seconds: 3)}) =>
            pending.future,
        hasLan: () async => true,
        showSystemCast: true,
      ),
      settle: false,
    );

    expect(find.text('正在搜索...'), findsOneWidget);
    expect(
      find.text('电视直接播放视频地址，手机可以锁屏或去做别的事。'),
      findsOneWidget,
    );
    expect(find.text('系统投屏（屏幕镜像）'), findsOneWidget);
    expect(
      find.text('把整个手机屏幕镜像到支持 Miracast / 小米投屏的电视上，画面和声音跟手机同步。'),
      findsOneWidget,
    );

    await tester.tap(find.text('系统投屏（屏幕镜像）'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(opened, true);
    expect(
      find.text('没有找到系统投屏入口，请在手机控制中心里打开“投屏”'),
      findsOneWidget,
    );

    SystemCast.openerOverride = () async => true;
    await tester.tap(find.text('系统投屏（屏幕镜像）'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(await selected, isNull);

    if (!pending.isCompleted) pending.complete(const []);
    await tester.pumpAndSettle();
  });
}
