import 'dart:async' show unawaited;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_info.dart';
import '../../core/theme.dart';
import '../../services/app_update.dart';
import '../../services/github_mirrors.dart';
import 'lcb_dialog_shell.dart';
import '../../services/system_browser.dart' show openInSystemBrowser;
import 'notice_dialog.dart' show showLcbNoticeDialog;
import 'remote_dialog_scope.dart';
import 'release_notes.dart' show releaseNotesView;
import 'shell_bottom_nav.dart' show shellUsesBottomNav;

/// The update dialog and the site picker collapse at the same width, so a
/// phone sees the same dialog width in both. Reuse the measured predicate
/// instead of a second platform check (widget tests always see
/// `Platform.isAndroid == false` but can set a 375px viewport).
bool updateDialogIsCompact(double width) => shellUsesBottomNav(width);

/// The original's 版本更新 dialog: notes, 下载更新 / 复制官方下载地址,
/// and a 不再提示 box that silences one specific version.
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateCheckResult result, {
  required String skippedVersion,
  required Future<void> Function(String version) onSkip,
}) async {
  if (!result.ok) {
    await showLcbNoticeDialog(
      context: context,
      title: '版本更新',
      message: result.error ?? '检查失败',
    );
    return;
  }
  await showRemoteDialog<void>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => _UpdateDialog(
      result: result,
      skippedVersion: skippedVersion,
      onSkip: onSkip,
    ),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({
    required this.result,
    required this.skippedVersion,
    required this.onSkip,
  });

  final UpdateCheckResult result;
  final String skippedVersion;
  final Future<void> Function(String version) onSkip;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  // The two phone buttons share one row: Material's default 24px horizontal
  // padding pushes 复制官方下载地址 onto a second line at 375px, and its
  // 40px height/14px label dwarf the other controls in this dialog.
  static final ButtonStyle _rowButtonStyle = ButtonStyle(
    padding: WidgetStateProperty.all(
      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    ),
    minimumSize: WidgetStateProperty.all(const Size(0, 34)),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12)),
  );

  late bool _silence = widget.skippedVersion == widget.result.release!.version;

  Future<void> _openLink(String url) async {
    final ok = await openInSystemBrowser(Uri.parse(url));
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开浏览器，请手动复制下载地址')),
      );
    }
  }

  Future<void> _close() async {
    if (_silence && widget.result.hasUpdate) {
      await widget.onSkip(widget.result.release!.version);
    }
    if (mounted) Navigator.pop(context);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.result.release!.pageUrl));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已复制官方下载地址')),
      );
    }
  }

  /// Both platforms offer just 下载更新 / 复制官方下载地址; the redundant
  /// 下载这个版本 is gone. Desktop keeps them in one plain row with 关闭 on
  /// the right; a phone puts the two actions in the first row as real buttons
  /// and leaves 关闭 as a default TextButton in the second row's corner.
  List<Widget> _buildActions(
    AppRelease release,
    bool newer,
    String? asset,
    bool compact,
  ) {
    final downloadLabel = asset != null ? '下载更新' : '查看下载';
    Future<void> download() => _openLink(
          asset != null ? GitHubMirrors.accelerated(asset) : release.pageUrl,
        );

    if (!compact) {
      // Desktop: the two download actions on the left, 关闭 on the right.
      // 下载这个版本 is gone on both platforms — it opened the same release
      // page as 复制官方下载地址 adds nothing the other two don't cover.
      return [
        Row(
          children: [
            if (newer && (asset != null || release.assets.isNotEmpty))
              TextButton(
                onPressed: () => unawaited(download()),
                // No matching build (e.g. macOS/Linux): the button can only
                // open the release page, so say that instead of a download.
                child: Text(downloadLabel),
              ),
            if (newer)
              TextButton(
                onPressed: _copy,
                child: const Text('复制官方下载地址'),
              ),
            const Spacer(),
            TextButton(onPressed: _close, child: const Text('关闭')),
          ],
        ),
      ];
    }

    // Phone: first row = the two real actions, second row = default 关闭.
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (newer && (asset != null || release.assets.isNotEmpty)) ...[
                Expanded(
                  child: FilledButton(
                    onPressed: () => unawaited(download()),
                    style: _rowButtonStyle,
                    child: Text(downloadLabel),
                  ),
                ),
                // A gap between the two buttons; only emitted when the
                // download button exists, so a lone copy button has no
                // dangling space.
                if (newer) const SizedBox(width: 12),
              ],
              if (newer)
                Expanded(
                  child: OutlinedButton(
                    onPressed: _copy,
                    style: _rowButtonStyle,
                    child: const Text('复制官方下载地址'),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(onPressed: _close, child: const Text('关闭')),
            ],
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.result.release!;
    final newer = widget.result.hasUpdate;
    final title = newer ? '发现新版本 ${release.version}' : '已是最新版本';
    // CI publishes APKs before the Windows zip; assets.first would hand a
    // desktop user an APK. Match by platform instead, by asset file name.
    final asset = pickReleaseAsset(
      release.assets,
      isAndroid: Platform.isAndroid,
      isWindows: Platform.isWindows,
    );
    // Match the browse panel's dialog width: 12px gutters and the full
    // remaining width on a phone, a fixed 591px card on desktop.
    final compact = updateDialogIsCompact(MediaQuery.sizeOf(context).width);
    return LcbDialogShell(
      title: title,
      width: compact ? double.maxFinite : 591,
      expand: compact,
      // The release notes can be very long. Without Flexible the shell's
      // Column hands the scroll view unbounded height and it overflows the
      // dialog (yellow/black stripes); Flexible gives it the remaining space.
      flexibleChild: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          // Cap the phone dialog's height; the long release notes scroll inside
          // instead of pushing the title and buttons off a short screen. Desktop
          // keeps the content-sized card, bounded by the shell's max height.
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: compact ? 320 : double.infinity,
              ),
              child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The interpolated version string cannot be const.
                  // ignore: prefer_const_constructors
                  Text(
                    '当前 ${LcbAppInfo.version}（${LcbAppInfo.build}）',
                    style: const TextStyle(
                      fontSize: 12,
                      color: LcbColors.settingsVersion,
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (release.notes.isNotEmpty)
                    releaseNotesView(release.notes),
                  if (newer) ...[
                    const SizedBox(height: 8),
                    const Text(
                      '「下载更新」按当前平台选安装包并走加速代理；「复制官方下载地址」给的是原链接。',
                      style: TextStyle(
                          fontSize: 12, color: LcbColors.settingsQuiet),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(Icons.notifications_off_outlined, size: 16),
                        const SizedBox(width: 6),
                        const Text('不再提示这个版本',
                            style: TextStyle(fontSize: 12)),
                        const Spacer(),
                        Checkbox(
                          value: _silence,
                          onChanged: (value) {
                            setState(() => _silence = value ?? false);
                          },
                        ),
                      ],
                    ),
                  ],
                ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          ..._buildActions(release, newer, asset, compact),
        ],
      ),
    );
  }
}
