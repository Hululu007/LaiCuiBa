import 'dart:async';

import 'package:flutter/foundation.dart';

import 'store.dart';

/// 猫源网盘登录弹窗展示器：由 shell 注册，三端共用同一个可操作弹窗。
typedef CatNetdiskLoginShower = Future<void> Function(String? message);

/// 猫源配置面板的会话状态（每个 [AppStore] 一份）。
///
/// 之前这些状态散落在 `CatPanelSync`、`CatNetdiskLoginPrompt` 与
/// `CatMessageBridge.onOpenPanelRequest` 的全局静态字段里：测试之间会串状态，
/// 重试回调不会随播放成功清掉，并发触发的同步也会重复执行。收进实例后，
/// 生命周期跟着 store 走，所有面板入口都读写同一份会话。
class CatPanelSession extends ChangeNotifier {
  String? _pendingSourceId;
  String? _lastError;
  Future<int>? _syncing;
  VoidCallback? _retryPlayback;
  int _retryToken = 0;

  /// 面板自身报告有改动（导入源仓库、应用内 WebView 关闭）时调用，
  /// 由 App 根注册为立即同步站点列表。
  VoidCallback? onPanelChanged;

  /// 猫源经 `messageToDart(openInternalWebview)` 请求打开配置页时的处理器，
  /// 由 App 根注册；未注册时桥接层回退到系统浏览器。
  void Function(Uri uri)? onOpenPanelRequest;

  /// 由 shell 注册；为 null 时（无 shell）静默忽略登录引导。
  CatNetdiskLoginShower? netdiskLoginShower;

  String? get pendingSourceId => _pendingSourceId;

  String? get lastError => _lastError;

  void markOpened(String? sourceId) {
    _pendingSourceId = sourceId;
    _lastError = null;
  }

  void notifyPanelChanged() => onPanelChanged?.call();

  Future<void> promptNetdiskLogin([String? message]) {
    final shower = netdiskLoginShower;
    if (shower == null) return Future<void>.value();
    return shower(message);
  }

  /// 记录「已登录，重试播放」要重跑的那一集；返回的令牌用于只在仍是
  /// 当前播放请求时清除，避免旧请求的回调覆盖新一集。
  int setPlaybackRetry(VoidCallback? callback) {
    _retryPlayback = callback;
    return ++_retryToken;
  }

  void clearPlaybackRetry(int token) {
    if (token != _retryToken) return;
    _retryPlayback = null;
  }

  void clearAllPlaybackRetry() {
    _retryToken++;
    _retryPlayback = null;
  }

  void invokePlaybackRetry() => _retryPlayback?.call();

  /// 消费「打开过面板」标记并同步站点列表。并发调用共享同一次同步，
  /// 避免导入即时同步、WebView 关闭与 resume 同时触发多轮重同步。
  Future<int> syncIfNeeded(AppStore store) {
    final inFlight = _syncing;
    if (inFlight != null) return inFlight;
    final future = _runSync(store);
    _syncing = future;
    future.whenComplete(() {
      if (identical(_syncing, future)) _syncing = null;
    }).ignore();
    return future;
  }

  Future<int> _runSync(AppStore store) async {
    final id = _pendingSourceId;
    if (id == null) return 0;
    final matches = [
      for (final source in store.sources)
        if (source.id == id) source,
    ];
    if (matches.isEmpty || store.spiderAddressOf(matches.first) == null) {
      // The source no longer exists or is not panel-capable: retrying on every
      // resume would never succeed, so drop the flag.
      if (_pendingSourceId == id) _pendingSourceId = null;
      _lastError = null;
      return 0;
    }
    try {
      final count = await store.syncCatPanelSites(matches.first);
      if (count == null) {
        // Runtime/list unavailable right now (panel password 401, not loaded,
        // route absent, ...): keep pending so the next resume retries instead
        // of silently losing the edits made in the panel.
        final reason = store.spider?.lastError;
        _lastError = (reason != null && reason.isNotEmpty)
            ? reason
            : '猫源站点列表同步失败，请检查配置网页是否需要登录';
        return 0;
      }
      if (_pendingSourceId == id) _pendingSourceId = null;
      _lastError = null;
      return count;
    } on Object {
      // A sync failure (or even a store/spider exception) must never escape
      // into the lifecycle callback; keep pending for the next resume.
      _lastError = '猫源站点列表同步失败，请稍后重试';
      return 0;
    }
  }

  @override
  void dispose() {
    onPanelChanged = null;
    onOpenPanelRequest = null;
    netdiskLoginShower = null;
    _retryPlayback = null;
    super.dispose();
  }
}
