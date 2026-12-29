import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/node_project.dart';
import 'node_project_backend.dart';
import 'node_project_probe.dart';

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

/// 一次 ZIP 项目包导入的结果。
///
/// 成功时 [directory] 是解压后的项目根（落在 `<dataRoot>/node_projects/` 下，
/// 已剥掉压缩包多包的一层顶层目录），[name]/[entry] 是读 `package.json`
/// 得到的表单默认值；失败时 [error] 直接是给用户看的原因。
class NodeProjectImportResult {
  const NodeProjectImportResult({
    required this.directory,
    required this.name,
    required this.entry,
    required this.fileCount,
    this.error,
  });

  const NodeProjectImportResult.failed(String message)
    : directory = '',
      name = '',
      entry = '',
      fileCount = 0,
      error = message;

  final String directory;
  final String name;
  final String entry;
  final int fileCount;
  final String? error;

  bool get ok => error == null;
}

/// 本机 Node.js 项目的登记表与进程托管。
///
/// 一份实例同时管两件事：持久化的项目清单（`node_projects.json`）和每个
/// 项目当前的运行态（进程、退出码、最近一段日志）。资源页只监听这一个对象。
///
/// 项目以 ZIP 包导入：解压到 `<dataRoot>/node_projects/` 下由应用管理的
/// 目录，删除登记时一并清理该目录；用户自己机器上的任意目录只读不删。
///
/// 首版刻意不做的事：不执行 `npm install`，不解析 `package.json` 的
/// `scripts`——项目要自带依赖，入口脚本自己或表单里填。这样托管层不依赖
/// npm，也避免在用户机器上跑包管理器的网络与副作用。
class NodeProjectManager extends ChangeNotifier {
  NodeProjectManager({
    required this.dataRoot,
    this.nodePath = '',
    NodeProjectBackend? backend,
    this.verifyPort,
  }) : _backend = backend ?? DesktopNodeProjectBackend(nodePath: nodePath);

  /// 项目数据的落盘目录（应用数据根）。
  final String dataRoot;

  /// 桌面端 Node 可执行文件的绝对路径；Android 由原生 runner 启动，留空。
  final String nodePath;

  /// 可选的输出路径可达性校验。传入后，检测到多个监听端口时会请求
  /// `127.0.0.1:<port><输出路径>`，选出真正提供 M3U/接口的那个端口。
  final Future<bool> Function(int port, String path)? verifyPort;

  final NodeProjectBackend _backend;

  /// 项目启动成功（进程已拉起）时回调。地址是完整链接时可立即注入直播源；
  /// 只填路径时要等 [onPortDetected] 才有端口可拼。
  void Function(NodeProject project)? onStarted;

  /// 运行时从项目进程捕获到监听端口时回调（每个进程只报第一次）。
  /// `node_projects.json` 里的路径与端口拼成完整地址后由宿主同步成直播源。
  void Function(NodeProject project, int port)? onPortDetected;

  /// 项目记录被编辑保存后回调：已有关联源时同步名称/地址，不新建源。
  void Function(NodeProject project)? onUpdated;

  /// 项目登记被删除后回调：把自动注入的关联源一并清掉。
  void Function(NodeProject project)? onRemoved;

  /// 每个项目保留的内存日志行数上限。
  static const int maxLogLines = 300;

  /// 通过 `NODE_OPTIONS=--require` 预加载进项目 Node 进程的脚本：拦截
  /// `net.Server` 的 listening 事件，把实际监听端口写一行标记到 stdout。
  /// 宿主从日志流里摘出标记并记下端口，项目无需自己声明或固定端口。
  static const String portMonitorSource = r"""'use strict';
// Preloaded via NODE_OPTIONS=--require: reports the first listening port of
// this process to the host through stdout.
const net = require('node:net');
const originalEmit = net.Server.prototype.emit;
net.Server.prototype.emit = function (name, ...args) {
  if (name === 'listening') {
    try {
      const address = this.address();
      if (address && typeof address === 'object' && address.port > 0) {
        process.stdout.write('__LCB_NODE_PORT__:' + address.port + '\n');
      }
    } catch (_) {}
  }
  return Reflect.apply(originalEmit, this, [name, ...args]);
};
""";

