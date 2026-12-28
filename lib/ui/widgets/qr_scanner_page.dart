/// 相机扫一扫页：给「扫码控制 / 扫码输入 / 发送到其他设备」读取配对二维码。
///
/// 所有扫码入口共用 [LcbQrScanShell] 的浅色版式，只通过 [LcbQrScanConfig]
/// 替换标题、说明与期望的二维码模式。只有带相机的手机端进入本页；电脑端由
/// 调用方直接弹输入地址弹框。设备没有可用相机或用户拒绝相机权限时，本页
/// 给出说明并保留手动输入回退，不允许把用户困在打不开的相机页里。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/theme.dart';
import '../../services/tv_lan_pairing.dart' show TvLanClient;
import 'qr_scan_shell.dart';

/// 扫码页的返回：扫到地址，或用户明确要求改为手工输入。
class LcbQrScanResult {
  const LcbQrScanResult.scanned(this.text) : manual = false;

  const LcbQrScanResult.manual() : text = null, manual = true;

  final String? text;
  final bool manual;
}

/// 扫码页的文案与目标模式，默认对应「扫码控制 → 控制（本机扫码）」。
///
/// 不同扫码入口共用同一个 [LcbQrScannerPage]，只替换这里不同的标题、底部
/// 说明与期望的二维码模式。
class LcbQrScanConfig {
  const LcbQrScanConfig({
    this.title = '扫描被控二维码',
    this.invalidNotice = '这不是「扫码控制」的二维码，请对准被控设备上的二维码',
    this.hint = '对准被控设备「扫码控制 → 被控」的二维码',
    this.manualFallbackLabel = '输入被控地址',
    this.permissionDetail = '请在系统设置里允许本应用使用相机，或改为手动输入被控地址。',
    this.unavailableDetail =
        '这台设备没有可用的相机，或相机暂时打不开。可以改为手动输入被控地址。',
    this.expectedMode,
  });

  final String title;
  final String invalidNotice;
  final String hint;
  final String manualFallbackLabel;
  final String permissionDetail;
  final String unavailableDetail;

  /// 二维码地址里 `m` 参数必须匹配的模式；为空时不在这里校验，交给调用方。
  final String? expectedMode;
}

/// 测试缝：widget 测试不能启动真实相机。设置后 [showLcbQrScanner] 直接返回
/// 它的结果，用来验证调用方是按平台进扫码还是弹输入框。
@visibleForTesting
Future<LcbQrScanResult?> Function(BuildContext context)? debugQrScanOverride;

/// 扫码后的局域网检测依赖真实网络；测试可注入判定结果。
@visibleForTesting
Future<bool> Function(Uri pairingUri)? debugLanCheckOverride;

/// 手机与扫码设备不在同一局域网（或连不上对端）时的统一提示。
const String kQrScanUnreachableNotice =
    '连接不上对方设备。请确认手机和它连在同一个局域网（同一个 Wi-Fi）';

Future<LcbQrScanResult?> showLcbQrScanner(
  BuildContext context, {
  LcbQrScanConfig config = const LcbQrScanConfig(),
}) {
  final override = debugQrScanOverride;
  if (override != null) return override(context);
  return Navigator.of(context, rootNavigator: true).push<LcbQrScanResult>(
    MaterialPageRoute(builder: (_) => LcbQrScannerPage(config: config)),
  );
}

class LcbQrScannerPage extends StatefulWidget {
  const LcbQrScannerPage({super.key, this.config = const LcbQrScanConfig()});

  final LcbQrScanConfig config;

  @override
  State<LcbQrScannerPage> createState() => _LcbQrScannerPageState();
}

class _LcbQrScannerPageState extends State<LcbQrScannerPage> {
  late final MobileScannerController _controller;
  bool _finished = false;
  bool _checking = false;
  String? _notice;
  String? _lanError;
  DateTime? _lastProbeAt;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.normal,
    );
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _finish(LcbQrScanResult result) {
    if (_finished) return;
    _finished = true;
    Navigator.of(context).pop(result);
  }

  void _cancel() {
    if (_finished) return;
    _finished = true;
    Navigator.of(context).pop();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_finished || _checking || !mounted) return;
    final config = widget.config;
    String? invalid;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim() ?? '';
      if (raw.isEmpty) continue;
      final uri = TvLanClient.parsePairingUri(raw);
      final mode = uri == null ? null : TvLanClient.modeOf(uri);
      final modeOk = config.expectedMode == null ||
          mode == null ||
          mode.name == config.expectedMode;
      if (uri != null && modeOk) {
        final now = DateTime.now();
        final last = _lastProbeAt;
        if (last != null &&
            now.difference(last) < const Duration(milliseconds: 1500)) {
          return;
        }
        _lastProbeAt = now;
        unawaited(_verifyLanAndFinish(raw, uri));
        return;
      }
      invalid ??= raw;
    }
    if (invalid != null && _notice == null) {
      setState(() => _notice = config.invalidNotice);
    }
  }

  /// 所有扫码界面共用的局域网检测：扫到合法二维码后先探测对端是否可达，
  /// 连不上就留在本页显示 [kQrScanUnreachableNotice]，不把结果交给调用方。
  Future<void> _verifyLanAndFinish(String raw, Uri uri) async {
    _checking = true;
    if (_notice != null) {
      setState(() => _notice = null);
    }
    bool reachable;
    final override = debugLanCheckOverride;
    try {
      reachable = await (override != null
          ? override(uri)
          : TvLanClient.probeSameLan(uri));
    } on Object {
      reachable = false;
    }
    if (!mounted || _finished) return;
    _checking = false;
    if (reachable) {
      _finish(LcbQrScanResult.scanned(raw));
      return;
    }
    setState(() => _lanError = kQrScanUnreachableNotice);
  }

  Widget _buildError(BuildContext context, MobileScannerException error) {
    final config = widget.config;
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    final title = denied ? '没有相机权限' : '无法使用相机';
    final detail = denied ? config.permissionDetail : config.unavailableDetail;
    return ColoredBox(
      color: const Color(0xFF111114),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                denied
                    ? Icons.no_photography_outlined
                    : Icons.videocam_off_outlined,
                size: 48,
                color: Colors.white70,
              ),
              const SizedBox(height: 16),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                detail,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: GestureDetector(
                  key: const Key('qr_scan_manual_fallback'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _finish(const LcbQrScanResult.manual()),
                  child: Container(
                    height: 46,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: LcbColors.primaryDim,
                      borderRadius: BorderRadius.circular(LcbRadius.card),
                    ),
                    child: Text(
                      config.manualFallbackLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: _cancel,
                child: Text(
                  '返回',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.72),
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = widget.config;
    return LcbQrScanShell(
      title: config.title,
      onBack: _cancel,
      preview: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: _buildError,
          ),
          if (_notice != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xCC000000),
                    borderRadius: BorderRadius.circular(LcbRadius.card),
                  ),
                  child: Text(
                    _notice!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Color(0xFFFFD60A),
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      bottom: _lanError != null
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                _lanError!,
                key: const Key('qr_scan_lan_error'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: LcbColors.sysRed,
                  fontSize: 14,
                  height: 1.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                config.hint,
                key: const Key('qr_scan_hint'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: LcbColors.sysGray,
                  fontSize: 13.5,
                  height: 1.5,
                ),
              ),
            ),
    );
  }
}
