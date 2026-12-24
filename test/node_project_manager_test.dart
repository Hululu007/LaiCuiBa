import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/models/node_project.dart';
import 'package:lai_cui_ba/services/node_project_manager.dart';
import 'package:lai_cui_ba/services/node_project_probe.dart';
import 'package:lai_cui_ba/services/runtime_paths.dart';

/// 等待异步条件成立（进程输出/退出码经由流回调到达）。
Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('等待超时');
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
}

void main() {
  final runtime = RuntimePaths.resolve();
  final ready = runtime != null && File(runtime.node).existsSync();

  group('Node.js 项目登记与落盘', () {
    late Directory root;
    late NodeProjectManager manager;

    setUp(() {
      root = Directory.systemTemp.createTempSync('lcb-node-projects-');
      manager = NodeProjectManager(dataRoot: root.path, nodePath: '');
    });

    tearDown(() {
      manager.dispose();
      try {
        root.deleteSync(recursive: true);
      } on Object {
        // 临时目录清理是尽力而为。
      }
    });

    test('登记写入 node_projects.json，新实例读回', () async {
      final id = await manager.add(
        const NodeProject(
          id: '',
          name: 'Demo',
          directory: 'C:/demo-panel',
          entry: 'index.js',
          args: ['--mode', 'fast'],
          address: 'http://127.0.0.1:1905/interface.m3u',
        ),
      );
      expect(id, isNotEmpty);

      final file = File(p.join(root.path, 'node_projects.json'));
      expect(file.existsSync(), isTrue);
      final decoded = jsonDecode(file.readAsStringSync()) as Map;
      final raw = (decoded['projects'] as List).single as Map;
      expect(raw['name'], 'Demo');
      expect(raw['entry'], 'index.js');

      final second = NodeProjectManager(dataRoot: root.path, nodePath: '');
      addTearDown(second.dispose);
      await second.load();
      final loaded = second.projects.single;
      expect(loaded.id, id);
      expect(loaded.name, 'Demo');
      expect(loaded.directory, 'C:/demo-panel');
      expect(loaded.args, ['--mode', 'fast']);
      expect(loaded.address, 'http://127.0.0.1:1905/interface.m3u');
    });

    test('同目录同入口再次登记更新原条目并保留 id', () async {
      final first = await manager.add(
        const NodeProject(
          id: '',
          name: 'Old',
          directory: 'C:/demo-panel',
          entry: 'index.js',
        ),
      );
      final again = await manager.add(
        const NodeProject(
          id: '',
          name: 'New',
          directory: 'C:/demo-panel',
          entry: 'index.js',
          address: 'http://127.0.0.1:1905',
        ),
      );
      expect(again, first);
      expect(manager.projects.length, 1);
      expect(manager.projects.single.name, 'New');
      expect(manager.projects.single.address, 'http://127.0.0.1:1905');
    });

    test('损坏的 node_projects.json 按空表起步，不抛异常', () async {
      File(
        p.join(root.path, 'node_projects.json'),
      ).writeAsStringSync('{not json');
      await manager.load();
      expect(manager.projects, isEmpty);
    });

    test('登记表里缺字段的条目会被跳过', () async {
      File(p.join(root.path, 'node_projects.json')).writeAsStringSync(
        jsonEncode({
          'projects': [
            {'id': 'ok', 'name': 'Good', 'directory': 'C:/a', 'entry': 'index.js'},
            {'id': 'bad', 'name': 'NoEntry', 'directory': 'C:/b'},
            {'name': 'NoId', 'directory': 'C:/c', 'entry': 'index.js'},
          ],
        }),
      );
      await manager.load();
      expect(manager.projects.map((project) => project.id), ['ok']);
    });

    test('update 改入口会先停掉旧进程条目；remove 把记录清掉', () async {
      final id = await manager.add(
        const NodeProject(
          id: '',
          name: 'Demo',
          directory: 'C:/demo-panel',
          entry: 'index.js',
        ),
      );
      await manager.update(
        NodeProject(
          id: id,
          name: 'Renamed',
          directory: 'C:/demo-panel',
          entry: 'server.js',
        ),
      );
      expect(manager.byId(id)!.name, 'Renamed');
      expect(manager.byId(id)!.entry, 'server.js');
      await manager.remove(id);
      expect(manager.byId(id), isNull);
      final reread = NodeProjectManager(dataRoot: root.path, nodePath: '');
      addTearDown(reread.dispose);
      await reread.load();
      expect(reread.projects, isEmpty);
    });
  });

  group('登记表单的目录探测', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('lcb-node-probe-'));
    tearDown(() {
      try {
        root.deleteSync(recursive: true);
      } on Object {
        // 临时目录清理是尽力而为。
      }
    });

    test('package.json 的 name/main 作为默认值，./ 前缀被去掉', () async {
      final dir = Directory(p.join(root.path, 'panel'))..createSync();
      File(
        p.join(dir.path, 'package.json'),
      ).writeAsStringSync(jsonEncode({'name': 'kore-panel', 'main': './app-main.js'}));
      File(p.join(dir.path, 'app-main.js')).writeAsStringSync('');

      final probe = await probeNodeProject(dir.path);
      expect(probe.name, 'kore-panel');
      expect(probe.entry, 'app-main.js');
    });

    test('没有 package.json 时用目录名并探测 index.js', () async {
      final dir = Directory(p.join(root.path, 'my-panel'))..createSync();
      File(p.join(dir.path, 'index.js')).writeAsStringSync('');

      final probe = await probeNodeProject(dir.path);
      expect(probe.name, 'my-panel');
      expect(probe.entry, 'index.js');
    });

    test('损坏的 package.json 不阻断，入口留空给用户填', () async {
      final dir = Directory(p.join(root.path, 'broken'))..createSync();
      File(p.join(dir.path, 'package.json')).writeAsStringSync('{oops');

      final probe = await probeNodeProject(dir.path);
      expect(probe.name, 'broken');
      expect(probe.entry, '');
    });
  });

  group(
    '进程托管（真起 node）',
    () {
      late Directory root;
      late Directory projectDir;
      late NodeProjectManager manager;

      setUp(() {
        root = Directory.systemTemp.createTempSync('lcb-node-runtime-');
        projectDir = Directory(p.join(root.path, 'proj'))
          ..createSync(recursive: true);
        manager = NodeProjectManager(
          dataRoot: root.path,
          nodePath: runtime!.node,
        );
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

      Future<String> register(String entry, {List<String> args = const []}) {
        return manager.add(
          NodeProject(
            id: '',
            name: 'Proj',
            directory: projectDir.path,
            entry: entry,
            args: args,
          ),
        );
      }

      test('常驻进程启动后 running、日志到达，stop 后回到 stopped', () async {
        File(p.join(projectDir.path, 'serve.js')).writeAsStringSync(
          "console.log('boot-ok');\nsetInterval(() => {}, 1000);\n",
        );
        final id = await register('serve.js');

        await manager.start(id);
        expect(manager.phaseOf(id), NodeProjectPhase.running);
        expect(manager.pidOf(id), isNotNull);
        await _waitFor(() => manager.logsOf(id).any((l) => l == 'boot-ok'));

        // 已运行时再次 start 不会另起一个进程。
        final pid = manager.pidOf(id);
        await manager.start(id);
        expect(manager.pidOf(id), pid);

        await manager.stop(id);
        expect(manager.phaseOf(id), NodeProjectPhase.stopped);
        expect(manager.pidOf(id), isNull);

        // 再启动一次也要能起来（进程退出后再 start）。
        await manager.start(id);
        expect(manager.phaseOf(id), NodeProjectPhase.running);
        await manager.stop(id);
        expect(manager.phaseOf(id), NodeProjectPhase.stopped);
      });

      test('退出码 0 记为 exited，非 0 记为 failed 并给出退出码', () async {
        File(
          p.join(projectDir.path, 'done.js'),
        ).writeAsStringSync("console.log('bye');\n");
        final done = await register('done.js');
        await manager.start(done);
        await _waitFor(() => manager.phaseOf(done) == NodeProjectPhase.exited);
        expect(manager.exitCodeOf(done), 0);
        expect(manager.errorOf(done), isNull);

        File(
          p.join(projectDir.path, 'boom.js'),
        ).writeAsStringSync('process.exit(3);\n');
        final boom = await register('boom.js');
        await manager.start(boom);
        await _waitFor(() => manager.phaseOf(boom) == NodeProjectPhase.failed);
        expect(manager.exitCodeOf(boom), 3);
        expect(manager.errorOf(boom), contains('3'));
      });

      test('启动参数原样传给入口脚本', () async {
        File(p.join(projectDir.path, 'args.js')).writeAsStringSync(
          "console.log('argv=' + process.argv.slice(2).join(','));\n",
        );
        final id = await register('args.js', args: ['--mode', 'fast']);
        await manager.start(id);
        await _waitFor(
          () => manager.logsOf(id).any((l) => l == 'argv=--mode,fast'),
        );
        await _waitFor(() => manager.phaseOf(id) == NodeProjectPhase.exited);
      });

      test('内存日志只留最近 300 行', () async {
        File(p.join(projectDir.path, 'spam.js')).writeAsStringSync(
          "for (let i = 0; i < 400; i++) console.log('line-' + i);\n",
        );
        final id = await register('spam.js');
        await manager.start(id);
        await _waitFor(
          () =>
              manager.phaseOf(id) == NodeProjectPhase.exited &&
              manager.logsOf(id).isNotEmpty &&
              manager.logsOf(id).last == 'line-399',
        );
        expect(manager.logsOf(id).length, NodeProjectManager.maxLogLines);
        expect(manager.logsOf(id).first, 'line-100');
      });

      test('入口越界、入口缺失、无运行时都记为 failed 且不拉起进程', () async {
        final outside = File(p.join(root.path, 'outside.js'))
          ..writeAsStringSync("console.log('nope');\n");
        expect(outside.existsSync(), isTrue);

        final escape = await manager.add(
          NodeProject(
            id: '',
            name: 'Escape',
            directory: projectDir.path,
            entry: '../outside.js',
          ),
        );
        await manager.start(escape);
        expect(manager.phaseOf(escape), NodeProjectPhase.failed);
        expect(manager.errorOf(escape), '入口脚本不在项目目录内');

        final missing = await register('missing.js');
        await manager.start(missing);
        expect(manager.phaseOf(missing), NodeProjectPhase.failed);
        expect(manager.errorOf(missing), contains('missing.js'));

        final noRuntime = NodeProjectManager(
          dataRoot: p.join(root.path, 'data2'),
          nodePath: '',
        );
        addTearDown(noRuntime.dispose);
        final id = await noRuntime.add(
          NodeProject(
            id: '',
            name: 'NoRuntime',
            directory: projectDir.path,
            entry: 'serve.js',
          ),
        );
        await noRuntime.start(id);
        expect(noRuntime.phaseOf(id), NodeProjectPhase.failed);
        expect(noRuntime.errorOf(id), '没有可用的 Node.js 运行时');
      });

      test('restart 换新进程；remove 先停进程再删记录；shutdown 停全部', () async {
        File(p.join(projectDir.path, 'serve.js')).writeAsStringSync(
          "console.log('up');\nsetInterval(() => {}, 1000);\n",
        );
        final a = await register('serve.js');
        await manager.start(a);
        final firstPid = manager.pidOf(a);

        await manager.restart(a);
        await _waitFor(
          () =>
              manager.phaseOf(a) == NodeProjectPhase.running &&
              manager.pidOf(a) != firstPid,
        );

        await manager.remove(a);
        expect(manager.byId(a), isNull);
        expect(manager.phaseOf(a), NodeProjectPhase.stopped);

        final b = await register('serve.js');
        await manager.start(b);
        expect(manager.phaseOf(b), NodeProjectPhase.running);
        await manager.shutdown();
        expect(manager.phaseOf(b), NodeProjectPhase.stopped);
        expect(manager.pidOf(b), isNull);
      });
    },
    skip: ready ? null : '缺少 node.exe（先跑 tool/sync_runtime.sh）',
  );
}
