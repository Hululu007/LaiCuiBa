/// 让任意 GestureDetector 风格的可点控件进入焦点树。
///
/// 与 [RemoteNavFocus] 的分工：侧栏那 5 项保留显式的线性顺序（旧行为、旧测试
/// 都依赖它，shell 顶层的绑定只服务这 5 项）；顶栏按钮和内容卡片自己处理方向键，
/// 手动触发 DirectionalFocusIntent 在同一行/列或网格内按几何移动。
///
/// 为什么要手动触发：让方向键一味冒泡到 WidgetsApp 时，侧栏（竖排、屏幕左侧）
/// 按右键找不到同一行的目标，焦点会落到无回调的兜底节点——TV 上表现为紫框突然
/// 消失、确认键也没反应。这里消费掉方向键并就地触发遍历，焦点即使到不了另一个
/// 区域，也至少留在能操作的行/列里，不会被 shell 的全局绑定弹回侧栏。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show
        HardwareKeyboard,
        KeyDownEvent,
        KeyEvent,
        KeyRepeatEvent,
        LogicalKeyboardKey,
        SystemMouseCursors;

import '../../services/player/focus_navigation.dart' show isActivateKey;
import 'focus_ring.dart' show showFocusRing;

/// 深度优先找 [context] 下第一个挂载的滚动容器。
///
/// 页面区域里通常只有主体那一个 Scrollable；首页内联网格里的 GridView 明确
/// 关掉了自己的滚动，GridPage 自己的 CustomScrollView 也是先于卡片被遍历到，
/// 所以「第一个」就是用户正在看的那个列表。
ScrollableState? findPageScrollable(BuildContext context) {
  ScrollableState? found;
  void visit(Element element) {
    if (found != null) return;
    final state = element is StatefulElement ? element.state : null;
    if (state is ScrollableState) {
      found = state;
      return;
    }
    element.visitChildren(visit);
  }

  visit(context as Element);
  return found;
}

/// 已挂载的可聚焦控件登记表。
///
/// 侧栏与顶栏不在同一行，Flutter 的方向遍历按几何找不到跨区域的落点，所以
/// 侧栏按右键需要一个明确的「进入内容区」入口。登记表按挂载顺序保存节点，
/// 顶栏先于内容区构建，因此 focusFirst() 落在顶栏第一个按钮上。
class RemoteFocusRegistry {
  static final Set<FocusNode> nodes = <FocusNode>{};
  static final List<FocusNode> sidebar = <FocusNode>[];

  /// 弹窗打开时侧栏仍在 widget 树里，但被遮罩盖住。此时按左/上不能把焦点
  /// 弹到弹窗背后的侧栏，否则用户会看到"焦点消失"。
  static int dialogDepth = 0;

  /// Shell 把内容视口的 GlobalKey 登记在这里。侧栏右键、内容区上边界、
  /// 顶栏下边界都要靠这块矩形区分「顶栏 / 内容区 / 侧栏」。
  static GlobalKey? contentKey;

  /// 内容页还在加载（例如网格的首屏请求未回来）时先挂起，等第一个内容区
  /// 可聚焦节点挂载后自动落焦点，免得切页后遥控器无处可去。
  static bool _pendingContentFocus = false;

  static void registerSidebar(Iterable<FocusNode> values) {
    sidebar
      ..clear()
      ..addAll(values);
  }

  static void unregisterSidebar() => sidebar.clear();

  static void unregisterContent(GlobalKey key) {
    if (contentKey == key) contentKey = null;
  }

  static void cancelPendingContentFocus() => _pendingContentFocus = false;

