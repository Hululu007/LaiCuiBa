import 'dart:async';
import 'dart:io' show Platform;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/node_project.dart';
import '../../services/node_project_manager.dart';
import '../../services/system_browser.dart';
import 'lcb_dialog_shell.dart';
import 'remote_dialog_scope.dart';
import 'remote_focusable.dart';

/// 资源页里 Node.js 项目卡片与弹窗的共用宽度，和资源页其它弹窗一致。
const double _sheetWidth = 558;

Widget _sheet({
  required String title,
  required Widget child,
  EdgeInsetsGeometry? padding,
  Key? shellKey,
}) {
  return LcbDialogShell(
    title: title,
    width: _sheetWidth,
    shellKey: shellKey,
    bottomPadding: 0,
    child: Padding(
      padding:
          padding ?? const EdgeInsets.fromLTRB(4, LcbDialogShell.titleGap, 4, 18),
      child: child,
    ),
  );
}

TextStyle _hintStyle() => TextStyle(
  fontSize: LcbType.label,
  height: 1.5,
  color: LcbColors.textTertiary,
);

// ---------------------------------------------------------------------------
// 登记 / 编辑表单
// ---------------------------------------------------------------------------

/// 添加或编辑一个 Node.js 项目。添加入口上传 ZIP 项目包，由管理器解压到
/// 应用数据目录后再登记；编辑只改名称/入口/参数/地址，目录不再换。
Future<void> showNodeProjectDialog(
  BuildContext context, {
  NodeProject? project,
}) {
  return showRemoteDialog<void>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => _NodeProjectForm(project: project),
  );
}

class _NodeProjectForm extends StatefulWidget {
  const _NodeProjectForm({this.project});

  final NodeProject? project;

  @override
  State<_NodeProjectForm> createState() => _NodeProjectFormState();
}

class _NodeProjectFormState extends State<_NodeProjectForm> {
  late final TextEditingController _name;
  late final TextEditingController _entry;
  late final TextEditingController _args;
  late final TextEditingController _address;
  String? _error;
  bool _saving = false;

  /// 添加模式：已解压但尚未登记的项目目录（由管理器托管）。
  String? _packageDir;
  int _packageFiles = 0;
  bool _extracting = false;

  /// 解压后的项目已登记（或正在保存），dispose 时不再清理目录。
  bool _adopted = false;
  NodeProjectManager? _manager;

  bool get _editing => widget.project != null;

  @override
  void initState() {
    super.initState();
    final project = widget.project;
    _name = TextEditingController(text: project?.name ?? '');
    _entry = TextEditingController(text: project?.entry ?? '');
    _args = TextEditingController(text: project?.args.join(' ') ?? '');
    _address = TextEditingController(text: project?.address ?? '');
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _manager ??= StoreScope.of(context).nodeProjects;
  }

