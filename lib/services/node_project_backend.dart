import 'dart:async';
import 'dart:io';

import '../models/node_project.dart';

/// 一个由管理器托管的 Node.js 项目进程句柄。
///
/// 桌面实现包着 [Process]；Android 实现由原生 runner 通道驱动独立进程
/// （见 `node_project_android.dart`）。
abstract class NodeProjectProcess {
  int get pid;
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int> get exitCode;

  /// 结束进程及其子进程树。
  Future<void> terminate();
}

/// 拉起并停止 Node.js 项目的后端。
abstract class NodeProjectBackend {
  /// 启动前检查运行时是否可用；可用返回 null，否则返回给用户看的原因。
  Future<String?> checkAvailable();

  /// 拉起项目进程。[entryPath] 已由管理器校验在项目目录内，
  /// [monitorPath] 是端口上报预加载脚本。
  Future<NodeProjectProcess> launch({
    required String id,
    required NodeProject project,
    required String entryPath,
    required String monitorPath,
    required String workingDirectory,
  });

  /// 释放后端持有的资源（Android 停掉残留进程与前台服务）。
  Future<void> shutdown() async {}
}

/// 桌面后端：用 [nodePath] 直接 `Process.start`。
class DesktopNodeProjectBackend implements NodeProjectBackend {
  DesktopNodeProjectBackend({required this.nodePath});

  final String nodePath;

  @override
  Future<String?> checkAvailable() async {
    if (nodePath.isEmpty || !File(nodePath).existsSync()) {
      return '没有可用的 Node.js 运行时';
    }
    return null;
  }

  @override
  Future<void> shutdown() async {}

  @override
  Future<NodeProjectProcess> launch({
    required String id,
    required NodeProject project,
    required String entryPath,
    required String monitorPath,
    required String workingDirectory,
  }) async {
    // 预加载端口上报脚本：沿用宿主已有 NODE_OPTIONS，路径转正斜杠并加引号，
    // 数据目录含空格时 Node 也能正确解析 --require。
    final monitor = monitorPath.replaceAll('\\', '/');
    final environment = Map<String, String>.from(Platform.environment);
    final require = '--require="$monitor"';
    final carried = environment['NODE_OPTIONS']?.trim() ?? '';
    environment['NODE_OPTIONS'] = carried.isEmpty
        ? require
        : '$require $carried';
    final process = await Process.start(
      nodePath,
      [entryPath, ...project.args],
      workingDirectory: workingDirectory,
      environment: environment,
    );
    return _DesktopNodeProjectProcess(process);
  }
}

class _DesktopNodeProjectProcess implements NodeProjectProcess {
  _DesktopNodeProjectProcess(this._process);

  final Process _process;

  @override
  int get pid => _process.pid;

  @override
  Stream<List<int>> get stdout => _process.stdout;

  @override
  Stream<List<int>> get stderr => _process.stderr;

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  Future<void> terminate() async {
    if (Platform.isWindows) {
      // Node 项目常会自己再起子进程（守护外壳、ffmpeg 等）；只杀壳会把它们
      // 留成孤儿，端口和目录都被占住。taskkill /T 连整棵树一起收掉。
      try {
        final result = await Process.run('taskkill', [
          '/PID',
          '${_process.pid}',
          '/T',
          '/F',
        ]);
        if (result.exitCode != 0) _process.kill();
      } on Object {
        _process.kill();
      }
    } else {
      _process.kill(ProcessSignal.sigterm);
    }
  }
}
