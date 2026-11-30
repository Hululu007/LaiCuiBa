import 'dart:async' show unawaited;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_info.dart';
import '../../core/theme.dart';
import '../../services/app_update.dart';
import '../../services/github_mirrors.dart';
import '../../services/system_browser.dart' show openInSystemBrowser;
import 'remote_dialog_scope.dart';

/// The original's 版本更新 dialog: notes, 下载更新 / 复制官方下载地址,
/// and a 不再提示 box that silences one specific version.
Future<void> showUpdateDialog(
  BuildContext context,
  UpdateCheckResult result, {
  required String skippedVersion,
  required Future<void> Function(String version) onSkip,
}) async {
  if (!result.ok) {
    await showRemoteDialog<void>(
      context: context,
      barrierColor: const Color(0x78000000),
      builder: (_) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('版本更新', style: TextStyle(fontSize: 16)),
        content: Text(
          result.error ?? '检查失败',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('知道了'),
          ),
        ],
      ),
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
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 420,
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
                Text(release.notes, style: const TextStyle(fontSize: 13)),
              if (newer) ...[
                const SizedBox(height: 8),
                const Text(
                  '「下载更新」按当前平台选安装包并走加速代理；「复制官方下载地址」给的是原链接。',
                  style: TextStyle(fontSize: 12, color: LcbColors.settingsQuiet),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Icon(Icons.notifications_off_outlined, size: 16),
                    const SizedBox(width: 6),
                    const Text('不再提示这个版本', style: TextStyle(fontSize: 12)),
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
      actions: [
        TextButton(onPressed: _close, child: const Text('关闭')),
        if (newer && (asset != null || release.assets.isNotEmpty))
          TextButton(
            onPressed: () => unawaited(_openLink(
              asset != null
                  ? GitHubMirrors.accelerated(asset)
                  : release.pageUrl,
            )),
            // No matching build (e.g. macOS/Linux): the button can only open
            // the release page, so say that instead of promising a download.
            child: Text(asset != null ? '下载更新' : '查看下载'),
          ),
        if (newer)
          TextButton(
            onPressed: () => unawaited(_openLink(release.pageUrl)),
            child: const Text('下载这个版本'),
          ),
        if (newer)
          TextButton(
            onPressed: _copy,
            child: const Text('复制官方下载地址'),
          ),
      ],
    );
  }
}