  static const String _portMarker = '__LCB_NODE_PORT__:';
  static final RegExp _portMarkerPattern = RegExp(r'__LCB_NODE_PORT__:(\d+)');
  static const String _monitorFileName = '.project-monitor.cjs';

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

  static const String _projectsDirName = 'node_projects';

  /// 导入的项目包统一解压到这里；删除登记时只清理这棵目录树里的目录。
  String get projectsRoot => p.join(dataRoot, _projectsDirName);

  /// 端口上报脚本的落盘路径（放在项目托管目录根下，不参与项目解压）。
  String get monitorScriptPath => p.join(projectsRoot, _monitorFileName);

  String _ensurePortMonitor() {
    final file = File(monitorScriptPath);
    file.parent.createSync(recursive: true);
    if (!file.existsSync() || file.readAsStringSync() != portMonitorSource) {
      file.writeAsStringSync(portMonitorSource, flush: true);
    }
    return file.path;
  }

  /// 目录是否由本管理器托管（在 [projectsRoot] 下面，不是根本身）。
  bool isManagedDirectory(String directory) {
    final root = p.normalize(p.absolute(projectsRoot));
    final target = p.normalize(p.absolute(directory));
    return p.isWithin(root, target);
  }

  /// 为一次导入分配一个唯一目录，同样用于从表单阶段开始的解压落点。
  String allocateProjectDirectory() => p.join(
    projectsRoot,
    'proj-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
        '-${(_seq++).toRadixString(36)}',
  );

  static const int _maxZipFiles = 20000;
  static const int _maxZipBytes = 1024 * 1024 * 1024;

  /// 把 ZIP 项目包解压到 [projectsRoot] 下的新目录并探测默认名称/入口。
  ///
  /// - 常见的「外面再包一层文件夹」压缩包会剥掉那层，项目根落在含
  ///   `package.json`/入口的那一层；
  /// - 绝对路径、盘符、`..` 越界的条目直接拒绝并清掉已解压内容；
  /// - 解压后目录由应用管理：表单取消时调用 [discardProjectDirectory]。
  Future<NodeProjectImportResult> importZip(String zipPath) async {
    final zip = File(zipPath);
    if (!zip.existsSync()) {
      return const NodeProjectImportResult.failed('ZIP 文件不存在');
    }
    // 先认 ZIP 魔数：解码器对任意文本会宽容地当成空包。
    final head = zip.openSync()..setPositionSync(0);
    final magic = head.readSync(4);
    head.closeSync();
    if (magic.length < 4 ||
        magic[0] != 0x50 ||
        magic[1] != 0x4B ||
        !((magic[2] == 0x03 && magic[3] == 0x04) ||
            (magic[2] == 0x05 && magic[3] == 0x06) ||
            (magic[2] == 0x07 && magic[3] == 0x08))) {
      return const NodeProjectImportResult.failed('不是有效的 ZIP 项目包');
    }
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final stagingPath = p.join(projectsRoot, '.import-$stamp');
    final targetPath = allocateProjectDirectory();
    // 解压上千个文件是同步文件 IO，放到后台 isolate 里做，界面只显示「解压中…」。
    final outcome = await Isolate.run(
      () => _extractZipPackage(zipPath, stagingPath, targetPath),
    );
    final error = outcome.error;
    if (error != null) {
      return NodeProjectImportResult.failed(error);
    }
    final probe = await probeNodeProject(outcome.directory);
    return NodeProjectImportResult(
      directory: outcome.directory,
      name: probe.name,
      entry: probe.entry,
      fileCount: outcome.fileCount,
    );
  }


  /// 在 [dir] 起 [depth] 层内找含 `package.json` 的目录，不进 `node_modules`。
  static void _collectPackageRoots(
    Directory dir,
    int depth,
    List<Directory> out,
  ) {
    if (depth < 0) return;
    if (File(p.join(dir.path, 'package.json')).existsSync()) {
      out.add(dir);
      return;
    }
    List<FileSystemEntity> children;
    try {
      children = dir.listSync();
    } on Object {
      return;
    }
    for (final child in children) {
      if (child is! Directory) continue;
      if (p.basename(child.path) == 'node_modules') continue;
      _collectPackageRoots(child, depth - 1, out);
    }
  }

