import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/node_project.dart';

/// 启动一个子进程的方式。默认就是 [Process.start]；测试可注入替身。
typedef NodeProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      String? workingDirectory,
    });

/// 一个 Node.js 项目的运行阶段。
enum NodeProjectPhase {
  /// 没有进程在跑。
  stopped,

  /// 正在拉起进程。
  starting,

  /// 进程已起来；是否监听端口由项目自己决定。
  running,

  /// 进程自行退出且退出码为 0（一次性脚本的正常结束）。
  exited,

  /// 启动失败，或进程以非 0 退出码结束。
  failed,
}

/// 本机 Node.js 项目的登记表与进程托管。
///
/// 一份实例同时管两件事：持久化的项目清单（`node_projects.json`）和每个
/// 项目当前的运行态（进程、退出码、最近一段日志）。资源页只监听这一个对象。
///
/// 首版刻意不做的事：不执行 `npm install`，不解析 `package.json` 的
/// `scripts`——项目要自带依赖，入口脚本自己或表单里填。这样托管层不依赖
/// npm，也避免在用户机器上跑包管理器的网络与副作用。
class NodeProjectManager extends ChangeNotifier {
  NodeProjectManager({
    required this.dataRoot,
    required this.nodePath,
    NodeProcessStarter? starter,
  }) : _starter = starter ?? _defaultStarter;

