/// 扫码页通用外壳。
///
/// 原版 1.1.9 移动端的所有扫码页都是同一套版式：浅色页底、左侧返回 + 标题、
/// 大圆角相机预览卡、底部说明。各扫码入口（扫描同步码 / 扫描被控二维码 /
/// 扫描电视二维码等）只替换标题和底部内容，页面骨架统一复用这里。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

import '../../core/theme.dart';

class LcbQrScanShell extends StatelessWidget {
  const LcbQrScanShell({
    super.key,
    required this.title,
    required this.onBack,
    required this.preview,
    required this.bottom,
    this.backKey = const Key('qr_scan_back'),
    this.titleKey = const Key('qr_scan_title'),
  });

  /// 页头标题，例如「扫描同步码」。
  final String title;

  /// 左上返回动作。
  final VoidCallback onBack;

  /// 相机预览区，通常放 [MobileScanner] 与提示浮层。
  final Widget preview;

  /// 预览下方的说明/操作内容；左右留白由内容自己决定。
  final Widget bottom;

  final Key? backKey;
  final Key? titleKey;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: LcbColors.isDark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: LcbColors.page,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 52,
                child: Row(
                  children: [
                    const SizedBox(width: 4),
                    GestureDetector(
                      key: backKey,
                      behavior: HitTestBehavior.opaque,
                      onTap: onBack,
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Icon(
                          CupertinoIcons.back,
                          color: LcbColors.text,
                          size: 24,
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Text(
                        title,
                        key: titleKey,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: LcbColors.text,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(LcbRadius.sheetLarge),
                    child: preview,
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.only(top: 20, bottom: 16 + bottomInset),
                child: bottom,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
