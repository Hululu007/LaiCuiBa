/// 「设置 → 版本更新 → GitHub 下载镜像」弹窗。
///
/// 复刻常见的镜像加速面板：内置镜像按测速结果排序，标出延迟与下载速度，
/// 「自动（选最快）」使用测速第一名，另可填写自定义前缀。所有前缀只作用于
/// GitHub 相关的下载与 API 请求（见 GitHubMirrors）。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../services/github_mirrors.dart';
import '../../services/mirror_probe.dart';
import 'input_dialog.dart' show showLcbInputDialog;
import 'lcb_dialog_shell.dart' show LcbDialogShell;
import 'remote_dialog_scope.dart' show showRemoteDialog;

/// Opens the mirror picker and returns the chosen setting (`auto` or prefix),
/// or null when cancelled.
Future<String?> showGitHubMirrorDialog({
  required BuildContext context,
  required String current,
  MirrorProbeFn? probe,
  Future<List<MirrorProbeResult>> Function()? measure,
}) {
  return showRemoteDialog<String>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) =>
        GitHubMirrorDialog(current: current, probe: probe, measure: measure),
  );
}

class GitHubMirrorDialog extends StatefulWidget {
  const GitHubMirrorDialog({
    super.key,
    required this.current,
    this.probe,
    this.measure,
  });

  static const shellKey = Key('github_mirror_dialog_shell');
  static const closeKey = Key('github_mirror_dialog_close');
  static const autoKey = Key('github_mirror_option_auto');
  static const customKey = Key('github_mirror_option_custom');
  static const refreshKey = Key('github_mirror_refresh');
  static const cancelKey = Key('github_mirror_cancel');
  static const confirmKey = Key('github_mirror_confirm');
  static Key presetKey(String prefix) =>
      ValueKey('github_mirror_option_$prefix');

  /// Current stored value (`auto` or a prefix).
  final String current;

  /// Test seams: a single-prefix probe or a whole measurement call.
  final MirrorProbeFn? probe;
  final Future<List<MirrorProbeResult>> Function()? measure;

  @override
  State<GitHubMirrorDialog> createState() => _GitHubMirrorDialogState();
}