  static Future<Process> _defaultStarter(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
  }) => Process.start(
    executable,
    arguments,
    workingDirectory: workingDirectory,
  );

  /// 项目数据的落盘目录（应用数据根）。
  final String dataRoot;

  /// Node 可执行文件的绝对路径；空串表示本机没有可用运行时。
  final String nodePath;

  final NodeProcessStarter _starter;

  /// 每个项目保留的内存日志行数上限。
  static const int maxLogLines = 300;

  static const String _fileName = 'node_projects.json';

  final List<NodeProject> _projects = <NodeProject>[];
  final Map<String, _Run> _runs = <String, _Run>{};
  Timer? _logTimer;
  bool _disposed = false;
  int _seq = 0;

  List<NodeProject> get projects => List.unmodifiable(_projects);

  bool get supported => nodePath.isNotEmpty && File(nodePath).existsSync();

  NodeProject? byId(String id) {
    for (final project in _projects) {
      if (project.id == id) return project;
    }
    return null;
  }

  File get _file => File(p.join(dataRoot, _fileName));

  /// 读回已登记的项目。文件不存在或损坏时按空表起步，不阻断资源页。
  ///
  /// 落盘与读取都用同步 IO：文件只有几行 JSON，写在界面回调里不会卡顿，
  /// 也让 widget 测试不必为真实文件 IO 开 runAsync。
  Future<void> load() async {
    final file = _file;
    if (!file.existsSync()) return;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      final raw = decoded is Map ? decoded['projects'] : null;
      if (raw is! List) return;
      final projects = <NodeProject>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final project = NodeProject.fromJson(Map<String, dynamic>.from(item));
        if (project.id.isEmpty ||
            project.directory.isEmpty ||
            project.entry.isEmpty) {
          continue;
        }
        projects.add(project);
      }
      _projects
        ..clear()
        ..addAll(projects);
      _notify();
    } on Object catch (error) {
      debugPrint('LcbNodeProject: unreadable $_fileName: $error');
    }
  }

  /// 登记一个项目，返回它的 id。同目录同入口再次登记时更新已有条目，
  /// 保留原 id，运行态与引用不会断开。
  Future<String> add(NodeProject project) async {
    final existing = _projects.indexWhere(
      (item) =>
          p.equals(
            p.normalize(p.absolute(item.directory)),
            p.normalize(p.absolute(project.directory)),
          ) &&
          item.entry == project.entry,
    );
    if (existing >= 0) {
      final previous = _projects[existing];
      final merged = project.copyWith(
        id: previous.id,
        createdAt: previous.createdAt,
      );
      _projects[existing] = merged;
      _persist();
      _notify();
      return merged.id;
    }
    final created = project.copyWith(
      id: project.id.isEmpty ? _newId() : project.id,
      createdAt: project.createdAt == 0
          ? DateTime.now().millisecondsSinceEpoch
          : project.createdAt,
    );
    _projects.add(created);
    _persist();
    _notify();
    return created.id;
  }

  Future<void> update(NodeProject project) async {
    final index = _projects.indexWhere((item) => item.id == project.id);
    if (index < 0) return;
    final previous = _projects[index];
    _projects[index] = project.copyWith(
      directory: project.directory.trim(),
      entry: project.entry.trim(),
      name: project.name.trim(),
      args: [
        for (final arg in project.args)
          if (arg.isNotEmpty) arg,
      ],
      address: project.address.trim(),
      createdAt: previous.createdAt,
    );
    _persist();
    // 换了目录或入口，跑着的仍是旧程序：直接停掉，免得卡片状态和进程对不上。
    if (p.normalize(previous.directory) !=
            p.normalize(project.directory.trim()) ||
        previous.entry != project.entry.trim()) {
      unawaited(stop(project.id));
    }
    _notify();
  }

  /// 删除一条登记。运行中的进程先停掉，再删记录——直接删记录会把进程留成孤儿。
  Future<void> remove(String id) async {
    await stop(id);
    _runs.remove(id);
    final before = _projects.length;
    _projects.removeWhere((item) => item.id == id);
    if (_projects.length == before) return;
    _persist();
    _notify();
  }

  void _persist() {
    final file = _file;
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(
      jsonEncode({
        'projects': [for (final project in _projects) project.toJson()],
      }),
      flush: true,
    );
    tmp.renameSync(file.path);
  }

  // ---------------------------------------------------------------------------
  // 进程托管
  // ---------------------------------------------------------------------------

  NodeProjectPhase phaseOf(String id) =>
      _runs[id]?.phase ?? NodeProjectPhase.stopped;

  bool isActive(String id) {
    final phase = phaseOf(id);
    return phase == NodeProjectPhase.running ||
        phase == NodeProjectPhase.starting;
  }

  int? pidOf(String id) => _runs[id]?.process?.pid;

  int? exitCodeOf(String id) => _runs[id]?.exitCode;

  String? errorOf(String id) => _runs[id]?.error;

  List<String> logsOf(String id) =>
      List.unmodifiable(_runs[id]?.lines ?? const <String>[]);

  /// 解析并校验入口脚本：必须落在项目目录内，`../` 越界一律拒绝。
  String? entryPathOf(NodeProject project) {
    final entry = project.entry.trim();
    final directory = project.directory.trim();
    if (entry.isEmpty || directory.isEmpty) return null;
    final root = p.normalize(p.absolute(directory));
    final resolved = p.normalize(
      p.isAbsolute(entry) ? entry : p.join(root, entry),
    );
    if (!p.equals(resolved, root) && !p.isWithin(root, resolved)) return null;
    return resolved;
  }

  Future<void> start(String id) async {
    final project = byId(id);
    if (project == null) return;
    final run = _runs.putIfAbsent(id, () => _Run());
    if (run.phase == NodeProjectPhase.starting ||
        run.phase == NodeProjectPhase.running) {
      return;
    }
    if (nodePath.isEmpty || !File(nodePath).existsSync()) {
      _fail(run, '没有可用的 Node.js 运行时');
      return;
    }
    final directory = project.directory.trim();
    if (!Directory(directory).existsSync()) {
      _fail(run, '项目目录不存在');
      return;
    }
    final entryPath = entryPathOf(project);
    if (entryPath == null) {
      _fail(run, '入口脚本不在项目目录内');
      return;
    }
    if (!File(entryPath).existsSync()) {
      _fail(run, '入口脚本不存在：${project.entry}');
      return;
    }
    run
      ..phase = NodeProjectPhase.starting
      ..error = null
      ..exitCode = null
      ..stopping = false
      ..lines.clear();
    _notify();
    try {
      final process = await _starter(
        nodePath,
        [entryPath, ...project.args],
        workingDirectory: directory,
      );
      if (_disposed || !identical(_runs[id], run) || run.stopping) {
        // 启动途中被停掉或删除：新进程不接管，直接清掉。
        await _killTree(process);
        return;
      }
      run.process = process;
      run.phase = NodeProjectPhase.running;
      final suffix = project.args.isEmpty ? '' : ' ${project.args.join(' ')}';
      _appendLog(run, '> node ${p.basename(entryPath)}$suffix');
      _pump(run, process.stdout);
      _pump(run, process.stderr);
      unawaited(
        process.exitCode.then((code) {
          _onExit(id, run, code);
        }),
      );
      _notify();
    } on Object catch (error) {
      _fail(run, '启动失败：$error');
    }
  }

  Future<void> stop(String id) async {
    final run = _runs[id];
    if (run == null) return;
    final process = run.process;
    if (process == null) {
      if (run.phase != NodeProjectPhase.stopped) {
        run
          ..phase = NodeProjectPhase.stopped
          ..exitCode = null
          ..error = null;
        _notify();
      }
      return;
    }
    run.stopping = true;
    try {
      await _killTree(process);
    } on Object {
      process.kill();
    }
    try {
      await process.exitCode.timeout(const Duration(seconds: 5));
    } on Object {
      // 超时未退出：_onExit 仍可能接管；先按已停止落定，不留悬挂状态。
    }
    if (identical(_runs[id], run) && run.phase == NodeProjectPhase.running) {
      run
        ..process = null
        ..phase = NodeProjectPhase.stopped
        ..exitCode = null
        ..error = null
        ..stopping = false;
      _notify();
    }
  }

  Future<void> restart(String id) async {
    await stop(id);
    await start(id);
  }

  void clearLogs(String id) {
    final run = _runs[id];
    if (run == null || run.lines.isEmpty) return;
    run.lines.clear();
    _notify();
  }

  /// 退出应用前停掉全部进程；子进程不会跟着父进程自动退出。
  Future<void> shutdown() async {
    _logTimer?.cancel();
    _logTimer = null;
    final active = <String>[
      for (final entry in _runs.entries)
        if (entry.value.process != null) entry.key,
    ];
    await Future.wait([for (final id in active) stop(id)]);
  }

  void _pump(_Run run, Stream<List<int>> stream) {
    stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) => _appendLog(run, line),
          onError: (Object _) {},
          cancelOnError: false,
        );
  }

  void _appendLog(_Run run, String line) {
    run.lines.add(line);
    while (run.lines.length > maxLogLines) {
      run.lines.removeAt(0);
    }
    // 高频输出的项目每行都重建整页资源列表代价太大；80ms 合并一次通知。
    _logTimer ??= Timer(const Duration(milliseconds: 80), () {
      _logTimer = null;
      _notify();
    });
  }

  void _onExit(String id, _Run run, int code) {
    if (!identical(_runs[id], run) || _disposed) return;
    run.process = null;
    final wasStopping = run.stopping;
    run.stopping = false;
    if (wasStopping) {
      run
        ..phase = NodeProjectPhase.stopped
        ..exitCode = null
        ..error = null;
    } else if (code == 0) {
      run
        ..phase = NodeProjectPhase.exited
        ..exitCode = 0
        ..error = null;
    } else {
      run
        ..phase = NodeProjectPhase.failed
        ..exitCode = code
        ..error = '进程退出，退出码 $code';
    }
    _notify();
  }

  void _fail(_Run run, String message) {
    run
      ..process = null
      ..phase = NodeProjectPhase.failed
      ..error = message
      ..exitCode = null
      ..stopping = false;
    _notify();
  }

  Future<void> _killTree(Process process) async {
    if (Platform.isWindows) {
      // Node 项目常会自己再起子进程（守护外壳、ffmpeg 等）；只杀壳会把它们
      // 留成孤儿，端口和目录都被占住。taskkill /T 连整棵树一起收掉。
      final result = await Process.run('taskkill', [
        '/PID',
        '${process.pid}',
        '/T',
        '/F',
      ]);
      if (result.exitCode != 0) process.kill();
    } else {
      process.kill(ProcessSignal.sigterm);
    }
  }

  String _newId() =>
      'node-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '-${(_seq++).toRadixString(36)}';

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _logTimer?.cancel();
    _logTimer = null;
    for (final run in _runs.values) {
      final process = run.process;
      if (process != null) unawaited(_killTree(process));
    }
    super.dispose();
  }
}

class _Run {
  NodeProjectPhase phase = NodeProjectPhase.stopped;
  Process? process;
  int? exitCode;
  String? error;
  bool stopping = false;
  final List<String> lines = <String>[];
}
