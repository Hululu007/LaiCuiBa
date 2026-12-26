/// 「扫码输入」页面的两个本机开关，独立于当前服务运行状态保存。
///
/// 原版语义：
/// - `输入时显示二维码`：本机出现输入框时在旁边显示配对二维码；关闭后只在
///   扫码输入页显示，不影响本页扫码配对。
/// - `局域网自动触发`：本机扫过电视二维码后，电视一出现输入框，本机在前台
///   时自动弹出输入窗口。
///
/// 目前两个开关先落盘，供后续接入输入焦点/自动弹窗事件时读取。
library;

import 'package:shared_preferences/shared_preferences.dart';

abstract final class TvLanInputSettings {
  static const showQrKey = 'tv_lan_input_show_qr';
  static const autoTriggerKey = 'tv_lan_input_auto_trigger';

  /// 默认开启：本机出现输入框时显示二维码。
  static Future<bool> showQrOnInput() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(showQrKey) ?? true;
  }

  static Future<void> setShowQrOnInput(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(showQrKey, value);
  }

  /// 默认开启：局域网自动触发当前电视的输入窗口。
  static Future<bool> autoTrigger() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(autoTriggerKey) ?? true;
  }

  static Future<void> setAutoTrigger(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(autoTriggerKey, value);
  }
}
