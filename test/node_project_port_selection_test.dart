import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/models/node_project.dart';
import 'package:lai_cui_ba/services/node_project_backend.dart';
import 'package:lai_cui_ba/services/node_project_manager.dart';

class _FakeProcess implements NodeProjectProcess {
  final stdoutController = StreamController<List<int>>();
  final stderrController = StreamController<List<int>>();
  final exit = Completer<int>();

  @override
  int pid = 999;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => stderrController.stream;

  @override
  Future<int> get exitCode => exit.future;

  @override
  Future<void> terminate() async {
    if (!exit.isCompleted) exit.complete(0);
    await stdoutController.close();
    await stderrController.close();
  }

  void emit(String line) {
    stdoutController.add(line.codeUnits);
  }
}

class _FakeBackend implements NodeProjectBackend {
  _FakeBackend(this.process);

  final _FakeProcess process;

  @override
  Future<String?> checkAvailable() async => null;

  @override
  Future<NodeProjectProcess> launch({
    required String id,
    required NodeProject project,
    required String entryPath,
    required String monitorPath,
    required String workingDirectory,
  }) async =>
      process;

  @override
  Future<void> shutdown() async {}
}

void main() {
  late Directory root;
  late _FakeProcess process;
  late NodeProjectManager manager;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lcb-node-port-');
    File(p.join(root.path, 'entry.js')).writeAsStringSync('// demo\n');
    process = _FakeProcess();
  });

  tearDown(() async {
    manager.dispose();
    await process.terminate();
    try {
      root.deleteSync(recursive: true);
    } on Object {
      // 临时目录清理是尽力而为。
    }
  });

  Future<int?> waitPort(NodeProjectManager m, String id) async {
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    while (m.portOf(id) == null) {
      if (DateTime.now().isAfter(deadline)) {
        fail('等待端口选择超时; logs=${m.logsOf(id)}');
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    return m.portOf(id);
  }

  test('多个监听端口时选出真正提供输出路径的那个', () async {
    final probed = <(int, String)>[];
    manager = NodeProjectManager(
      dataRoot: root.path,
      backend: _FakeBackend(process),
      verifyPort: (port, path) async {
        probed.add((port, path));
        // 1906 是自更新面板，1905 才是 M3U 出口。
        return port == 1905 && path == '/interface.m3u';
      },
    );
    final id = await manager.add(
      NodeProject(
        id: '',
        name: 'demo',
        directory: root.path,
        entry: 'entry.js',
        address: '/interface.m3u',
      ),
    );
    await manager.start(id);
    process.emit('__LCB_NODE_PORT__:1906\n');
    await Future<void>.delayed(const Duration(milliseconds: 60));
    process.emit('__LCB_NODE_PORT__:1905\n');

    expect(await waitPort(manager, id), 1905);
    expect(probed, contains((1906, '/interface.m3u')));
    expect(probed, contains((1905, '/interface.m3u')));
    expect(
      manager.logsOf(id).any((l) => l.contains('[端口] 收到候选监听端口 1906')),
      isTrue,
    );
  });
}