  /// 内容视口的全局矩形；未挂载 / 旧测试场景返回 null。
  static Rect? contentRect() {
    final context = contentKey?.currentContext;
    if (context == null) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// 这个节点是否落在内容视口内（用中心点判定，过滤 ListView 缓存区里
  /// 已经滚出视口的行）。
  static bool isInContent(FocusNode node) {
    final content = contentRect();
    if (content == null) return false;
    final rect = node.rect;
    if (rect.isEmpty) return false;
    return content.contains(rect.center);
  }

  /// 当前焦点树里所有真正可聚焦的叶子节点（跳过 FocusScope 自身）。
  ///
  /// 内容区里除了 [RemoteFocusable] 包装的控件，还有 Material 原生按钮 / 输入框
  /// 等自带焦点节点；只查注册表会漏掉空态「添加资源」这类按钮，导致侧栏按右键
  /// 找不到落入内容区的目标。
  static Iterable<FocusNode> _treeFocusNodes() sync* {
    final root = FocusManager.instance.rootScope;
    final raw = <FocusNode>[];
    for (final node in root.traversalDescendants) {
      if (node is FocusScopeNode) continue;
      if (node.parent == null || node.context == null || !node.canRequestFocus) {
        continue;
      }
      if (node.skipTraversal) continue;
      raw.add(node);
    }
    // 去掉自身只是焦点容器、里面还有别的可聚焦控件的包装节点（例如 shell 的
    // _shellFocus）：真正可操作的是内层节点；但注册表里显式登记的 RemoteFocusable
    // 即使内部还有嵌套按钮也保留，它本身就是卡片/行的主焦点。
    final containers = <FocusNode>{};
    for (final node in raw) {
      var parent = node.parent;
      while (parent != null) {
        containers.add(parent);
        parent = parent.parent;
      }
    }
    for (final node in raw) {
      if (containers.contains(node) && !nodes.contains(node)) continue;
      yield node;
    }
  }

  static List<FocusNode> _visibleContentNodes() {
    final content = contentRect();
    if (content == null) return <FocusNode>[];
    final result = <FocusNode>[];
    final seen = <FocusNode>{};
    for (final node in _treeFocusNodes()) {
      final rect = node.rect;
      if (rect.isEmpty || !content.contains(rect.center)) continue;
      if (seen.add(node)) result.add(node);
    }
    result.sort((a, b) {
      final byTop = a.rect.top.compareTo(b.rect.top);
      return byTop != 0 ? byTop : a.rect.left.compareTo(b.rect.left);
    });
    return result;
  }

  /// 「查看全部」这类分区头尾部动作：进内容区时不抢卡片主体的首焦点。
  static const String sectionMoreLabel = 'LcbSectionMore';

  static bool _isSectionMore(FocusNode node) =>
      node.debugLabel == sectionMoreLabel;

  /// 行优先找同方向最近节点：先锁定最近一行/列，再在该带内取次轴最近项。
  ///
  /// Flutter 默认几何遍历用「主轴距离 + 2×次轴距离」评分，会把右对齐的
  /// 「查看全部」串成一列，跳过左对齐的卡片行（从查看全部按下到下一个
  /// 查看全部）。这里改成 TV 网格规则：主轴最近带优先，带内对齐列。
  static FocusNode? nearestInDirection(
    FocusNode from,
    TraversalDirection direction,
  ) {
    final origin = from.rect;
    if (origin.isEmpty) return null;
    final vertical = direction == TraversalDirection.up ||
        direction == TraversalDirection.down;

    final gaps = <FocusNode, double>{};
    final offsets = <FocusNode, double>{};
    for (final node in _treeFocusNodes()) {
      if (node == from) continue;
      // 内层动作按钮（卡片上的 ⋯）由 _nearestInnerFocus 下沉处理。
      var ancestor = node.parent;
      var inner = false;
      while (ancestor != null) {
        if (ancestor == from) {
          inner = true;
          break;
        }
        ancestor = ancestor.parent;
      }
      if (inner) continue;
      final rect = node.rect;
      if (rect.isEmpty) continue;

      final dx = rect.center.dx - origin.center.dx;
      final dy = rect.center.dy - origin.center.dy;
      final ahead = switch (direction) {
        TraversalDirection.left => dx < -0.5,
        TraversalDirection.right => dx > 0.5,
        TraversalDirection.up => dy < -0.5,
        TraversalDirection.down => dy > 0.5,
      };
      if (!ahead) continue;

      final double gap = switch (direction) {
        TraversalDirection.left => origin.left - rect.right,
        TraversalDirection.right => rect.left - origin.right,
        TraversalDirection.up => origin.top - rect.bottom,
        TraversalDirection.down => rect.top - origin.bottom,
      };
      final double offset = vertical ? dx.abs() : dy.abs();
      gaps[node] = gap < 0 ? 0.0 : gap;
      offsets[node] = offset;
    }
    if (gaps.isEmpty) return null;

    if (!vertical) {
      // 水平只走同一横排（y 真正相交）。跨排最近项（如顶栏、分组头）不该
      // 被当作左右邻居——它们中心可能落在左侧，却不是「同行更左」；
      // 没有同行目标时返回 null，由 _onKey 退回侧栏 / 允许冒泡。
      FocusNode? best;
      var bestDistance = double.infinity;
      for (final node in gaps.keys) {
        final rect = node.rect;
        final sameRow =
            rect.top < origin.bottom && rect.bottom > origin.top;
        if (!sameRow) continue;
        final distance = (rect.center.dx - origin.center.dx).abs();
        if (distance < bestDistance) {
          bestDistance = distance;
          best = node;
        }
      }
      return best;
    }

    // 纵向：主轴最近带 + 带内次轴对齐。默认几何会把右对齐的「查看全部」
    // 串成一列，跳过下方左对齐卡片行。
    final minGap = gaps.values.reduce((a, b) => a < b ? a : b);
    final band = origin.height * 0.75 + 24;
    FocusNode? best;
    var bestOffset = double.infinity;
    var bestGap = double.infinity;
    for (final entry in gaps.entries) {
      if (entry.value > minGap + band) continue;
      final offset = offsets[entry.key]!;
      if (offset < bestOffset - 0.5 ||
          ((offset - bestOffset).abs() <= 0.5 && entry.value < bestGap)) {
        bestOffset = offset;
        bestGap = entry.value;
        best = entry.key;
      }
    }
    return best;
  }

  static FocusNode? _firstContentNode() {
    if (contentKey != null) {
      final visible = _visibleContentNodes();
      if (visible.isEmpty) return null;
      // 进内容区优先落到卡片主体；「查看全部」是分区头尾部动作，
      // 否则遥控器一进来就被串成一列查看全部，剧集卡片永远到不了。
      for (final node in visible) {
        if (!_isSectionMore(node)) return node;
      }
      return visible.first;
    }
    for (final node in nodes) {
      if (node.parent != null && node.context != null) return node;
    }
    return null;
  }

  static void _requestNode(
    FocusNode node, {
    double? alignment,
    ScrollPositionAlignmentPolicy? alignmentPolicy,
  }) {
    if (node.parent == null || node.context == null) return;
    node.requestFocus();
    if (alignment != null || alignmentPolicy != null) {
      try {
        Scrollable.ensureVisible(
          node.context!,
          alignment: alignment ?? 0.0,
          duration: Duration.zero,
          alignmentPolicy:
              alignmentPolicy ?? ScrollPositionAlignmentPolicy.explicit,
        );
      } on Object {
        // 节点不在滚动容器里时没有可对齐的视口，焦点已经切过去即可。
      }
    }
  }

  /// 内容区当前的滚动容器；未挂载或页面不可滚时返回 null。
  static ScrollableState? contentScrollable() {
    final context = contentKey?.currentContext;
    if (context == null) return null;
    return findPageScrollable(context);
  }

  /// 长按连发的最小间隔：Android TV / 桌面键盘每秒约 20–30 次连发，
  /// 不节流时按住半秒就会翻十几屏，直接冲过目标。
  static const _acceleratedCooldown = Duration(milliseconds: 140);

  static DateTime? _lastAcceleratedScrollAt;

  /// 测试用时钟；null 时取真实时间。长按连发的冷却依赖它，widget test
  /// 的假时钟不会推进 DateTime.now。
  @visibleForTesting
  static DateTime Function()? debugScrollClock;

  @visibleForTesting
  static void resetScrollThrottle() {
    _lastAcceleratedScrollAt = null;
    debugScrollClock = null;
  }

  /// 方向键到可视边界时滚一屏，并把焦点接到新露出的项上。
  ///
  /// 懒加载 ListView 不会预先挂载视口外的行，方向遍历找不到下方节点；
  /// 这里直接滚动内容区，下一帧再把焦点交给新进视口的第一个/最后一个
  /// 可聚焦项。TV 遥控器没有 PageDown，这是唯一能翻到下面的路径。
  /// 返回是否真的滚动了。
  static bool scrollContentForFocus(
    FocusNode from,
    TraversalDirection direction, {
    bool accelerated = false,
  }) {
    final state = contentScrollable();
    if (state == null || !state.position.hasPixels) return false;
    final position = state.position;
    if (position.maxScrollExtent <= position.minScrollExtent) return false;
    final down = direction == TraversalDirection.down;
    // 长按连发（KeyRepeatEvent）一次翻一整屏，比单击的 0.8 屏更快；
    // 焦点随屏落到新露出的首/末项，不会退到左侧菜单。
    final fraction = accelerated ? 1.0 : 0.8;
    final now = (debugScrollClock ?? DateTime.now)();
    if (accelerated) {
      final last = _lastAcceleratedScrollAt;
      if (last != null &&
          !now.isBefore(last) &&
          now.difference(last) < _acceleratedCooldown) {
        return false;
      }
    }
    final delta = position.viewportDimension * fraction * (down ? 1 : -1);
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    ).toDouble();
    if (target == position.pixels) return false;
    position.jumpTo(target);
    if (accelerated) _lastAcceleratedScrollAt = now;
    // 懒加载列表会在 jumpTo 后的布局阶段回收视口外的列表项，原聚焦节点
    // 的 Element / RenderObject 可能已经失效；帧回调里绝不能再访问 from，
    // 落点完全按滚动后的可见节点重新选。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (dialogDepth > 0) return;
      _focusAfterScroll(direction);
    });
    return true;
  }

  static void _focusAfterScroll(TraversalDirection direction) {
    final visible = _visibleContentNodes();
    if (visible.isEmpty) return;
    final preferred = visible
        .where((node) => !_isSectionMore(node))
        .toList();
    final pool = preferred.isEmpty ? visible : preferred;
    _requestNode(
      direction == TraversalDirection.down ? pool.first : pool.last,
    );
  }

  /// 焦点落到内容区第一个可见可聚焦项（阅读顺序：上→下、左→右）。
  ///
  /// 侧栏按右键调用；如果当前页还没有可聚焦项（加载中），会挂起等待第一个
  /// 内容节点挂载后自动落焦点。返回是否立即找到了落点。
  static bool focusContent() {
    if (dialogDepth > 0) return false;
    final node = _firstContentNode();
    if (node == null) {
      _pendingContentFocus = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _fulfillPendingContentFocus(),
      );
      return false;
    }
    _pendingContentFocus = false;
    _requestNode(node);
    return true;
  }

  static void _fulfillPendingContentFocus() {
    if (!_pendingContentFocus || dialogDepth > 0) return;
    final node = _firstContentNode();
    if (node == null) return;
    _pendingContentFocus = false;
    _requestNode(node);
  }

  /// RemoteFocusable 挂载时通知注册表：页面数据到位后补上挂起的自动聚焦。
  static void _notifyNodeMounted() {
    if (!_pendingContentFocus) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _fulfillPendingContentFocus(),
    );
  }

  /// 内容区按上键时回到顶栏：取内容视口之外的第一个可聚焦项（阅读顺序）。
  /// 顶栏没有可聚焦项时返回 false，由调用方退回侧栏。
  static bool focusHeader() {
    if (dialogDepth > 0) return false;
    final content = contentRect();
    final candidates = <FocusNode>[];
    if (content != null) {
      for (final node in _treeFocusNodes()) {
        final rect = node.rect;
        if (rect.isEmpty) continue;
        // 只认顶栏（内容视口上方）的节点，避免把侧栏、弹层等其它区域当顶栏。
        if (rect.bottom > content.top + 1) continue;
        candidates.add(node);
      }
    } else {
      // 未登记内容视口的老测试场景：按注册节点推断顶栏候选，排除侧栏。
      final side = sidebar.toSet();
      for (final node in nodes) {
        if (node.parent == null || node.context == null) continue;
        if (side.contains(node)) continue;
        final rect = node.rect;
        if (!rect.isEmpty) candidates.add(node);
      }
    }
    if (candidates.isEmpty) return false;
    // 顶栏是横条（窄窗口会折成两行）：按行带从上到下，行内从左到右。
    // 纯按 left 排序会在折行时按列交叉跳；纯按 top 排序又会让铺满 60px
    // 高度的搜索钮压过 32px 高的源/平台 chip。
    final sortedByY = [...candidates]
      ..sort((a, b) => a.rect.center.dy.compareTo(b.rect.center.dy));
    final rowOf = <FocusNode, int>{};
    var row = 0;
    double? rowCenter;
    for (final node in sortedByY) {
      final center = node.rect.center.dy;
      if (rowCenter == null || (center - rowCenter).abs() > 24) {
        row++;
        rowCenter = center;
      }
      rowOf[node] = row;
    }
    candidates.sort((a, b) {
      final byRow = rowOf[a]!.compareTo(rowOf[b]!);
      return byRow != 0 ? byRow : a.rect.left.compareTo(b.rect.left);
    });
    _pendingContentFocus = false;
    _requestNode(candidates.first);
    return true;
  }

  /// 按 debugLabel 定位节点（设置子页返回时回到刚才打开它的那一行）。
  static bool focusByDebugLabel(String label, {double alignment = 0.5}) {
    if (dialogDepth > 0) return false;
    FocusNode? fallback;
    for (final node in nodes) {
      if (node.debugLabel != label) continue;
      if (node.parent == null || node.context == null) continue;
      final rect = node.rect;
      if (rect.isEmpty) continue;
      final content = contentRect();
      if (content == null || content.contains(rect.center)) {
        fallback = node;
        break;
      }
      fallback ??= node;
    }
    if (fallback == null) return false;
    _pendingContentFocus = false;
    _requestNode(fallback, alignment: alignment);
    return true;
  }

  /// 侧栏右键：优先进内容区；首页空态/加载中还没有可聚焦内容时改落顶栏，
  /// 否则遥控器在侧栏按右没反应，顶栏的「切换源 / 切换平台」也到不了。
  ///
  /// 落到顶栏时故意不保留排队的内容自动聚焦：用户已经在操作顶栏，
  /// 内容稍后加载完不该把焦点从顶栏抢走。
  static bool focusContentOrHeader() {
    if (dialogDepth > 0) return false;
    final node = _firstContentNode();
    if (node != null) {
      _pendingContentFocus = false;
      _requestNode(node);
      return true;
    }
    _pendingContentFocus = false;
    return focusHeader();
  }

  /// 兼容旧调用：优先内容区，fallback 到首个挂载节点。
  static void focusFirst() {
    if (focusContent()) return;
    for (final node in nodes) {
      if (node.parent != null) {
        node.requestFocus();
        return;
      }
    }
  }

  /// 由 shell 提供：回到离开侧栏时所在的那一项，而不是永远回首页。
  /// 缺失时退回注册表里的第一个节点（独立 widget / 测试场景）。
  static VoidCallback? focusSidebarCallback;

  /// 内容区/顶栏按左或上时，若同一行/列已经没有更近的节点，回到侧栏。
  static void focusSidebar() {
    _pendingContentFocus = false;
    if (dialogDepth > 0) return;
    final callback = focusSidebarCallback;
    if (callback != null) {
      callback();
      return;
    }
    for (final node in sidebar) {
      if (node.parent != null) {
        node.requestFocus();
        return;
      }
    }
  }
}

