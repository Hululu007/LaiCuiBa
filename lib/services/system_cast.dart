import 'package:flutter/services.dart';

/// 调起手机系统投屏（屏幕镜像）入口，与原版安卓 `openCastSettings` 对齐。
///
/// 桌面端没有系统屏幕镜像入口，调用时返回 false。
class SystemCast {
  static const MethodChannel _channel = MethodChannel('app.laicuiba/cast');

  /// 测试接缝：非空时替代平台通道调用。
  static Future<bool> Function()? openerOverride;

  static Future<bool> openSettings() async {
    final override = openerOverride;
    if (override != null) return override();
    try {
      return await _channel.invokeMethod<bool>('openCastSettings') ?? false;
    } on Object {
      return false;
    }
  }
}