class _GitHubMirrorDialogState extends State<GitHubMirrorDialog> {
  late String _selected;
  String? _custom;
  String? _customError;
  List<MirrorProbeResult>? _results;
  bool _loading = false;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    final current = widget.current.trim();
    final normalized = current.isEmpty || current == GitHubMirrors.auto
        ? null
        : GitHubMirrors.normalizePrefix(current);
    if (normalized != null) {
      _selected = normalized;
      if (GitHubMirrors.presetFor(normalized) == null) _custom = normalized;
    } else {
      _selected = GitHubMirrors.auto;
    }
    if (widget.measure == null && widget.probe == null && MirrorProbe.isFresh) {
      _results = MirrorProbe.cached;
      return;
    }
    // 没有新鲜测速结果：先展示上次（可能过期）的结果，再自动测一次。
    if (widget.measure == null && widget.probe == null) {
      _results = MirrorProbe.cached;
    }
    _loading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runProbe());
    });
  }

  Future<void> _runProbe() async {
    if (_probing) return;
    _probing = true;
    if (!_loading) setState(() => _loading = true);
    List<MirrorProbeResult> results;
    try {
      if (widget.measure != null) {
        results = await widget.measure!();
      } else if (widget.probe != null) {
        results = await MirrorProbe.measure(probe: widget.probe);
      } else {
        results = await MirrorProbe.measure();
      }
    } on Object {
      results = const [];
    }
    _probing = false;
    if (!mounted) return;
    setState(() {
      _loading = false;
      _results = results;
    });
  }

  String? get _bestPrefix {
    final results = _results ?? const <MirrorProbeResult>[];
    for (final result in results) {
      if (result.ok) return result.prefix;
    }
    return null;
  }

  MirrorProbeResult? _resultFor(String prefix) {
    final results = _results ?? const <MirrorProbeResult>[];
    for (final result in results) {
      if (result.prefix == prefix) return result;
    }
    return null;
  }

  /// Built-in presets ordered fastest-usable first, unmeasured ones after.
  List<String> get _orderedPrefixes {
    final order = <String>[];
    final results = _results ?? const <MirrorProbeResult>[];
    for (final result in results) {
      if (result.ok &&
          GitHubMirrors.presetFor(result.prefix) != null &&
          !order.contains(result.prefix)) {
        order.add(result.prefix);
      }
    }
    for (final preset in GitHubMirrors.presets) {
      if (!order.contains(preset.prefix)) order.add(preset.prefix);
    }
    return order;
  }

  String _presetSubtitle(String prefix) {
    final result = _resultFor(prefix);
    if (result != null && result.ok) {
      final latency = result.latencyMs == null
          ? ''
          : '延迟 ${result.latencyMs} ms · ';
      return '$latency下载 ${MirrorProbe.formatSpeed(result.speedBytesPerSecond!)}';
    }
    if (result != null) return '不可用';
    return _loading ? '测速中…' : '尚未测速';
  }

  Future<void> _editCustom() async {
    final text = await showLcbInputDialog(
      context: context,
      title: '自定义前缀',
      hint: 'https://your-proxy.example.com/',
      current: _custom ?? '',
      presets: const [],
      confirmLabel: '保存',
    );
    if (!mounted || text == null) return;
    final normalized = GitHubMirrors.normalizePrefix(text);
    if (normalized == null) {
      setState(() {
        _customError = '格式不正确，示例：https://gh-proxy.org/';
      });
      return;
    }
    setState(() {
      _custom = normalized;
      _customError = null;
      _selected = normalized;
    });
  }

  @override
  Widget build(BuildContext context) {
    final best = _bestPrefix;
    final ordered = _orderedPrefixes;
    final customSelected = _custom != null && _selected == _custom;
    return LcbDialogShell(
      shellKey: GitHubMirrorDialog.shellKey,
      closeKey: GitHubMirrorDialog.closeKey,
      title: 'GitHub 下载镜像',
      bottomPadding: 22,
      flexibleChild: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: LcbDialogShell.titleGap),
                  Text(
                    '当前生效：${GitHubMirrors.labelFor(GitHubMirrors.effectivePrefix)}',
                    style: TextStyle(
                      fontSize: LcbType.caption,
                      color: LcbColors.dialogQuiet,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '内置镜像（按下载速度排序）',
                          style: TextStyle(
                            fontSize: LcbType.caption,
                            fontWeight: FontWeight.w600,
                            color: LcbColors.dialogTitle,
                          ),
                        ),
                      ),
                      InkWell(
                        key: GitHubMirrorDialog.refreshKey,
                        borderRadius: BorderRadius.circular(LcbRadius.sm),
                        onTap: _probing ? null : () => unawaited(_runProbe()),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_loading)
                                SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: LcbColors.primaryDim,
                                  ),
                                )
                              else
                                Icon(
                                  Icons.refresh,
                                  size: 14,
                                  color: LcbColors.primaryDim,
                                ),
                              const SizedBox(width: 4),
                              Text(
                                _loading ? '测速中…' : '刷新测速',
                                style: TextStyle(
                                  fontSize: LcbType.caption,
                                  color: LcbColors.primaryDim,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: LcbColors.dialogGroup,
                      borderRadius: BorderRadius.circular(LcbRadius.sheet),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _MirrorRow(
                          key: GitHubMirrorDialog.autoKey,
                          selected: _selected == GitHubMirrors.auto,
                          title: '自动（选最快）',
                          subtitle: best == null
                              ? (_loading ? '测速中…' : '尚未测速')
                              : '当前最快：${GitHubMirrors.labelFor(best)}',
                          onTap: () =>
                              setState(() => _selected = GitHubMirrors.auto),
                        ),
                        for (final prefix in ordered) ...[
                          _divider(),
                          _MirrorRow(
                            key: GitHubMirrorDialog.presetKey(prefix),
                            selected: _selected == prefix,
                            title: GitHubMirrors.labelFor(prefix),
                            subtitle: _presetSubtitle(prefix),
                            badge: prefix == best ? '最快' : null,
                            onTap: () => setState(() => _selected = prefix),
                          ),
                        ],
                        _divider(),
                        _MirrorRow(
                          key: GitHubMirrorDialog.customKey,
                          selected: customSelected,
                          title: '自定义前缀',
                          subtitle:
                              _customError ?? (_custom ?? '使用你自己的 GitHub 加速前缀'),
                          subtitleError: _customError != null,
                          trailing: Icon(
                            Icons.edit_outlined,
                            size: 16,
                            color: LcbColors.dialogQuiet,
                          ),
                          onTap: () => unawaited(_editCustom()),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: _MirrorButton(
                  key: GitHubMirrorDialog.cancelKey,
                  label: '取消',
                  fill: LcbColors.dialogField,
                  foreground: LcbColors.dialogTitle,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _MirrorButton(
                  key: GitHubMirrorDialog.confirmKey,
                  label: '确定',
                  fill: LcbColors.primaryDim,
                  foreground: Colors.white,
                  onTap: () => Navigator.of(context).pop(_selected),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _divider() => Divider(
    height: 1,
    thickness: 1,
    indent: 46,
    endIndent: 14,
    color: LcbColors.dialogDivider,
  );
}

class _MirrorRow extends StatelessWidget {
  const _MirrorRow({
    super.key,
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badge,
    this.subtitleError = false,
    this.trailing,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? badge;
  final bool subtitleError;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                width: 1.6,
                color: selected ? LcbColors.primaryDim : LcbColors.dialogQuiet,
              ),
            ),
            child: selected
                ? Center(
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: LcbColors.primaryDim,
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: LcbType.title,
                          fontWeight: FontWeight.w500,
                          color: LcbColors.dialogTitle,
                        ),
                      ),
                    ),
                    if (badge != null)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: LcbColors.primaryContainer,
                            borderRadius: BorderRadius.circular(LcbRadius.xs),
                          ),
                          child: Text(
                            badge!,
                            style: TextStyle(
                              fontSize: LcbType.micro,
                              fontWeight: FontWeight.w600,
                              color: LcbColors.primaryDim,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: LcbType.caption,
                    height: 1.3,
                    color: subtitleError ? LcbColors.sysRed : LcbColors.sysGray,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 8), trailing!],
        ],
      ),
    ),
  );
}

class _MirrorButton extends StatelessWidget {
  const _MirrorButton({
    super.key,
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
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(LcbRadius.control),
    child: Container(
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(LcbRadius.control),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: LcbType.subtitle,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    ),
  );
}