  @override
  void dispose() {
    // 选了包又直接关掉表单：解压出来的文件不留在数据目录里。
    final staged = _packageDir;
    if (staged != null && !_adopted) {
      _manager?.discardProjectDirectory(staged);
    }
    _name.dispose();
    _entry.dispose();
    _args.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _pickPackage() async {
    if (_extracting || _saving) return;
    const group = XTypeGroup(label: 'ZIP 项目包', extensions: ['zip']);
    final file = await openFile(acceptedTypeGroups: const [group]);
    if (file == null || !mounted) return;
    final manager = StoreScope.of(context).nodeProjects;
    if (manager == null) {
      setState(() => _error = '当前平台不支持本机 Node.js 项目');
      return;
    }
    _manager = manager;
    setState(() {
      _extracting = true;
      _error = null;
    });
    final result = await manager.importZip(file.path);
    if (!mounted) {
      if (result.ok) manager.discardProjectDirectory(result.directory);
      return;
    }
    setState(() {
      _extracting = false;
      if (!result.ok) {
        _error = result.error;
        return;
      }
      final previous = _packageDir;
      if (previous != null && previous != result.directory) {
        manager.discardProjectDirectory(previous);
      }
      _packageDir = result.directory;
      _packageFiles = result.fileCount;
      // 只填空字段：用户已经改过的名称/入口不被探测结果覆盖。
      if (_name.text.trim().isEmpty) _name.text = result.name;
      if (_entry.text.trim().isEmpty) _entry.text = result.entry;
    });
  }

  Future<void> _save() async {
    if (_saving || _extracting) return;
    final manager = StoreScope.of(context).nodeProjects;
    if (manager == null) {
      setState(() => _error = '当前平台不支持本机 Node.js 项目');
      return;
    }
    final existing = widget.project;
    final directory = existing?.directory ?? _packageDir ?? '';
    final entry = _entry.text.trim();
    if (directory.isEmpty) {
      setState(() => _error = '先选择 ZIP 项目包');
      return;
    }
    if (entry.isEmpty) {
      setState(() => _error = '填一个入口脚本，例如 index.js');
      return;
    }
    final rawAddress = _address.text.trim();
    if (rawAddress.isEmpty) {
      setState(() => _error = '填一个输出路径，例如 /interface.m3u');
      return;
    }
    final address = nodeOutputSpecOf(rawAddress);
    if (address.isEmpty) {
      setState(
        () => _error = '输出路径填 /interface.m3u 这样的路径，或完整 http(s) 地址',
      );
      return;
    }
    final name = _name.text.trim().isEmpty
        ? directory.split(RegExp(r'[/\\]')).last
        : _name.text.trim();
    final args = [
      for (final part in _args.text.trim().split(RegExp(r'\s+')))
        if (part.isNotEmpty) part,
    ];
    setState(() {
      _saving = true;
      _error = null;
    });
    if (existing != null) {
      await manager.update(
        existing.copyWith(
          name: name,
          entry: entry,
          args: args,
          address: address,
        ),
      );
    } else {
      _adopted = true;
      await manager.add(
        NodeProject(
          id: '',
          name: name,
          directory: directory,
          entry: entry,
          args: args,
          address: address,
        ),
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    final editing = _editing;
    final runtimeLabel = Platform.isAndroid
        ? '设置里安装的 Node.js 运行环境'
        : '应用自带的 Node.js';
    return _sheet(
      title: editing ? '编辑 Node.js 项目' : '添加 Node.js 项目',
      shellKey: const ValueKey('node-project-form'),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (editing)
              _LibraryField(
                text: widget.project!.directory,
                hint: '项目目录（由应用管理）',
              )
            else
              _ZipPackageField(
                extracting: _extracting,
                directory: _packageDir,
                fileCount: _packageFiles,
                onPick: _pickPackage,
              ),
            const SizedBox(height: 12),
            LcbDialogField(
              controller: _name,
              hint: '名称（如：IPTV 面板）',
              icon: CupertinoIcons.tag,
            ),
            const SizedBox(height: 12),
            LcbDialogField(
              controller: _entry,
              hint: '入口脚本（相对项目目录，如 index.js）',
              icon: CupertinoIcons.doc_text,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            const SizedBox(height: 12),
            LcbDialogField(
              controller: _args,
              hint: '启动参数（空格分隔，可不填）',
              icon: CupertinoIcons.chevron_left_slash_chevron_right,
            ),
            const SizedBox(height: 12),
            LcbDialogField(
              controller: _address,
              hint: '输出路径（必填，如 /interface.m3u）',
              icon: CupertinoIcons.link,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
            ),
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(
                error,
                style: TextStyle(fontSize: LcbType.caption, color: LcbColors.sysRed),
              ),
            ],
            const SizedBox(height: 14),
            LcbDialogButton(
              label: editing ? '保存' : '登记项目',
              onPressed: _saving || _extracting ? null : _save,
            ),
            const SizedBox(height: 10),
            LcbDialogNote(
              text: editing
                  ? '运行时用$runtimeLabel直接跑入口脚本；不执行 npm 安装，'
                      '依赖由项目包自带。端口启动后自动检测，不用自己填；检测到'
                      '端口后，按输出路径（如 /interface.m3u）自动生成一个可切换'
                      '的直播源。'
                  : 'ZIP 项目包会解压到应用数据目录，用$runtimeLabel直接跑'
                      '入口脚本；不执行 npm 安装，依赖请随包带上。端口启动后自动'
                      '检测，不用自己填；检测到端口后，按输出路径（如 /interface.m3u）'
                      '自动生成一个可切换的直播源。删除项目时解压出来的文件与自动'
                      '生成的源一并清理。',
            ),
          ],
        ),
      ),
    );
  }
}