class RemoteFocusable extends StatefulWidget {
  const RemoteFocusable({
    super.key,
    required this.child,
    this.onTap,
    this.autofocus = false,
    this.focusNode,
    this.borderRadius = 8,
    this.debugLabel,
    this.showRing,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool autofocus;
  final FocusNode? focusNode;
  final double borderRadius;
  final String? debugLabel;

  /// Overrides the platform ring policy; null uses [showFocusRing].
  final bool? showRing;

  @override
  State<RemoteFocusable> createState() => _RemoteFocusableState();
}

class _RemoteFocusableState extends State<RemoteFocusable> {
  FocusNode? _owned;

  FocusNode get node =>
      widget.focusNode ??
      (_owned ??= FocusNode(debugLabel: widget.debugLabel));

  @override
  void initState() {
    super.initState();
    RemoteFocusRegistry.nodes.add(node);
    RemoteFocusRegistry._notifyNodeMounted();
  }

  @override
  void dispose() {
    RemoteFocusRegistry.nodes.remove(node);
    _owned?.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(BuildContext context, FocusNode node, KeyEvent event) {
    // Android TV 长按方向键发的是 KeyRepeatEvent（不是 repeated: true 的
    // KeyDownEvent）。若在这里忽略，事件会冒泡到 shell 的 CallbackShortcuts，
    // 于是「右边长按下键」被当成侧栏下键，焦点突然跳到左边菜单。
    final repeat = event is KeyRepeatEvent;
    if (event is! KeyDownEvent && !repeat) return KeyEventResult.ignored;
    // Ctrl/Alt/Meta 组合键属于全局快捷键（例如 Ctrl+K 搜索），不能在这里被
    // 当成"确认"消费掉。
    if (HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isAltPressed ||
        HardwareKeyboard.instance.isMetaPressed) {
      return KeyEventResult.ignored;
    }

    final direction = _directionFor(event.logicalKey);
    if (direction != null) {
      final dialog = RemoteFocusRegistry.dialogDepth > 0;
      final content = dialog ? null : RemoteFocusRegistry.contentRect();
      final inContent = content != null && RemoteFocusRegistry.isInContent(node);
      final inHeader = content != null &&
          !inContent &&
          !node.rect.isEmpty &&
          node.rect.top < content.top;
      // 顶栏是单行横条：按下键直接进内容区，避免按几何遍历落到左侧的侧栏项；
      // 按上键已经到顶，吞掉事件，免得被铺满顶栏高度的搜索钮抢走焦点。
      if (inHeader && direction == TraversalDirection.down) {
        RemoteFocusRegistry.focusContent();
        return KeyEventResult.handled;
      }
      if (inHeader && direction == TraversalDirection.up) {
        return KeyEventResult.handled;
      }
      // 长按连发：在内容区直接整屏加速翻页，焦点接到新露出的项；到底/到顶
      // 也吞掉事件，绝不冒泡给侧栏的 CallbackShortcuts。
      if (repeat &&
          inContent &&
          (direction == TraversalDirection.down ||
              direction == TraversalDirection.up)) {
        RemoteFocusRegistry.scrollContentForFocus(
          node,
          direction,
          accelerated: true,
        );
        return KeyEventResult.handled;
      }
      // 行优先几何：先锁定最近一行/列，再对齐次轴。默认 DirectionalFocusIntent
      // 会把「查看全部」串成一列、跳过下方卡片行，这里优先用网格规则落点。
      if (!dialog) {
        final nearest = RemoteFocusRegistry.nearestInDirection(node, direction);
        if (nearest != null) {
          // 缓存区里已挂载但还没完全露出的下一行：把焦点交给它并按需滚进视口，
          // 否则焦点会停在屏幕外，看起来像「按了没反应」。
          RemoteFocusRegistry._requestNode(
            nearest,
            alignmentPolicy: switch (direction) {
              TraversalDirection.down =>
                ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
              TraversalDirection.up =>
                ScrollPositionAlignmentPolicy.keepVisibleAtStart,
              _ => null,
            },
          );
          return KeyEventResult.handled;
        }
        // 到可视下/上边界（懒加载列表还没建出下一行）时滚一屏再继续走焦点。
        if (inContent &&
            (direction == TraversalDirection.down ||
                direction == TraversalDirection.up) &&
            RemoteFocusRegistry.scrollContentForFocus(node, direction)) {
          return KeyEventResult.handled;
        }
      }
      // 就地触发一次方向遍历：找到同一行/列、相邻卡片或网格里的最近节点就交棒。
      final before = FocusManager.instance.primaryFocus;
      final intent = DirectionalFocusIntent(direction);
      final action = Actions.maybeFind<DirectionalFocusIntent>(
        context,
        intent: intent,
      );
      if (action != null && action.isActionEnabled) {
        Actions.invoke(context, intent);
      }
      if (FocusManager.instance.primaryFocus != before) {
        return KeyEventResult.handled;
      }
      if (dialog) return KeyEventResult.handled;
      // 卡片/行内部嵌套的动作按钮（如源卡片里的「⋯」）几何上完全落在父节点
      // 矩形内，Flutter 的方向遍历会跳过；同方向没有外部目标时下沉到子节点。
      final child = _nearestInnerFocus(node, direction);
      if (child != null) {
        RemoteFocusRegistry._requestNode(child);
        return KeyEventResult.handled;
      }
      switch (direction) {
        case TraversalDirection.left:
          RemoteFocusRegistry.focusSidebar();
          break;
        case TraversalDirection.up:
          if (inContent) {
            if (!RemoteFocusRegistry.focusHeader()) {
              RemoteFocusRegistry.focusSidebar();
            }
          } else if (content == null) {
            // 独立 widget / 旧测试场景没有内容区矩形，保持原本的退回侧栏行为。
            RemoteFocusRegistry.focusSidebar();
          }
          break;
        case TraversalDirection.down:
        case TraversalDirection.right:
          break;
      }
      return KeyEventResult.handled;
    }

    final onTap = widget.onTap;
    if (onTap != null && !repeat && isActivateKey(event.logicalKey)) {
      onTap();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 同一子树内、在当前节点按压方向上的最近可聚焦子节点。
  FocusNode? _nearestInnerFocus(
    FocusNode node,
    TraversalDirection direction,
  ) {
    final from = node.rect;
    if (from.isEmpty) return null;
    FocusNode? best;
    var bestDistance = double.infinity;
    for (final child in node.traversalDescendants) {
      if (child == node || child.context == null || !child.canRequestFocus) {
        continue;
      }
      final rect = child.rect;
      if (rect.isEmpty) continue;
      final dx = rect.center.dx - from.center.dx;
      final dy = rect.center.dy - from.center.dy;
      final double delta = switch (direction) {
        TraversalDirection.left => -dx,
        TraversalDirection.right => dx,
        TraversalDirection.up => -dy,
        TraversalDirection.down => dy,
      };
      if (delta <= 0.5) continue;
      if (delta < bestDistance) {
        bestDistance = delta;
        best = child;
      }
    }
    return best;
  }

  TraversalDirection? _directionFor(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.arrowUp) return TraversalDirection.up;
    if (key == LogicalKeyboardKey.arrowDown) return TraversalDirection.down;
    if (key == LogicalKeyboardKey.arrowLeft) return TraversalDirection.left;
    if (key == LogicalKeyboardKey.arrowRight) return TraversalDirection.right;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: node,
      autofocus: widget.autofocus,
      debugLabel: widget.debugLabel,
      onFocusChange: (focused) {
        if (focused) RemoteFocusRegistry.cancelPendingContentFocus();
      },
      onKeyEvent: (node, event) => _onKey(context, node, event),
      child: Builder(
        builder: (context) {
          // hasPrimaryFocus: 卡片内嵌的动作按钮获得焦点时只画内层焦点框，
          // 不让外层卡片同时亮起第二圈紫框。
          final focused = Focus.of(context).hasPrimaryFocus;
          // 手机窄屏是触屏交互，点一下就留个紫框只会被当成视觉回归；焦点
          // 功能本身照常工作，只是不画框。TV/桌面是侧栏布局（>=600），
          // 那里才需要看得见焦点落在哪。
          final wide = MediaQuery.sizeOf(context).width >= 600;
          return Container(
            // foregroundDecoration 不参与布局：decoration 的 border 会把
            // Container 撑大 2px×2，LcbRail 的紧 SizedBox 会报 BOTTOM OVERFLOW。
            foregroundDecoration: focused && wide && showFocusRing(widget.showRing)
                ? BoxDecoration(
                    border: Border.all(
                      color: const Color(0xFF5B4BDB),
                      width: 2,
                    ),
                    borderRadius: BorderRadius.circular(widget.borderRadius),
                  )
                : null,
            child: widget.child,
          );
        },
      ),
    );
  }
}

/// 裸 [GestureDetector] 的直接替身：参数完全一致，额外给可点区域补手型光标。
///
/// 弹框关闭钮、确认按钮、评论/搜索历史胶囊、设置行等大量点击区域原本用裸
/// GestureDetector，鼠标移上去没有 click 光标。逐处补 MouseRegion 容易漏，
/// 这里做成一个 drop-in 替身，统一在共用层补齐。
///
/// 只要控件带确认回调（[onTap] 或 [onActivate]），默认还会进入焦点树：TV
/// 遥控器的方向键 / 确认键因此能覆盖设置行、卡片、搜索历史、播放器按钮等
/// 所有原本只靠手指点击的控件。已经由外层 [RemoteFocusable] /
/// [RemoteGestureDetector] 承担焦点的包裹层传 `focusable: false`；整屏手势
/// 区域（播放器画面、点外部关闭遮罩）同样传 false，避免成为遍历目标。
class ClickGestureDetector extends GestureDetector {
  ClickGestureDetector({
    super.key,
    super.child,
    super.onTapDown,
    super.onTapUp,
    super.onTap,
    super.onTapMove,
    super.onTapCancel,
    super.onSecondaryTap,
    super.onSecondaryTapDown,
    super.onSecondaryTapUp,
    super.onSecondaryTapCancel,
    super.onTertiaryTapDown,
    super.onTertiaryTapUp,
    super.onTertiaryTapCancel,
    super.onDoubleTapDown,
    super.onDoubleTap,
    super.onDoubleTapCancel,
    super.onLongPressDown,
    super.onLongPressCancel,
    super.onLongPress,
    super.onLongPressStart,
    super.onLongPressMoveUpdate,
    super.onLongPressUp,
    super.onLongPressEnd,
    super.onSecondaryLongPressDown,
    super.onSecondaryLongPressCancel,
    super.onSecondaryLongPress,
    super.onSecondaryLongPressStart,
    super.onSecondaryLongPressMoveUpdate,
    super.onSecondaryLongPressUp,
    super.onSecondaryLongPressEnd,
    super.onTertiaryLongPressDown,
    super.onTertiaryLongPressCancel,
    super.onTertiaryLongPress,
    super.onTertiaryLongPressStart,
    super.onTertiaryLongPressMoveUpdate,
    super.onTertiaryLongPressUp,
    super.onTertiaryLongPressEnd,
    super.onVerticalDragDown,
    super.onVerticalDragStart,
    super.onVerticalDragUpdate,
    super.onVerticalDragEnd,
    super.onVerticalDragCancel,
    super.onHorizontalDragDown,
    super.onHorizontalDragStart,
    super.onHorizontalDragUpdate,
    super.onHorizontalDragEnd,
    super.onHorizontalDragCancel,
    super.onForcePressStart,
    super.onForcePressPeak,
    super.onForcePressUpdate,
    super.onForcePressEnd,
    super.onPanDown,
    super.onPanStart,
    super.onPanUpdate,
    super.onPanEnd,
    super.onPanCancel,
    super.onScaleStart,
    super.onScaleUpdate,
    super.onScaleEnd,
    super.behavior,
    super.excludeFromSemantics,
    super.dragStartBehavior,
    super.trackpadScrollCausesScale,
    super.trackpadScrollToScaleFactor,
    super.supportedDevices,
    this.focusable = true,
    this.onActivate,
    this.focusDebugLabel,
    this.focusNode,
    this.autofocus = false,
  });

  /// 是否把可点区域接入遥控器焦点树；默认 true。
  final bool focusable;

  /// 遥控器确认键触发的回调；省略时使用 [onTap]。只需要响应指针
  /// （如 onTapDown）的按钮可单独给出，或干脆不接入焦点树。
  final VoidCallback? onActivate;

  /// 进焦点树时的 debugLabel（设置页用它做返回定位）。
  final String? focusDebugLabel;

  /// 可选的外部焦点节点 / 自动聚焦标记，透传给 [RemoteFocusable]。
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final gesture = super.build(context);
    final clickable = onTap != null ||
        onTapDown != null ||
        onSecondaryTap != null ||
        onLongPress != null ||
        onDoubleTap != null;
    if (!clickable) return gesture;
    final withCursor = MouseRegion(
      cursor: SystemMouseCursors.click,
      // 让光标铺满整行/整个按钮，包括 Row 的空白区；不拦截下层手势。
      hitTestBehavior: HitTestBehavior.translucent,
      child: gesture,
    );
    final activate = onTap ?? onActivate;
    if (!focusable || activate == null) return withCursor;
    return RemoteFocusable(
      onTap: activate,
      debugLabel: focusDebugLabel,
      focusNode: focusNode,
      autofocus: autofocus,
      child: withCursor,
    );
  }
}

/// 顶栏那些 `MouseRegion > GestureDetector > Container` 小按钮的直接替身。
/// 把 `GestureDetector(` 换成 `RemoteGestureDetector(` 即可进入焦点树，
/// 不用把每个类的 build 重新缩进一遍。
class RemoteGestureDetector extends StatelessWidget {
  const RemoteGestureDetector({
    super.key,
    required this.child,
    this.onTap,
    this.onTapDown,
    this.onSecondaryTap,
    this.onLongPress,
    this.behavior,
    this.debugLabel,
    this.borderRadius = 8,
  });

  final Widget child;
  final VoidCallback? onTap;
  final GestureTapDownCallback? onTapDown;
  final GestureTapCallback? onSecondaryTap;
  final VoidCallback? onLongPress;
  final HitTestBehavior? behavior;
  final String? debugLabel;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final gesture = GestureDetector(
      onTap: onTap,
      onTapDown: onTapDown,
      onSecondaryTap: onSecondaryTap,
      onLongPress: onLongPress,
      behavior: behavior,
      child: child,
    );
    // 所有可点行共用这里的鼠标手型：切换资源/平台弹框、设置行、卡片等
    // 走的都是 RemoteGestureDetector，逐个弹框补 MouseRegion 既容易漏也会
    // 和外层用于 hover 底色的 MouseRegion 叠在一起。translucent 让光标覆盖
    // 整行（包括 Row 的空白区），同时不拦截下面 GestureDetector 的手势。
    final clickable = onTap != null ||
        onTapDown != null ||
        onSecondaryTap != null ||
        onLongPress != null;
    return RemoteFocusable(
      onTap: onTap,
      debugLabel: debugLabel,
      borderRadius: borderRadius,
      child: clickable
          ? MouseRegion(
              cursor: SystemMouseCursors.click,
              hitTestBehavior: HitTestBehavior.translucent,
              child: gesture,
            )
          : gesture,
    );
  }
}
