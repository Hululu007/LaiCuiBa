import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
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

  group('回调通知', () {
    late Directory root;
    late NodeProjectManager manager;

    setUp(() {
      root = Directory.systemTemp.createTempSync('lcb-node-callback-');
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

    test('update/remove 触发 onUpdated / onRemoved；无运行时启动失败不触发 onStarted', () async {
      final events = <String>[];
      var started = false;
      manager.onStarted = (_) {
        started = true;
      };
      manager.onUpdated = (project) {
        events.add('upd:${project.name}');
      };
      manager.onRemoved = (project) {
        events.add('rm:${project.id}');
      };
      final id = await manager.add(
        const NodeProject(
          id: '',
          name: 'Old',
          directory: 'C:/demo-panel',
          entry: 'index.js',
          address: 'http://127.0.0.1:1905/interface.m3u',
        ),
      );
      await manager.start(id);
      expect(manager.phaseOf(id), NodeProjectPhase.failed);
      expect(started, isFalse);

      await manager.update(
        NodeProject(
          id: id,
          name: 'Renamed',
          directory: 'C:/demo-panel',
          entry: 'index.js',
        ),
      );
      await manager.remove(id);
      expect(events, ['upd:Renamed', 'rm:$id']);
    });
  });

  group('ZIP 项目包导入', () {
    late Directory root;
    late NodeProjectManager manager;

    setUp(() {
      root = Directory.systemTemp.createTempSync('lcb-node-zip-');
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

    String writeZip(String name, Map<String, String> files) {
      final archive = Archive();
      files.forEach((path, content) {
        final bytes = utf8.encode(content);
        archive.addFile(ArchiveFile(path, bytes.length, bytes));
      });
      final zip = File(p.join(root.path, name))
        ..writeAsBytesSync(ZipEncoder().encode(archive).toList());
      return zip.path;
    }

    test('解压到托管目录、剥掉顶层文件夹并探测 package.json', () async {
      final zip = writeZip('panel.zip', {
        'iptv-panel/package.json':
            jsonEncode({'name': 'kore-panel', 'main': './app-main.js'}),
        'iptv-panel/app-main.js': "console.log('up');\n",
        'iptv-panel/lib/helper.js': 'module.exports = 1;\n',
        'iptv-panel/node_modules/dep/index.js': 'module.exports = 2;\n',
      });

      final result = await manager.importZip(zip);
      expect(result.ok, isTrue, reason: result.error);
      expect(result.fileCount, 4);
      expect(result.name, 'kore-panel');
      expect(result.entry, 'app-main.js');
      expect(manager.isManagedDirectory(result.directory), isTrue);
      expect(p.isWithin(manager.projectsRoot, result.directory), isTrue);

      // 顶层壳目录被剥掉：项目根直接是 package.json 所在层。
      final dir = Directory(result.directory);
      expect(File(p.join(dir.path, 'package.json')).existsSync(), isTrue);
      expect(File(p.join(dir.path, 'app-main.js')).existsSync(), isTrue);
      expect(
        File(p.join(dir.path, 'node_modules', 'dep', 'index.js')).existsSync(),
        isTrue,
      );
      expect(Directory(p.join(dir.path, 'iptv-panel')).existsSync(), isFalse);

      // 解压用的临时目录不残留在 projectsRoot 里。
      final leftovers = Directory(manager.projectsRoot)
          .listSync()
          .where((entity) => p.basename(entity.path).startsWith('.import-'));
      expect(leftovers, isEmpty);

      // 登记后启动能找到入口（这里没有运行时，停在明确失败信息上）。
      final id = await manager.add(
        NodeProject(
          id: '',
          name: result.name,
          directory: result.directory,
          entry: result.entry,
        ),
      );
      await manager.start(id);
      expect(manager.phaseOf(id), NodeProjectPhase.failed);
      expect(manager.errorOf(id), contains('Node.js 运行时'));
    });

    test('越界条目被拒绝，已解压内容和临时目录都清掉', () async {
      final zip = writeZip('evil.zip', {
        'panel/index.js': "console.log('x');\n",
        '../evil.js': "console.log('bad');\n",
      });

      final result = await manager.importZip(zip);
      expect(result.ok, isFalse);
      expect(result.error, contains('不安全的路径'));
      expect(File(p.join(root.path, 'evil.js')).existsSync(), isFalse);
      final managed = Directory(manager.projectsRoot);
      if (managed.existsSync()) {
        final leftovers = managed.listSync();
        expect(leftovers, isEmpty);
      }
    });

    test('非 ZIP、空 ZIP、不存在的文件都给出明确失败信息', () async {
      final notZip = File(p.join(root.path, 'fake.zip'))
        ..writeAsStringSync('not a zip');
      final bad = await manager.importZip(notZip.path);
      expect(bad.ok, isFalse);
      expect(bad.error, contains('不是有效的 ZIP'));

      final emptyZip = writeZip('empty.zip', {});
      final empty = await manager.importZip(emptyZip);
      expect(empty.ok, isFalse);
      expect(empty.error, contains('没有任何文件'));

      final missing = await manager.importZip(p.join(root.path, 'nope.zip'));
      expect(missing.ok, isFalse);
      expect(missing.error, contains('不存在'));
    });

    test('根目录直接是项目时不再剥目录', () async {
      final zip = writeZip('flat.zip', {
        'package.json': jsonEncode({'name': 'flat-tool'}),
        'index.js': "console.log('flat');\n",
      });

      final result = await manager.importZip(zip);
      expect(result.ok, isTrue, reason: result.error);
      expect(result.name, 'flat-tool');
      expect(result.entry, 'index.js');
      expect(File(p.join(result.directory, 'index.js')).existsSync(), isTrue);
    });

    test('顶层夹着说明文件时下钻到唯一含 package.json 的子目录', () async {
      final zip = writeZip('mixed.zip', {
        'README.txt': 'how to run',
        'iptv/package.json': jsonEncode({'name': 'iptv'}),
        'iptv/dsp-start.js': "console.log('up');\n",
        'iptv/node_modules/dep/package.json': jsonEncode({'name': 'dep'}),
      });
      final result = await manager.importZip(zip);
      expect(result.ok, isTrue, reason: result.error);
      expect(result.name, 'iptv');
      expect(File(p.join(result.directory, 'dsp-start.js')).existsSync(), isTrue);
      expect(File(p.join(result.directory, 'README.txt')).existsSync(), isFalse);
    });

    test('删除登记会清掉托管目录，但不碰外部目录', () async {
      final zip = writeZip('panel.zip', {
        'panel/package.json': jsonEncode({'name': 'panel', 'main': 'index.js'}),
        'panel/index.js': "console.log('up');\n",
      });
      final imported = await manager.importZip(zip);
      expect(imported.ok, isTrue, reason: imported.error);
      final id = await manager.add(
        NodeProject(
          id: '',
          name: 'Panel',
          directory: imported.directory,
          entry: 'index.js',
        ),
      );
      await manager.remove(id);
      expect(manager.byId(id), isNull);
      expect(Directory(imported.directory).existsSync(), isFalse);

      final outside = Directory(p.join(root.path, 'mine'))..createSync();
      final keep = File(p.join(outside.path, 'index.js'))
        ..writeAsStringSync("console.log('keep');\n");
      final externalId = await manager.add(
        NodeProject(
          id: '',
          name: 'External',
          directory: outside.path,
          entry: 'index.js',
        ),
      );
      await manager.remove(externalId);
      expect(manager.byId(externalId), isNull);
      expect(keep.existsSync(), isTrue);
    });

    test('取消表单时的 discard 只删托管目录，外部目录拒绝', () async {
      final zip = writeZip('panel.zip', {
        'package.json': jsonEncode({'name': 'panel'}),
        'index.js': "console.log('up');\n",
      });
      final imported = await manager.importZip(zip);
      expect(imported.ok, isTrue, reason: imported.error);
      manager.discardProjectDirectory(imported.directory);
      expect(Directory(imported.directory).existsSync(), isFalse);

      final outside = Directory(p.join(root.path, 'precious'))..createSync();
      final file = File(p.join(outside.path, 'keep.txt'))
        ..writeAsStringSync('keep');
      manager.discardProjectDirectory(outside.path);
      expect(file.existsSync(), isTrue);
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
      test('自动检测项目监听的端口：日志可见、onPortDetected 触发、停止后清空', () async {
        File(p.join(projectDir.path, 'web.js')).writeAsStringSync(
          "const http = require('node:http');\n"
          "const server = http.createServer((req, res) => res.end('ok'));\n"
          "server.listen(0, '127.0.0.1', () => "
          "console.log('PORT=' + server.address().port));\n",
        );
        final id = await register('web.js');
        final reported = <int>[];
        manager.onPortDetected = (project, port) {
          reported.add(port);
          if (project.id == id) throw StateError('observer failed');
        };
        await manager.start(id);
        await _waitFor(
          () =>
              manager.portOf(id) != null &&
              manager.logsOf(id).any((line) => line.startsWith('PORT=')),
        );
        final logged = int.parse(
          manager.logsOf(id)
              .firstWhere((line) => line.startsWith('PORT='))
              .substring(5),
        );
        expect(manager.portOf(id), logged);
        expect(reported, [logged]);
        expect(
          manager.logsOf(id).any(
            (line) => line.contains('[端口] 已检测到监听端口 $logged'),
          ),
          isTrue,
        );
        // 上报标记不留在日志里。
        expect(
          manager.logsOf(id).any((line) => line.contains('__LCB_NODE_PORT__')),
          isFalse,
        );

        await manager.stop(id);
        expect(manager.portOf(id), isNull);
      });

      test('一次性脚本没有监听端口时端口保持为空', () async {
        File(
          p.join(projectDir.path, 'plain.js'),
        ).writeAsStringSync("console.log('plain');\n");
        final id = await register('plain.js');
        await manager.start(id);
        await _waitFor(() => manager.phaseOf(id) == NodeProjectPhase.exited);
        expect(manager.portOf(id), isNull);
      });

      test('启动成功触发 onStarted，回调抛异常不影响进程运行', () async {
        File(p.join(projectDir.path, 'serve.js')).writeAsStringSync(
          "console.log('boot');\nsetInterval(() => {}, 1000);\n",
        );
        final started = <String>[];
        manager.onStarted = (project) {
          started.add(project.id);
          throw StateError('observer failed');
        };
        final id = await register('serve.js');
        await manager.start(id);
        expect(manager.phaseOf(id), NodeProjectPhase.running);
        expect(started, [id]);
        await manager.stop(id);
      });
    },
    skip: ready ? null : '缺少 node.exe（先跑 tool/sync_runtime.sh）',
  );
}