  static bool _isSafeZipPath(String raw) {
    if (raw.isEmpty) return false;
    if (raw.startsWith('/') || raw.contains(':')) return false;
    final normalized = p.posix.normalize(raw);
    if (normalized == '.') return false;
    if (normalized == '..' || normalized.startsWith('../')) return false;
    return true;
  }

  /// 删除托管目录里的项目文件夹（如导入后在表单里取消）。非托管目录绝不删。
  void discardProjectDirectory(String directory) {
    if (!isManagedDirectory(directory)) return;
    final dir = Directory(directory);
    if (!dir.existsSync()) return;
    try {
      dir.deleteSync(recursive: true);
    } on Object {
      // 目录被占时留待下次清理，不阻断用户。
    }
  }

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
    _emit(onUpdated, _projects[index]);
  }

  /// 删除一条登记。运行中的进程先停掉，再删记录与托管目录——直接删记录会把
  /// 进程留成孤儿，也会把解压出来的项目文件留在数据目录里。
  /// 登记在外部目录的项目只删记录，不动用户自己的文件。
  Future<void> remove(String id) async {
    await stop(id);
    _runs.remove(id);
    final gone = byId(id);
    final directory = gone?.directory ?? '';
    final before = _projects.length;
    _projects.removeWhere((item) => item.id == id);
    if (_projects.length == before) return;
    discardProjectDirectory(directory);
    _persist();
    _notify();
    if (gone != null) _emit(onRemoved, gone);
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

  /// 当前这次运行检测到的监听端口；未运行或项目还没开始监听时为 null。
  int? portOf(String id) => _runs[id]?.port;

  /// 项目当前的访问地址：路径写法需要已检测到端口，完整链接直接可用。
  String outputUrlOf(NodeProject project) =>
      project.liveOutputUrlFor(portOf(project.id));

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
    run
      ..phase = NodeProjectPhase.starting
      ..error = null
      ..exitCode = null
      ..stopping = false
      ..port = null
      ..lines.clear();
    _notify();
    try {
      final unavailable = await _backend.checkAvailable();
      if (_disposed || !identical(_runs[id], run) || run.stopping) return;
      if (unavailable != null) {
        _fail(run, unavailable);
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
      final process = await _backend.launch(
        id: id,
        project: project,
        entryPath: entryPath,
        monitorPath: _ensurePortMonitor(),
        workingDirectory: directory,
      );
      if (_disposed || !identical(_runs[id], run) || run.stopping) {
        // 启动途中被停掉或删除：新进程不接管，直接清掉。
        await process.terminate();
        return;
      }
      run.process = process;
      run.phase = NodeProjectPhase.running;
      final suffix = project.args.isEmpty ? '' : ' ${project.args.join(' ')}';
      _appendLog(run, '> node ${p.basename(entryPath)}$suffix');
      _pump(id, run, process.stdout, watchPort: true);
      _pump(id, run, process.stderr);
      unawaited(
        process.exitCode.then((code) {
          _onExit(id, run, code);
        }),
      );
      _notify();
      _emit(onStarted, project);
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
          ..error = null
          ..port = null;
        _notify();
      }
      return;
    }
    run.stopping = true;
    run.cancelPortSelection();
    try {
      await process.terminate();
    } on Object {
      // 终止请求失败也要继续等退出事件，下面的超时兜底会落定状态。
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
        ..port = null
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
    await _backend.shutdown();
  }

  void _pump(
    String id,
    _Run run,
    Stream<List<int>> stream, {
    bool watchPort = false,
  }) {
    stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
          (line) =>
              watchPort ? _onStdoutLine(id, run, line) : _appendLog(run, line),
          onError: (Object _) {},
          cancelOnError: false,
        );
  }

  /// 项目 stdout 的一行：摘出端口标记并记录监听端口，其余原样进日志。
  void _onStdoutLine(String id, _Run run, String line) {
    if (!line.contains(_portMarker)) {
      _appendLog(run, line);
      return;
    }
    var found = false;
    for (final match in _portMarkerPattern.allMatches(line)) {
      final port = int.tryParse(match.group(1) ?? '');
      if (port == null || port <= 0 || port > 65535) continue;
      found = true;
      _recordPort(id, run, port);
      break;
    }
    final rest = found ? line.replaceAll(_portMarkerPattern, '').trim() : line;
    if (rest.isNotEmpty) _appendLog(run, rest);
  }

  void _recordPort(String id, _Run run, int port) {
    if (_disposed ||
        !identical(_runs[id], run) ||
        run.process == null ||
        run.stopping ||
        run.port != null) {
      return;
    }
    final project = byId(id);
    final spec = project?.outputSpec ?? '';
    final needsVerification =
        verifyPort != null && spec.startsWith('/') && !spec.contains('://');
    if (!needsVerification) {
      _applyPort(id, run, port);
      return;
    }
    // 守护型项目可能先报自更新面板端口、再报业务端口；收集一小段时间内的
    // 候选端口，再用登记的输出路径逐个探测，避免把 404 面板注入成直播源。
    if (!run.pendingPorts.contains(port)) {
      run.pendingPorts.add(port);
      _appendLog(run, '[端口] 收到候选监听端口 $port');
    }
    run.portSelectTimer?.cancel();
    run.portSelectTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(_selectPort(id, run, spec));
    });
  }

  Future<void> _selectPort(String id, _Run run, String spec) async {
    final probe = verifyPort;
    if (probe == null || _disposed || !identical(_runs[id], run)) return;
    for (var attempt = 0; attempt < 3; attempt++) {
      for (final port in run.pendingPorts) {
        if (_disposed || !identical(_runs[id], run) || run.port != null) return;
        bool ok = false;
        try {
          ok = await probe(port, spec);
        } on Object {
          ok = false;
        }
        if (ok) {
          _applyPort(id, run, port);
          return;
        }
      }
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 700));
        if (_disposed || !identical(_runs[id], run) || run.port != null) return;
      }
    }
    // 所有候选都暂时不可用（例如业务服务启动较慢）时，退回最后一个端口，
    // 至少让界面显示候选地址，后续日志仍会保留各端口供排查。
    if (run.pendingPorts.isNotEmpty) {
      _applyPort(id, run, run.pendingPorts.last);
    }
  }

  void _applyPort(String id, _Run run, int port) {
    if (_disposed ||
        !identical(_runs[id], run) ||
        run.process == null ||
        run.stopping ||
        run.port != null) {
      return;
    }
    run.port = port;
    run.portSelectTimer?.cancel();
    _appendLog(run, '[端口] 已检测到监听端口 $port');
    _notify();
    final project = byId(id);
    if (project != null) _emitPort(project, port);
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
    run.cancelPortSelection();
    run.process = null;
    run.port = null;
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
    run.cancelPortSelection();
    run
      ..process = null
      ..phase = NodeProjectPhase.failed
      ..error = message
      ..exitCode = null
      ..port = null
      ..stopping = false;
    _notify();
  }

  String _newId() =>
      'node-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
      '-${(_seq++).toRadixString(36)}';

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  /// 回调异常留在管理器内部：一个监听者写盘失败不能让启动流程失败。
  void _emit(void Function(NodeProject project)? callback, NodeProject project) {
    if (callback == null) return;
    try {
      callback(project);
    } on Object catch (error) {
      debugPrint('LcbNodeProject: callback failed: $error');
    }
  }

  void _emitPort(NodeProject project, int port) {
    final callback = onPortDetected;
    if (callback == null) return;
    try {
      callback(project, port);
    } on Object catch (error) {
      debugPrint('LcbNodeProject: port callback failed: $error');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _logTimer?.cancel();
    _logTimer = null;
    for (final run in _runs.values) {
      run.cancelPortSelection();
      final process = run.process;
      if (process != null) unawaited(process.terminate());
    }
    super.dispose();
  }
}

