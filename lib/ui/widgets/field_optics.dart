import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// 桌面端输入框的垂直光学补偿。
///
/// 实测（1920×1080 实机截图，并用真实字体 Microsoft YaHei UI 逐像素量取）：
/// 绝大多数输入框——13~16px、`isDense` 配默认内边距或 `contentPadding: zero`、
/// 由外层容器或 `Row` 居中——汉字墨迹中线与框中心相差不超过 0.5px，不需要
/// 补偿（Android 字体度量本身同样居中）。只有两类配置在 Windows 上存在
/// 可见偏差：
/// - [LcbDialogField] 带前缀图标：`InputDecoration` 的 `prefixIcon` 配上
///   `prefixIconConstraints.minHeight: 0` 与 `contentPadding: zero` 时，输入行
///   与图标按基线对齐，墨迹中线比框中心高 2.5~3px，需要整体下移 3px；不带
///   图标（如多行粘贴框）时并不偏上，不能跟着移。
/// - 顶栏全局搜索框（16px 且 `height: 1.2`）：墨迹中线比框中心低 1.5px，
///   需要上移 1.5px。
abstract final class LcbFieldOptics {
  /// 仅在 Windows 桌面端生效；其它平台（尤其 Android）返回 0，保持原样。
  static bool get _windows =>
      defaultTargetPlatform == TargetPlatform.windows;

  /// 把输入框（提示文字、输入文字与光标）整体平移 [shift] 逻辑像素：正值
  /// 下移、负值上移。只影响绘制与命中，不改变布局尺寸，因此不会撑高输入行。
  /// [shift] 为 0 或非 Windows 时原样返回。
  static Widget nudgeText(Widget child, {double shift = 0}) {
    if (!_windows || shift == 0) return child;
    return Transform.translate(offset: Offset(0, shift), child: child);
  }

  /// 抵消 [nudgeText]：输入框内嵌的前缀/后缀图标本身已在行内垂直居中，
  /// 随输入框一起平移后要反向移回同样的距离，保持原中线。
  static Widget keepIcon(Widget child, {double shift = 0}) {
    if (!_windows || shift == 0) return child;
    return Transform.translate(offset: Offset(0, -shift), child: child);
  }
}
