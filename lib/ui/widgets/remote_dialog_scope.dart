/// 弹窗的遥控器焦点作用域。
///
/// 两个作用：
/// 1. 弹窗打开时把焦点交给第一个可聚焦控件。Material 的 TextButton 本身就在
///    焦点树里，原生方向键遍历和 select/enter 激活都能工作，但默认打开时焦点
///    停在 route 的 FocusScope 上，TV 用户得先盲按一次方向键才知道焦点在哪。
/// 2. 抑制 [RemoteFocusRegistry.focusSidebar]：弹窗盖住了侧栏，内容区按左/上
///    不能把焦点跳到遮罩背后。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import 'remote_focusable.dart' show RemoteFocusRegistry;

class RemoteDialogScope extends StatefulWidget {
  const RemoteDialogScope({super.key, required this.child});

  final Widget child;

  @override
  State<RemoteDialogScope> createState() => _RemoteDialogScopeState();
}

class _RemoteDialogScopeState extends State<RemoteDialogScope> {
  @override
  void initState() {
    super.initState();
    RemoteFocusRegistry.dialogDepth++;
    // 弹窗打开前挂起的内容自动聚焦作废：关闭弹窗后焦点应回到触发它的控件，
    // 不能被迟到的内容区首项抢走。
    RemoteFocusRegistry.cancelPendingContentFocus();
  }

  @override
  void dispose() {
    RemoteFocusRegistry.dialogDepth = RemoteFocusRegistry.dialogDepth > 0
        ? RemoteFocusRegistry.dialogDepth - 1
        : 0;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !context.mounted) return;
          final scope = FocusScope.of(context);
          // 已经落在弹窗内某个控件上就不抢焦点，避免覆盖弹窗自己的 autofocus。
          if (scope.focusedChild != null) return;
          final group = FocusTraversalGroup.of(context);
          // 关闭圆钮在弹窗右上角，按几何阅读顺序排在第一个；弹窗刚打开时
          // 焦点应落在可操作的选项/输入框上，关闭钮只作为没有其它控件时的
          // 兜底（仍可用方向键过去，返回键也能关）。
          FocusNode? first;
          for (final node in _readingOrder(scope.traversalDescendants)) {
            if (node == scope || node.context == null || !node.canRequestFocus) {
              continue;
            }
            if (node.debugLabel == 'dialog-close') {
              first ??= node;
              continue;
            }
            first = node;
            break;
          }
          first ??= group.findFirstFocus(scope);
          if (first != null && first != scope && first.context != null) {
            first.requestFocus();
          }
        });
        return widget.child;
      },
    );
  }

  /// 按几何阅读顺序（先上后下、同行先左后右）排列可聚焦节点。
  ///
  /// 不直接调用 [FocusTraversalPolicy.sortDescendants]（受保护成员）：
  /// 这里只需要稳定的视觉顺序来找弹窗的初始焦点。
  Iterable<FocusNode> _readingOrder(Iterable<FocusNode> nodes) {
    final list = nodes.toList();
    list.sort((a, b) {
      final ra = a.rect;
      final rb = b.rect;
      const rowTolerance = 12.0;
      if ((ra.top - rb.top).abs() > rowTolerance) {
        return ra.top.compareTo(rb.top);
      }
      return ra.left.compareTo(rb.left);
    });
    return list;
  }
}

/// [showDialog] 的遥控器安全替身。只改调用点，不改动弹窗内容本身。
Future<T?> showRemoteDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
  String? barrierLabel,
  bool useSafeArea = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
  Offset? anchorPoint,
  TraversalEdgeBehavior? traversalEdgeBehavior,
}) {
  return showDialog<T>(
    context: context,
    builder: (ctx) {
      final content = RemoteDialogScope(child: builder(ctx));
      if (barrierDismissible) return content;
      // barrierDismissible=false 只屏蔽点击空白处，不能把遥控器返回/Esc 也堵死：
      // Android/TV 系统返回走 maybePop，桌面 Esc/返回键走 DismissIntent。Flutter
      // 默认的 DismissIntent 动作会检查 barrierDismissible，这里覆盖成始终可关闭。
      return Shortcuts(
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          SingleActivator(LogicalKeyboardKey.goBack): DismissIntent(),
          SingleActivator(LogicalKeyboardKey.browserBack): DismissIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            DismissIntent: CallbackAction<DismissIntent>(
              onInvoke: (_) {
                unawaited(Navigator.of(ctx).maybePop());
                return null;
              },
            ),
          },
          child: content,
        ),
      );
    },
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor,
    barrierLabel: barrierLabel,
    useSafeArea: useSafeArea,
    useRootNavigator: useRootNavigator,
    routeSettings: routeSettings,
    anchorPoint: anchorPoint,
    traversalEdgeBehavior: traversalEdgeBehavior,
  );
}
