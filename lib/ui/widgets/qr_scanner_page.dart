/// 相机扫一扫页：给「扫码控制 → 控制（本机扫码）」读取被控端的配对二维码。
///
/// 只有带相机的手机端进入本页；电脑端由调用方直接弹输入地址弹框。设备没有
/// 可用相机或用户拒绝相机权限时，本页给出说明并保留「输入被控地址」回退，
/// 不允许把用户困在打不开的相机页里。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../core/theme.dart';
import '../../services/tv_lan_pairing.dart' show TvLanClient;

/// 扫码页的返回：扫到地址，或用户明确要求改为手工输入。
class LcbQrScanResult {
  const LcbQrScanResult.scanned(this.text) : manual = false;

  const LcbQrScanResult.manual() : text = null, manual = true;

  final String? text;
  final bool manual;
}

/// 扫码页的文案与目标模式，默认对应「扫码控制 → 控制（本机扫码）」。
///
/// 扫码输入页复用同一个相机扫码页，只替换标题/提示与期望的二维码模式。
class LcbQrScanConfig {
  const LcbQrScanConfig({
    this.title = '扫描被控二维码',
    this.invalidNotice = '这不是「扫码控制」的二维码，请对准被控设备上的二维码',
    this.hint = '对准被控设备「扫码控制 → 被控」的二维码',
    this.manualLabel = '输入地址',
    this.manualFallbackLabel = '输入被控地址',
    this.permissionDetail = '请在系统设置里允许本应用使用相机，或改为手动输入被控地址。',
    this.unavailableDetail =
        '这台设备没有可用的相机，或相机暂时打不开。可以改为手动输入被控地址。',
    this.expectedMode,
  });

  final String title;
  final String invalidNotice;
  final String hint;
  final String manualLabel;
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
  String? _notice;

  @override
  void initState() {
    super.initState();
    _controller = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.noDuplicates,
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
    if (_finished || !mounted) return;
    final config = widget.config;
    String? invalid;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim() ?? '';
      if (raw.isEmpty) continue;
      final uri = TvLanClient.parsePairingUri(raw);
      final mode = uri?.queryParameters['m'];
      final modeOk = config.expectedMode == null ||
          mode == null ||
          mode == config.expectedMode;
      if (uri != null && modeOk) {
        _finish(LcbQrScanResult.scanned(raw));
        return;
      }
      invalid ??= raw;
    }
    if (invalid != null && _notice == null) {
      setState(() => _notice = config.invalidNotice);
    }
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
          padding: const EdgeInsets.fromLTRB(28, 84, 28, 40),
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
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final size = constraints.biggest;
                final side = (size.shortestSide * 0.68).clamp(180.0, 280.0);
                final window = Rect.fromCenter(
                  center: size.center(Offset.zero),
                  width: side,
                  height: side,
                );
                return MobileScanner(
                  controller: _controller,
                  onDetect: _onDetect,
                  scanWindow: window,
                  errorBuilder: _buildError,
                  overlayBuilder: (context, _) => IgnorePointer(
                    child: CustomPaint(
                      painter: _ScanWindowPainter(window),
                      size: Size.infinite,
                    ),
                  ),
                );
              },
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: SafeArea(
                bottom: false,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    IgnorePointer(
                      child: Text(
                        widget.config.title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        children: [
                          GestureDetector(
                            key: const Key('qr_scan_back'),
                            behavior: HitTestBehavior.opaque,
                            onTap: _cancel,
                            child: const SizedBox(
                              width: 44,
                              height: 44,
                              child: Icon(
                                CupertinoIcons.back,
                                color: Colors.white,
                                size: 24,
                              ),
                            ),
                          ),
                          const Spacer(),
                          GestureDetector(
                            key: const Key('qr_scan_manual_input'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                _finish(const LcbQrScanResult.manual()),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              child: Text(
                                widget.config.manualLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 24,
              right: 24,
              bottom: 28 + bottomInset,
              child: IgnorePointer(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_notice != null) ...[
                      Container(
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
                      const SizedBox(height: 12),
                    ],
                    Text(
                      widget.config.hint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.86),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScanWindowPainter extends CustomPainter {
  const _ScanWindowPainter(this.window);

  final Rect window;

  @override
  void paint(Canvas canvas, Size size) {
    final mask = Path()..addRect(Offset.zero & size);
    final hole = Path()
      ..addRRect(RRect.fromRectAndRadius(window, const Radius.circular(18)));
    canvas.drawPath(
      Path.combine(PathOperation.difference, mask, hole),
      Paint()..color = const Color(0x99000000),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(window, const Radius.circular(18)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = Colors.white.withValues(alpha: 0.92),
    );
    // 顶部短紫条，给扫描框一点本应用的紫强调色。
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(window.center.dx, window.top),
          width: 36,
          height: 4,
        ),
        const Radius.circular(2),
      ),
      Paint()..color = LcbColors.primaryDim,
    );
  }

  @override
  bool shouldRepaint(covariant _ScanWindowPainter oldDelegate) =>
      oldDelegate.window != window;
}
