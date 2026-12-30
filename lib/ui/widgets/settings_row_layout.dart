import 'package:flutter/material.dart';

/// 设置行右侧「值」最多占行宽的比例。
///
/// 标题优先：值过长时在 [valueMaxWidth] 内单行省略，不再挤占左侧标题。
const double kSettingsRowValueMaxFraction = 0.42;

/// 设置行的横向布局：按实际行宽算好右侧值可用的最大宽度。
///
/// 行宽只有父级才能给到，所以需要把 Row 放进 [builder] 里，右侧值再用
/// `ConstrainedBox(maxWidth: valueMaxWidth)` 包起来。
class SettingsRowLayout extends StatelessWidget {
  const SettingsRowLayout({super.key, required this.builder});

  final Widget Function(BuildContext context, double valueMaxWidth) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final maxValueWidth = width.isFinite
          ? width * kSettingsRowValueMaxFraction
          : double.infinity;
      return builder(context, maxValueWidth);
    },
  );
}
