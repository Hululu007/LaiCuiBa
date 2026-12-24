import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/node_project.dart';
import 'node_project_backend.dart';

/// Android 原生 Node 项目通道的方法名约定（与 `NodeProjectRuntime.kt` 对应）。
const String androidNodeProjectChannelName = 'app.laicuiba/node_projects';
const String androidNodeProjectEventsName =
    'app.laicuiba/node_projects/events';

/// 可注入的方法调用器，便于在桌面单测里模拟原生通道。
typedef AndroidNodeProjectInvoke =
    Future<T?> Function<T>(String method, [Object? args]);

/// Android 后端：项目由原生 `libnode_runner.so` 以独立进程运行，日志、退出码
/// 与通道事件都经 MethodChannel / EventChannel 回传。
///
/// 桌面端也能实例化它（注入假的 [invoke] 与 [events]）来验证协议。
class AndroidNodeProjectBackend implements NodeProjectBackend {
  AndroidNodeProjectBackend({
    AndroidNodeProjectInvoke? invoke,
    Stream<Map<dynamic, dynamic>>? events,
  }) : _invoke = invoke ?? _platformInvoke {
    final source =
        events ??
        _eventsChannel.receiveBroadcastStream().map(
          (event) => Map<dynamic, dynamic>.from(event as Map),
        );
    _subscription = source.listen(
      _onEvent,
      onError: (Object _) {},
      cancelOnError: false,
    );
  }

  static const MethodChannel _channel = MethodChannel(
    androidNodeProjectChannelName,
  );
  static const EventChannel _eventsChannel = EventChannel(
    androidNodeProjectEventsName,
  );

  final AndroidNodeProjectInvoke _invoke;
  final Map<String, _AndroidNodeProjectProcess> _processes =
      <String, _AndroidNodeProjectProcess>{};
  late final StreamSubscription<Map<dynamic, dynamic>> _subscription;
  bool _closed = false;

  static Future<T?> _platformInvoke<T>(String method, [Object? args]) =>
      _channel.invokeMethod<T>(method, args);

  @override
  Future<String?> checkAvailable() async {
    final Map<dynamic, dynamic>? raw;
    try {
      raw = await _invoke<Map<dynamic, dynamic>>('state');
    } on PlatformException catch (error) {
      return _platformMessage(error, '查询 Node.js 运行环境失败');
    } on MissingPluginException {
      return '当前安装包缺少 Node.js 项目原生支持';
    }
    if (raw == null) return 'Node 宿主没有应答';
    final supported = raw['supported'] == true;
    final installed = raw['installed'] == true;
    final abi = '${raw['abi'] ?? ''}';
    if (!supported) return '这台设备的架构（$abi）没有对应的 Node.js';
    if (!installed) return '还没有安装 Node.js 运行环境，可到设置里下载安装';
    return null;
  }

  @override
  Future<NodeProjectProcess> launch({
    required String id,
    required NodeProject project,
    required String entryPath,
    required String monitorPath,
    required String workingDirectory,
  }) async {
    final process = _AndroidNodeProjectProcess(
      id: id,
      onTerminate: () => _stop(id),
    );
    // 先登记再发 start：进程刚起来就可能输出，事件必须先有人接住。
    _processes[id] = process;
    try {
      final Map<dynamic, dynamic>? raw;
      try {
        raw = await _invoke<Map<dynamic, dynamic>>('start', {
          'id': id,
          'directory': project.directory,
          'entry': entryPath,
          'args': project.args,
          'monitor': monitorPath,
        });
      } on PlatformException catch (error) {
        throw NodeProjectException(
          _platformMessage(error, '无法启动项目进程'),
        );
      } on MissingPluginException {
        throw const NodeProjectException('当前安装包缺少 Node.js 项目原生支持');
      }
      final pid = (raw?['pid'] as num?)?.toInt() ?? 0;
      if (pid <= 0) {
        throw const NodeProjectException('原生执行器没有返回进程号');
      }
      process.pid = pid;
      return process;
    } on Object {
      _processes.remove(id);
      process.discard();
      rethrow;
    }
  }

  @override
  Future<void> shutdown() async {
    if (_closed) return;
    _closed = true;
    try {
      await _invoke<dynamic>('stopAll');
    } on Object {
      // 退出清理尽力而为；系统会随应用进程退出回收子进程。
    }
    await _subscription.cancel();
  }

  Future<void> _stop(String id) async {
    try {
      await _invoke<dynamic>('stop', {'id': id});
    } on PlatformException catch (error) {
      throw NodeProjectException(
        _platformMessage(error, '停止项目进程失败'),
      );
    } on MissingPluginException {
      throw const NodeProjectException('当前安装包缺少 Node.js 项目原生支持');
    }
  }

  void _onEvent(Map<dynamic, dynamic> event) {
    final id = '${event['id'] ?? ''}';
    final process = _processes[id];
    if (process == null) return;
    final type = '${event['type'] ?? ''}';
    switch (type) {
      case 'stdout':
        process.addLine(process.stdoutController, '${event['line'] ?? ''}');
      case 'stderr':
        process.addLine(process.stderrController, '${event['line'] ?? ''}');
      case 'exit':
        _processes.remove(id);
        process.finish((event['code'] as num?)?.toInt() ?? -1);
    }
  }

  static String _platformMessage(PlatformException error, String fallback) {
    final detail = error.message?.trim() ?? '';
    return detail.isEmpty ? fallback : detail;
  }
}

/// 项目进程相关的可读错误，`toString()` 直接是给用户看的文案。
class NodeProjectException implements Exception {
  const NodeProjectException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _AndroidNodeProjectProcess implements NodeProjectProcess {
  _AndroidNodeProjectProcess({required this.id, required this.onTerminate});

  final String id;
  final Future<void> Function() onTerminate;

  final StreamController<List<int>> stdoutController =
      StreamController<List<int>>();
  final StreamController<List<int>> stderrController =
      StreamController<List<int>>();
  final Completer<int> _exit = Completer<int>();
  bool _finished = false;

  @override
  int pid = 0;

  @override
  Stream<List<int>> get stdout => stdoutController.stream;

  @override
  Stream<List<int>> get stderr => stderrController.stream;

  @override
  Future<int> get exitCode => _exit.future;

  void addLine(StreamController<List<int>> controller, String line) {
    if (_finished || controller.isClosed) return;
    controller.add(utf8.encode('$line\n'));
  }

  void finish(int code) {
    if (_finished) return;
    _finished = true;
    if (!_exit.isCompleted) _exit.complete(code);
    stdoutController.close();
    stderrController.close();
  }

  /// 启动失败时丢弃尚未交给管理器的句柄。
  void discard() {
    _finished = true;
    if (!_exit.isCompleted) _exit.complete(-1);
    stdoutController.close();
    stderrController.close();
  }

  @override
  Future<void> terminate() => onTerminate();
}
