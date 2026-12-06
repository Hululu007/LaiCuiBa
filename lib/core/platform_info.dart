import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// 测试缝：widget 测试跑在桌面宿主上，`Platform.isAndroid` 永远是 false。
/// 测试可以把它设成 true / false 来模拟手机或桌面，用完记得复位。
@visibleForTesting
bool? debugMobilePlatformOverride;

/// 手机 / 平板（Android、iOS）。
///
/// 不用 [defaultTargetPlatform]：Flutter 测试默认把它当成 Android，会让所有
/// 桌面设置项在测试里被误判成手机而隐藏。这里只认运行时平台。
bool get lcbIsMobilePlatform =>
    debugMobilePlatformOverride ??
    (!kIsWeb && (Platform.isAndroid || Platform.isIOS));