/// 添加模式的 ZIP 选择行：灰底 49 高，右侧「选择 ZIP」按钮。
class _ZipPackageField extends StatelessWidget {
  const _ZipPackageField({
    required this.extracting,
    required this.directory,
    required this.fileCount,
    required this.onPick,
  });

  final bool extracting;
  final String? directory;
  final int fileCount;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final chosen = directory != null;
    final String label;
    if (extracting) {
      label = '正在解压项目包…';
    } else if (chosen) {
      label = '已解压 · $fileCount 个文件';
    } else {
      label = 'ZIP 项目包（必选）';
    }
    return Container(
      height: 49,
      decoration: BoxDecoration(
        color: LcbColors.searchFill,
        borderRadius: BorderRadius.circular(LcbRadius.field),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 38,
            child: Icon(
              chosen ? CupertinoIcons.folder : CupertinoIcons.archivebox,
              size: 17,
              color: chosen ? LcbColors.primary : LcbColors.dialogQuiet,
            ),
          ),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.title,
                color: chosen ? LcbColors.text : LcbColors.fieldHint,
              ),
            ),
          ),
          TextButton(
            key: const ValueKey('node-project-pick-zip'),
            onPressed: extracting ? null : onPick,
            child: Text(
              extracting ? '解压中…' : (chosen ? '重选 ZIP' : '选择 ZIP'),
              style: TextStyle(fontSize: LcbType.body, color: LcbColors.primary),
            ),
          ),
        ],
      ),
    );
  }
}

/// 编辑模式的只读目录行：目录由导入时决定，不再让用户改路径。
class _LibraryField extends StatelessWidget {
  const _LibraryField({required this.text, required this.hint});

  final String text;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 49,
      decoration: BoxDecoration(
        color: LcbColors.searchFill,
        borderRadius: BorderRadius.circular(LcbRadius.field),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 38,
            child: Icon(
              CupertinoIcons.folder,
              size: 17,
              color: LcbColors.dialogQuiet,
            ),
          ),
          Expanded(
            child: Text(
              text.isEmpty ? hint : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.title,
                color: text.isEmpty ? LcbColors.fieldHint : LcbColors.text,
              ),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 卡片 ⋯ 菜单
// ---------------------------------------------------------------------------

enum _NodeAction { start, stop, restart, logs, edit, delete }

Future<void> showNodeProjectMenu(
  BuildContext context,
  NodeProject project,
) async {
  final manager = StoreScope.of(context).nodeProjects;
  if (manager == null) return;
  final active = manager.isActive(project.id);
  final action = await showRemoteDialog<_NodeAction>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => _NodeProjectMenu(project: project, active: active),
  );
  if (action == null || !context.mounted) return;
  switch (action) {
    case _NodeAction.start:
      await manager.start(project.id);
    case _NodeAction.stop:
      await manager.stop(project.id);
    case _NodeAction.restart:
      await manager.restart(project.id);
    case _NodeAction.logs:
      if (context.mounted) await showNodeProjectPanel(context, project.id);
    case _NodeAction.edit:
      final current = manager.byId(project.id);
      if (current != null && context.mounted) {
        await showNodeProjectDialog(context, project: current);
      }
    case _NodeAction.delete:
      if (!context.mounted) return;
      final ok = await showDeleteNodeProjectsConfirm(context, 1);
      if (ok != true) return;
      await manager.remove(project.id);
  }
}

class _NodeProjectMenu extends StatelessWidget {
  const _NodeProjectMenu({required this.project, required this.active});

