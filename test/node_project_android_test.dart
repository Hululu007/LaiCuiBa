import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:lai_cui_ba/models/node_project.dart';
import 'package:lai_cui_ba/services/node_project_android.dart';
import 'package:lai_cui_ba/services/node_project_manager.dart';

/// 桌面单测里模拟 Android 原生通道：记录方法调用，并用事件流回传进程输出。
class FakeNative {
  FakeNative(this.stateReply);

  Map<String, dynamic>? stateReply;
  final calls = <(String, Object?)>[];
  final events = StreamController<Map<dynamic, dynamic>>.broadcast();
  PlatformException? startError;
  int pid = 4321;

  Future<T?> invoke<T>(String method, [Object? args]) async {
    calls.add((method, args));
    switch (method) {
      case 'state':
        return stateReply as T?;
      case 'start':
        if (startError != null) throw startError!;
        return <String, dynamic>{'pid': pid} as T;
      case 'stop':
      case 'stopAll':
        return true as T;
    }
    return null;
  }
}

void main() {
  late Directory root;
  late Directory projectDir;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lcb-node-droid-');
    projectDir = Directory(p.join(root.path, 'panel'))
      ..createSync(recursive: true);
    File(
      p.join(projectDir.path, 'index.js'),
    ).writeAsStringSync("console.log('up');\n");
  });

  tearDown(() {
    try {
      root.deleteSync(recursive: true);
    } on Object {
      // 临时目录清理是尽力而为。
    }
  });

  NodeProjectManager managerFor(FakeNative native) =>
      NodeProjectManager(
        dataRoot: root.path,
        backend: AndroidNodeProjectBackend(
          invoke: native.invoke,
          events: native.events.stream,
        ),
      );

  test('state 不可用时给出可读原因，不拉起进程', () async {
    final native = FakeNative({
      'installed': false,
      'supported': true,
      'abi': 'arm64-v8a',
    });
    final manager = managerFor(native);
    addTearDown(manager.dispose);
    final id = await manager.add(
      NodeProject(
        id: '',
        name: 'IPTV 面板',
        directory: projectDir.path,
        entry: 'index.js',
        address: '/interface.m3u',
      ),
    );

    await manager.start(id);
    expect(manager.phaseOf(id), NodeProjectPhase.failed);
    expect(manager.errorOf(id), contains('还没有安装 Node.js 运行环境'));
    expect(native.calls.map((c) => c.$1), ['state']);

    native.stateReply = {
      'installed': true,
      'supported': false,
      'abi': 'x86_64',
    };
    await manager.start(id);
    expect(manager.errorOf(id), contains('x86_64'));
  });

  test('start 走原生通道，stdout 端口标记写入 portOf 且不进日志', () async {
    final native = FakeNative({
      'installed': true,
      'supported': true,
      'abi': 'arm64-v8a',
    });
    final manager = managerFor(native);
    addTearDown(() => manager.shutdown());
    addTearDown(manager.dispose);
    final reported = <int>[];
    manager.onPortDetected = (_, port) => reported.add(port);
    final id = await manager.add(
      NodeProject(
        id: '',
        name: 'IPTV 面板',
        directory: projectDir.path,
        entry: 'index.js',
        args: const ['--mode', 'fast'],
        address: '/interface.m3u',
      ),
    );

    await manager.start(id);
    expect(manager.phaseOf(id), NodeProjectPhase.running);
    expect(manager.pidOf(id), 4321);
    final startCall = native.calls.firstWhere((c) => c.$1 == 'start');
    final args = startCall.$2 as Map<String, dynamic>;
    expect(args['id'], id);
    expect(args['directory'], projectDir.path);
    expect(args['entry'], p.join(projectDir.path, 'index.js'));
    expect(args['args'], ['--mode', 'fast']);
    expect(args['monitor'], endsWith('.project-monitor.cjs'));

    native.events.add({'id': id, 'type': 'stdout', 'line': 'boot-ok'});
    native.events.add({
      'id': id,
      'type': 'stdout',
      'line': '__LCB_NODE_PORT__:1905',
    });
    native.events.add({'id': id, 'type': 'stderr', 'line': 'warn-line'});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(manager.portOf(id), 1905);
    expect(reported, [1905]);
    expect(manager.outputUrlOf(manager.byId(id)!), 'http://127.0.0.1:1905/interface.m3u');
    expect(manager.logsOf(id), contains('boot-ok'));
    expect(manager.logsOf(id), contains('warn-line'));
    expect(
      manager.logsOf(id).any((line) => line.contains('__LCB_NODE_PORT__')),
      isFalse,
    );

    final stopping = manager.stop(id);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(
      native.calls.any((c) => c.$1 == 'stop' && (c.$2 as Map)['id'] == id),
      isTrue,
    );
    native.events.add({'id': id, 'type': 'exit', 'code': 0});
    await stopping;
    expect(manager.phaseOf(id), NodeProjectPhase.stopped);
    expect(manager.portOf(id), isNull);
  });

  test('原生 start 报错转成可读失败原因', () async {
    final native = FakeNative({
      'installed': true,
      'supported': true,
      'abi': 'arm64-v8a',
    })
      ..startError = PlatformException(
        code: 'NODE_PROJECT',
        message: '当前安装包缺少 Node.js 项目执行器（libnode_runner.so）',
      );
    final manager = managerFor(native);
    addTearDown(manager.dispose);
    final id = await manager.add(
      NodeProject(
        id: '',
        name: 'IPTV 面板',
        directory: projectDir.path,
        entry: 'index.js',
        address: '/interface.m3u',
      ),
    );

    await manager.start(id);
    expect(manager.phaseOf(id), NodeProjectPhase.failed);
    expect(
      manager.errorOf(id),
      '启动失败：当前安装包缺少 Node.js 项目执行器（libnode_runner.so）',
    );
    expect(manager.logsOf(id), isEmpty);
  });

  test('退出码非 0 记为 failed，合法退出记 exited', () async {
    final native = FakeNative({
      'installed': true,
      'supported': true,
      'abi': 'arm64-v8a',
    });
    final manager = managerFor(native);
    addTearDown(manager.dispose);
    final id = await manager.add(
      NodeProject(
        id: '',
        name: 'IPTV 面板',
        directory: projectDir.path,
        entry: 'index.js',
        address: '/interface.m3u',
      ),
    );

    await manager.start(id);
    native.events.add({'id': id, 'type': 'exit', 'code': 3});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(manager.phaseOf(id), NodeProjectPhase.failed);
    expect(manager.exitCodeOf(id), 3);
    expect(manager.errorOf(id), contains('3'));
  });
}
