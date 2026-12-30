import 'dart:io';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/main.dart';
import 'package:lai_cui_ba/models/node_project.dart';
import 'package:lai_cui_ba/services/node_project_manager.dart';
import 'package:lai_cui_ba/services/runtime_paths.dart';
import 'package:lai_cui_ba/services/store.dart';

/// 资源页里 Node.js 项目的卡片、分组、搜索与多选删除。
void main() {
  late Directory root;
  late Directory projectDir;
  late NodeProjectManager manager;

  setUpAll(() => AppStore.seedSampleSource = true);
  tearDownAll(() => AppStore.seedSampleSource = false);

  setUp(() {
    root = Directory.systemTemp.createTempSync('lcb-node-page-');
    projectDir = Directory(p.join(root.path, 'panel'))
      ..createSync(recursive: true);
    File(p.join(projectDir.path, 'index.js')).writeAsStringSync(
      "console.log('up');\nsetInterval(() => {}, 1000);\n",
    );
    manager = NodeProjectManager(dataRoot: root.path, nodePath: '');
  });

  tearDown(() async {
    await manager.shutdown();
    manager.dispose();
    try {
      root.deleteSync(recursive: true);
    } on Object {
      // 临时目录清理是尽力而为。
    }
  });

  Future<AppStore> pumpResources(
    WidgetTester tester, {
    bool clearSources = false,
  }) async {
    tester.view.physicalSize = const Size(1920, 1040);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = await AppStore.load();
    if (clearSources) {
      await store.removeSources([
        for (final source in store.sources) source.id,
      ]);
    }
    store.nodeProjects = manager;
    await manager.load();
    await tester.pumpWidget(LcbApp(store: store));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tap(find.text('资源').last);
    await tester.pumpAndSettle();
    return store;
  }

  Future<String> register(
    String name, {
    String address = '',
    String dirName = 'panel',
  }) {
    // 每个项目用独立目录：同目录同入口再次登记是「更新已有条目」。
    // 放在管理器托管目录下，和真实导入后的布局一致。
    final dir = Directory(p.join(manager.projectsRoot, dirName))
      ..createSync(recursive: true);
    final entry = File(p.join(dir.path, 'index.js'));
    if (!entry.existsSync()) {
      entry.writeAsStringSync(
        "console.log('up');\nsetInterval(() => {}, 1000);\n",
      );
    }
    return manager.add(
      NodeProject(
        id: '',
        name: name,
        directory: dir.path,
        entry: 'index.js',
        address: address,
      ),
    );
  }

  testWidgets('全部标签默认列出全部资源，Node.js 卡片带状态行与输出地址', (tester) async {
    final id = await register(
      'IPTV 面板',
      address: 'http://127.0.0.1:1905/interface.m3u',
    );
    final store = await pumpResources(tester);
    expect(find.text('还没有资源'), findsNothing);
    final sourceCard = find.byKey(
      ValueKey('resource-card-${store.sources.first.id}'),
    );

    // 默认落在「全部」标签上：源卡片与 Node.js 卡片一起列出。
    expect(find.byKey(const ValueKey('resource-tab-all')), findsOneWidget);
    expect(sourceCard, findsOneWidget);
    expect(find.byKey(ValueKey('node-card-$id')), findsOneWidget);

    // 切到 Node.js 标签后只剩 Node.js 项目。
    await tester.tap(find.byKey(const ValueKey('resource-tab-node')));
    await tester.pumpAndSettle();
    expect(sourceCard, findsNothing);
    expect(find.byKey(ValueKey('node-card-$id')), findsOneWidget);
    expect(find.text('IPTV 面板'), findsOneWidget);
    expect(find.text('已停止'), findsOneWidget);
    expect(find.text('http://127.0.0.1:1905/interface.m3u'), findsOneWidget);
  });

  testWidgets('没填输出路径的卡片明确提示启动后不生成可切换的源', (tester) async {
    final id = await register('IPTV 面板');
    await pumpResources(tester);
    await tester.tap(find.byKey(const ValueKey('resource-tab-node')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('node-card-$id')), findsOneWidget);
    expect(find.text('未填输出路径 · 启动后不生成可切换的源'), findsOneWidget);
  });

  testWidgets('只填输出路径时卡片提示端口自动检测，不要求填端口', (tester) async {
    final id = await register('IPTV 面板', address: '/interface.m3u');
    await pumpResources(tester);
    await tester.tap(find.byKey(const ValueKey('resource-tab-node')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('node-card-$id')), findsOneWidget);
    expect(
      find.text('/interface.m3u · 启动后自动检测端口并生成源'),
      findsOneWidget,
    );
  });

  testWidgets('只有 Node 项目没有源时资源页展示项目而不是空态', (tester) async {
    final id = await register('IPTV 面板');
    final store = await pumpResources(tester, clearSources: true);
    expect(store.sources, isEmpty);
    expect(find.text('还没有资源'), findsNothing);
    // 没有源时「全部」标签计数只剩 Node 项目，Node.js 标签也在。
    expect(find.byKey(const ValueKey('resource-tab-all')), findsOneWidget);
    expect(find.byKey(const ValueKey('resource-tab-node')), findsOneWidget);
    expect(find.byKey(ValueKey('node-card-$id')), findsOneWidget);
  });

  testWidgets('列表布局 + 搜索按名称/地址过滤 Node 项目（卡片在列表尾部）', (tester) async {
    final iptv = await register(
      'IPTV 面板',
      address: 'http://127.0.0.1:1905/interface.m3u',
      dirName: 'panel-a',
    );
    final tool = await register('字幕工具', dirName: 'panel-b');
    final store = await pumpResources(tester);

    // 列表项卡片布局：Node 项目固定在源卡片之后、不参与拖拽排序。
    await store.setSourceLayout('list');
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('node-card-$iptv')), findsOneWidget);
    expect(find.byKey(ValueKey('node-card-$tool')), findsOneWidget);

    await tester.tap(find.byIcon(CupertinoIcons.search).first);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('resource-search-field')),
      'IPTV',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('node-card-$iptv')), findsOneWidget);
    expect(find.byKey(ValueKey('node-card-$tool')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('resource-search-field')),
      '不存在的项目',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('node-card-$iptv')), findsNothing);
    expect(find.textContaining('没有名字、地址或站点含'), findsOneWidget);
  });

  testWidgets('多选删除 Node 项目走单独确认并移除记录', (tester) async {
    final id = await register('IPTV 面板');
    await pumpResources(tester);
    await tester.tap(find.byKey(const ValueKey('resource-tab-node')));
    await tester.pumpAndSettle();

    // 对勾圆圈进入多选，点卡片勾选。
    await tester.tap(find.byIcon(CupertinoIcons.checkmark_circle).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('node-card-$id')));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 个'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('resource-select-footer')),
        matching: find.text('删除'),
      ),
    );
    await tester.pumpAndSettle();

    // Node 项目有自己的确认弹窗与文案（不会说「0 个资源」）。
    final confirm = find.byKey(const ValueKey('node-delete-confirm'));
    expect(confirm, findsOneWidget);
    expect(find.text('删除选中的 1 个 Node.js 项目？'), findsOneWidget);
    expect(find.textContaining('项目文件与自动生成的直播源会一并删除'), findsOneWidget);

    await tester.tap(
      find.descendant(of: confirm, matching: find.text('删除')),
    );
    await tester.pumpAndSettle();

    expect(manager.projects, isEmpty);
    expect(find.byKey(ValueKey('node-card-$id')), findsNothing);
    // 托管目录下解压出来的项目文件随登记一起清掉。
    expect(
      Directory(p.join(manager.projectsRoot, 'panel')).existsSync(),
      isFalse,
    );
  });

  testWidgets(
    '运行中的 Node 项目状态行随管理器刷新为「运行中」和 PID',
    (tester) async {
      final runtime = RuntimePaths.resolve();
      if (runtime == null || !File(runtime.node).existsSync()) return;
      // 换成一个带真实 node 的管理器；tearDown 跟着清理它的进程。
      manager.dispose();
      manager = NodeProjectManager(
        dataRoot: root.path,
        nodePath: runtime.node,
      );
      final live = manager;
      final id = await register('IPTV 面板');
      await pumpResources(tester);
      await tester.tap(find.byKey(const ValueKey('resource-tab-node')));
      await tester.pumpAndSettle();

      // 真进程启停是异步 IO，widget 测试里要放进 runAsync 才会推进。
      await tester.runAsync(() async {
        await live.start(id);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.textContaining('运行中 · PID'), findsOneWidget);

      await tester.runAsync(() async {
        await live.stop(id);
        await Future<void>.delayed(const Duration(milliseconds: 120));
      });
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.text('已停止'), findsOneWidget);
    },
  );

  testWidgets('添加资源 → Node.js 项目：表单是上传 ZIP，不选目录', (tester) async {
    await pumpResources(tester, clearSources: true);
    expect(find.text('还没有资源'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '添加资源'));
    await tester.pumpAndSettle();
    expect(find.text('Node.js 项目'), findsOneWidget);
    await tester.tap(find.text('Node.js 项目'));
    await tester.pumpAndSettle();

    final form = find.byKey(const ValueKey('node-project-form'));
    expect(form, findsOneWidget);
    expect(find.byKey(const ValueKey('node-project-pick-zip')), findsOneWidget);
    expect(find.textContaining('ZIP 项目包（必选）'), findsOneWidget);
    expect(find.text('输出路径（必填，如 /interface.m3u）'), findsOneWidget);
    expect(find.textContaining('选择目录'), findsNothing);

    // 还没选包直接登记：给出明确提示，不落任何记录。
    await tester.tap(find.text('登记项目'));
    await tester.pumpAndSettle();
    expect(find.text('先选择 ZIP 项目包'), findsOneWidget);
    expect(manager.projects, isEmpty);
  });
}