  final NodeProject project;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return _sheet(
      title: project.name,
      padding: const EdgeInsets.fromLTRB(6, LcbDialogShell.titleGap, 0, 18),
      child: Container(
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbRadius.panel),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _NodeMenuRow(
              label: active ? '停止' : '启动',
              onTap: () => Navigator.of(context).pop(
                active ? _NodeAction.stop : _NodeAction.start,
              ),
            ),
            if (active)
              _NodeMenuRow(
                label: '重新启动',
                onTap: () => Navigator.of(context).pop(_NodeAction.restart),
              ),
            _NodeMenuRow(
              label: '查看日志',
              onTap: () => Navigator.of(context).pop(_NodeAction.logs),
            ),
            _NodeMenuRow(
              label: '编辑',
              onTap: () => Navigator.of(context).pop(_NodeAction.edit),
            ),
            _NodeMenuRow(
              label: '删除',
              danger: true,
              showDivider: false,
              onTap: () => Navigator.of(context).pop(_NodeAction.delete),
            ),
          ],
        ),
      ),
    );
  }
}

/// 与资源卡片 ⋯ 菜单同一套行样式：50 高、左 16、分隔线内缩进。
class _NodeMenuRow extends StatefulWidget {
  const _NodeMenuRow({
    required this.label,
    required this.onTap,
    this.danger = false,
    this.showDivider = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool danger;
  final bool showDivider;

  @override
  State<_NodeMenuRow> createState() => _NodeMenuRowState();
}

class _NodeMenuRowState extends State<_NodeMenuRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: RemoteGestureDetector(
            onTap: widget.onTap,
            behavior: HitTestBehavior.opaque,
            child: Container(
              color: _hovered ? LcbColors.searchFill : Colors.transparent,
              padding: const EdgeInsets.only(left: 16),
              child: SizedBox(
                height: 50,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.label,
                    style: TextStyle(
                      fontSize: LcbType.subtitle,
                      fontWeight: FontWeight.w600,
                      color: widget.danger ? LcbColors.sysRed : LcbColors.text,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (widget.showDivider)
          const Divider(height: 1, thickness: 0.5, color: Color(0xFFEDEDF0)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// 运行面板（状态 + 启停 + 日志）
// ---------------------------------------------------------------------------

Future<void> showNodeProjectPanel(BuildContext context, String id) {
  return showRemoteDialog<void>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => _NodeProjectPanel(projectId: id),
  );
}

class _NodeProjectPanel extends StatelessWidget {
  const _NodeProjectPanel({required this.projectId});

  final String projectId;

  @override
  Widget build(BuildContext context) {
    final manager = StoreScope.of(context).nodeProjects;
    if (manager == null) {
      return _sheet(
        title: 'Node.js 项目',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(
            child: Text('当前平台不支持本机 Node.js 项目', style: _hintStyle()),
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: manager,
      builder: (context, _) {
        final project = manager.byId(projectId);
        if (project == null) {
          return _sheet(
            title: 'Node.js 项目',
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Center(child: Text('项目已被删除', style: _hintStyle())),
            ),
          );
        }
        final phase = manager.phaseOf(project.id);
        final active = manager.isActive(project.id);
        final logs = manager.logsOf(project.id);
        final resolvedUrl = manager.outputUrlOf(project);
        final outputSpec = project.outputSpec;
        return _sheet(
          title: project.name,
          shellKey: const ValueKey('node-project-panel'),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _StatusLine(
                  project: project,
                  manager: manager,
                  phase: phase,
                ),
                const SizedBox(height: 6),
                Text(
                  '入口：${project.entry} · 目录：${project.directory}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: _hintStyle(),
                ),
                if (resolvedUrl.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  _AddressLine(address: resolvedUrl),
                ] else if (outputSpec.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    active
                        ? '路径：$outputSpec · 正在检测监听端口…'
                        : '路径：$outputSpec · 启动后自动检测端口并生成访问地址',
                    style: _hintStyle(),
                  ),
                ] else ...[
                  const SizedBox(height: 8),
                  Text(
                    project.address.trim().isEmpty
                        ? '未填输出路径：启动后不生成可切换的直播源，可在「编辑」里补上。'
                        : '输出路径格式无效：启动后不生成直播源，可在「编辑」里改成 /interface.m3u 这样的路径。',
                    style: _hintStyle().copyWith(color: LcbColors.sysOrange),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: LcbDialogButton(
                        label: active ? '停止' : '启动',
                        onPressed: () async {
                          if (active) {
                            await manager.stop(project.id);
                          } else {
                            await manager.start(project.id);
                          }
                        },
                      ),
                    ),
                    if (active) ...[
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 112,
                        child: LcbDialogButton(
                          label: '重启',
                          fill: LcbColors.searchFill,
                          foreground: LcbColors.text,
                          onPressed: () => manager.restart(project.id),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      '日志',
                      style: TextStyle(
                        fontSize: LcbType.bodyLarge,
                        fontWeight: FontWeight.w600,
                        color: LcbColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '最近 ${NodeProjectManager.maxLogLines} 行',
                      style: TextStyle(
                        fontSize: LcbType.label,
                        color: LcbColors.textTertiary,
                      ),
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: logs.isEmpty
                          ? null
                          : () => manager.clearLogs(project.id),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        '清空',
                        style: TextStyle(
                          fontSize: LcbType.body,
                          color: logs.isEmpty
                              ? LcbColors.textTertiary
                              : LcbColors.primary,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => showNodeProjectDialog(
                        context,
                        project: project,
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        '编辑',
                        style: TextStyle(
                          fontSize: LcbType.body,
                          color: LcbColors.primary,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () async {
                        final ok = await showDeleteNodeProjectsConfirm(
                          context,
                          1,
                        );
                        if (ok != true || !context.mounted) return;
                        await manager.remove(project.id);
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        '删除',
                        style: TextStyle(
                          fontSize: LcbType.body,
                          color: LcbColors.sysRed,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                _NodeLogView(lines: logs),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.project,
    required this.manager,
    required this.phase,
  });

  final NodeProject project;
  final NodeProjectManager manager;
  final NodeProjectPhase phase;

  String get _text {
    switch (phase) {
      case NodeProjectPhase.starting:
        return '启动中…';
      case NodeProjectPhase.running:
        final pid = manager.pidOf(project.id);
        return pid == null ? '运行中' : '运行中 · PID $pid';
      case NodeProjectPhase.exited:
        return '已结束（退出码 0）';
      case NodeProjectPhase.failed:
        return manager.errorOf(project.id) ?? '启动失败';
      case NodeProjectPhase.stopped:
        return '已停止';
    }
  }

  Color get _color {
    switch (phase) {
      case NodeProjectPhase.running:
      case NodeProjectPhase.starting:
        return LcbColors.sysGreen;
      case NodeProjectPhase.failed:
        return LcbColors.sysRed;
      case NodeProjectPhase.exited:
      case NodeProjectPhase.stopped:
        return LcbColors.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(CupertinoIcons.circle_fill, size: 8, color: _color),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            _text,
            style: TextStyle(
              fontSize: LcbType.bodyLarge,
              fontWeight: FontWeight.w600,
              color: _color,
            ),
          ),
        ),
      ],
    );
  }
}

class _AddressLine extends StatelessWidget {
  const _AddressLine({required this.address});

  final String address;

  Future<void> _open(BuildContext context) async {
    final uri = Uri.tryParse(address.trim());
    if (uri == null || !uri.hasScheme) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('输出地址不是有效的网址')),
      );
      return;
    }
    await openInSystemBrowser(uri);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(CupertinoIcons.link, size: 14, color: LcbColors.primary),
        const SizedBox(width: 6),
        Expanded(
          child: RemoteGestureDetector(
            onTap: () => _open(context),
            debugLabel: 'node-address',
            child: Text(
              address,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.body,
                color: LcbColors.primary,
                decoration: TextDecoration.underline,
                decorationColor: LcbColors.primary,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 面板里的日志区：等宽小字、灰底圆角、自动滚到底，翻看旧行时暂停跟随。
class _NodeLogView extends StatefulWidget {
  const _NodeLogView({required this.lines});

  final List<String> lines;

  @override
  State<_NodeLogView> createState() => _NodeLogViewState();
}

class _NodeLogViewState extends State<_NodeLogView> {
  final ScrollController _scroll = ScrollController();
  bool _follow = true;

  @override
  void didUpdateWidget(covariant _NodeLogView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.lines.length != oldWidget.lines.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToEnd());
    }
  }

  void _jumpToEnd() {
    if (!mounted || !_follow || !_scroll.hasClients) return;
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lines = widget.lines;
    return Container(
      key: const ValueKey('node-log-view'),
      height: 240,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: LcbColors.searchFill,
        borderRadius: BorderRadius.circular(LcbRadius.control),
      ),
      child: lines.isEmpty
          ? Center(
              child: Text('启动后输出会显示在这里', style: _hintStyle()),
            )
          : NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification is ScrollUpdateNotification ||
                    notification is ScrollEndNotification) {
                  // 用户自己往上翻旧日志时不再强行拉回底部。
                  _follow = notification.metrics.extentAfter < 24;
                }
                return false;
              },
              child: SingleChildScrollView(
                controller: _scroll,
                child: SelectableText(
                  lines.join('\n'),
                  style: TextStyle(
                    fontSize: LcbType.label,
                    height: 1.5,
                    fontFamily: 'monospace',
                    fontFamilyFallback: const ['Consolas', 'Courier New'],
                    color: LcbColors.textSecondary,
                  ),
                ),
              ),
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// 删除确认
// ---------------------------------------------------------------------------

/// 删除 Node.js 项目前的确认。多选混着普通资源一起删时把总数一起说清楚，
/// 并明确「项目目录里的文件不会被删」。
Future<bool?> showDeleteNodeProjectsConfirm(
  BuildContext context,
  int projectCount, {
  int sourceCount = 0,
}) {
  final total = projectCount + sourceCount;
  final title = sourceCount > 0
      ? '删除选中的 $total 个资源？'
      : '删除选中的 $projectCount 个 Node.js 项目？';
  return showRemoteDialog<bool>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => _NodeDeleteConfirm(
      title: title,
      message: '正在运行的项目会先停止进程；导入时解压出的项目文件与自动生成的直播源会一并删除。',
    ),
  );
}

class _NodeDeleteConfirm extends StatelessWidget {
  const _NodeDeleteConfirm({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return _sheet(
      title: title,
      shellKey: const ValueKey('node-delete-confirm'),
      padding: const EdgeInsets.fromLTRB(2, LcbDialogShell.titleGap, 0, 18),
      child: SizedBox(
        height: 95,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              message,
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                height: 1.5,
                color: LcbColors.settingsQuiet,
              ),
            ),
            const Spacer(),
            Row(
              children: [
                Expanded(
                  child: _ConfirmButton(
                    label: '取消',
                    fill: LcbColors.cancelFill,
                    foreground: LcbColors.text,
                    onTap: () => Navigator.of(context).pop(false),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _ConfirmButton(
                    label: '删除',
                    fill: LcbColors.sysRed,
                    foreground: Colors.white,
                    onTap: () => Navigator.of(context).pop(true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfirmButton extends StatelessWidget {
  const _ConfirmButton({
    required this.label,
    required this.fill,
    required this.foreground,
    required this.onTap,
  });

  final String label;
  final Color fill;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return RemoteGestureDetector(
      debugLabel: label,
      onTap: onTap,
      child: Container(
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: fill,
          borderRadius: BorderRadius.circular(LcbRadius.control),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: LcbType.title,
            fontWeight: FontWeight.w600,
            color: foreground,
          ),
        ),
      ),
    );
  }
}
