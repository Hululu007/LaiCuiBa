import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/node_channel.dart';
import 'package:lai_cui_ba/ui/pages/settings_page.dart';

void main() {
  Map<String, dynamic> nodeState({
    required bool installed,
    bool supported = true,
  }) =>
      {
        'installed': installed,
        'abi': 'arm64-v8a',
        'supported': supported,
        'version': '18.20.4',
        'size': 62475584,
        'running': false,
        'error': null,
      };

  Future<int> pumpAndTap(WidgetTester tester, Map<String, dynamic> state) async {
    var downloads = 0;
    final channel = NodeChannel(
      invoke: <T>(method, [args]) async {
        if (method == 'state') return state as T;
        throw UnsupportedError(method);
      },
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: nodeRuntimeSection(
          channel: channel,
          download: () async {
            downloads++;
            return channel.state();
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Node.js 运行环境'));
    await tester.pumpAndSettle();
    return downloads;
  }

  testWidgets('已安装时点运行环境行不再重复下载', (tester) async {
    final downloads = await pumpAndTap(
      tester,
      nodeState(installed: true),
    );
    expect(downloads, 0, reason: '重复点已安装的 row 不应白下 55 MB');
    expect(find.text('已安装'), findsOneWidget);
  });

  testWidgets('未安装时点运行环境行只下载一次', (tester) async {
    final downloads = await pumpAndTap(
      tester,
      nodeState(installed: false),
    );
    expect(downloads, 1);
    expect(find.text('一键下载'), findsOneWidget);
  });

  testWidgets('架构不支持时不给下载入口', (tester) async {
    final downloads = await pumpAndTap(
      tester,
      nodeState(installed: false, supported: false),
    );
    expect(downloads, 0);
    expect(find.text('不支持'), findsOneWidget);
  });
}
