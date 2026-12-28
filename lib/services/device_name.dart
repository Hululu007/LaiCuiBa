/// 本机设备显示名：局域网配对时给对方（手机/电脑）看到的名字。
///
/// Android 读 `Build.MODEL`（如 `Redmi 22041216C`），桌面端退回主机名，
/// 都拿不到时用应用名兜底。结果缓存一次，服务启动时可同步读取。
library;

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/app_info.dart';
import '../core/platform_info.dart';

const _channel = MethodChannel('app.laicuiba/device');

String? _cached;

/// 读取并缓存本机设备名。
Future<String> lcbDeviceName() async {
  final cached = _cached;
  if (cached != null) return cached;
  String? value;
  try {
    final platform = detectLcbPlatform();
    if (platform == LcbPlatform.android) {
      value = await _channel.invokeMethod<String>('model');
    } else if (platform.windowManagement) {
      value = Platform.localHostname;
    }
  } on Object {
    value = null;
  }
  final trimmed = value?.trim();
  final resolved = (trimmed != null && trimmed.isNotEmpty)
      ? trimmed
      : LcbAppInfo.name;
  _cached = resolved;
  return resolved;
}

/// 同步读取已缓存的名字；尚未加载时退回应用名。
String lcbCachedDeviceName() => _cached ?? LcbAppInfo.name;

@visibleForTesting
void debugResetDeviceName() {
  _cached = null;
}