class _Run {
  NodeProjectPhase phase = NodeProjectPhase.stopped;
  NodeProjectProcess? process;
  int? exitCode;
  int? port;
  String? error;
  bool stopping = false;
  Timer? portSelectTimer;
  final List<int> pendingPorts = <int>[];
  final List<String> lines = <String>[];

  void cancelPortSelection() {
    portSelectTimer?.cancel();
    portSelectTimer = null;
    pendingPorts.clear();
  }
}

/// 后台 isolate 里完成的一次解压结果，只含可跨 isolate 传递的简单字段。
class _ZipExtractOutcome {
  const _ZipExtractOutcome({
    required this.directory,
    required this.fileCount,
  }) : error = null;

  const _ZipExtractOutcome.failed(String message)
    : directory = '',
      fileCount = 0,
      error = message;

  final String directory;
  final int fileCount;
  final String? error;
}

/// 在后台 isolate 里把 ZIP 项目包解压到 [targetPath]。
///
/// 存在的 `stagingPath` 是解压草稿目录：剥掉顶层壳目录后剩余的文件随草稿
/// 一起删掉，最终只留下项目根 [targetPath]。
_ZipExtractOutcome _extractZipPackage(
  String zipPath,
  String stagingPath,
  String targetPath,
) {
  final staging = Directory(stagingPath);
  if (staging.existsSync()) {
    try {
      staging.deleteSync(recursive: true);
    } on Object {
      // 上次的草稿目录清不掉也继续建新的。
    }
  }
  staging.createSync(recursive: true);

  _ZipExtractOutcome fail(String message) {
    try {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
    } on Object {
      // 尽力清理。
    }
    return message.isEmpty
        ? const _ZipExtractOutcome.failed('解压失败')
        : _ZipExtractOutcome.failed(message);
  }

  // 流式解压：大包不解进内存；input 必须等整个遍历读完再关。
  final input = InputFileStream(zipPath);
  var files = 0;
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
    } on Object {
      return fail('不是有效的 ZIP 项目包');
    }
    var bytes = 0;
    for (final entry in archive) {
      if (!entry.isFile) continue;
      final raw = entry.name.replaceAll('\\', '/');
      if (!NodeProjectManager._isSafeZipPath(raw)) {
        return fail('项目包含不安全的路径：$raw');
      }
      files++;
      if (files > NodeProjectManager._maxZipFiles) {
        return fail('项目文件数超过 ${NodeProjectManager._maxZipFiles}');
      }
      bytes += entry.size;
      if (bytes > NodeProjectManager._maxZipBytes) {
        return fail('项目解压后体积超过 1GB');
      }
      final out = File(p.join(stagingPath, p.posix.normalize(raw)));
      if (!p.isWithin(
        p.normalize(p.absolute(stagingPath)),
        p.normalize(p.absolute(out.path)),
      )) {
        return fail('项目包含不安全的路径：$raw');
      }
      out.parent.createSync(recursive: true);
      out.writeAsBytesSync(entry.content, flush: true);
    }
    if (files == 0) {
      return fail('ZIP 里没有任何文件');
    }
  } on Object catch (error) {
    return fail('解压失败：$error');
  } finally {
    input.close();
  }

  try {
    // 剥掉唯一的顶层文件夹（压缩包常见的「套一层目录」）。
    var root = staging;
    for (var depth = 0; depth < 3; depth++) {
      final children = root.listSync();
      if (children.length != 1 || children.single is! Directory) break;
      root = children.single as Directory;
    }
    // 包根还夹着说明文件/多个顶层项、项目在唯一子目录里（如
    // README + iptv/package.json）：下钻到含 package.json 的那一层，
    // 前提是整包里恰好只找到一个。
    if (!File(p.join(root.path, 'package.json')).existsSync()) {
      final candidates = <Directory>[];
      NodeProjectManager._collectPackageRoots(root, 3, candidates);
      if (candidates.length == 1) root = candidates.single;
    }

    final target = Directory(targetPath);
    target.parent.createSync(recursive: true);
    if (p.equals(p.normalize(root.path), p.normalize(staging.path))) {
      staging.renameSync(targetPath);
      return _ZipExtractOutcome(directory: targetPath, fileCount: files);
    }
    root.renameSync(targetPath);
    try {
      staging.deleteSync(recursive: true);
    } on Object {
      // 壳目录清不掉不影响项目本身。
    }
    return _ZipExtractOutcome(directory: targetPath, fileCount: files);
  } on Object catch (error) {
    return fail('解压失败：$error');
  }
}
