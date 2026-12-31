import 'dart:async';

import 'package:flutter/foundation.dart';

import 'store.dart';

/// 猫源网盘登录弹窗展示器：由 shell 注册，三端共用同一个可操作弹窗。
typedef CatNetdiskLoginShower = Future<void> Function(String? message);

/// 猫源 `/play` 的失败是否属于「该站点不支持 `/play` 直链」的兼容性信号。
///
/// 只有路由不存在（404）、`no such vod`、`unknown action` 等明确的「源不
/// 支持」才允许调用方回退 detail 已给的直链，并按站点记住不再重探：
///
///   * 401 / `PANEL_LOGIN_REQUIRED`（含空 body）绝不能回退——那是登录态
///     失效，回退直链等于绕开网盘登录；调用方应弹出登录引导。
///   * 超时（[status] 为 null）和 5xx 也不能回退——源只是暂时不可用，直链
///     未必还能用，误记成直链源会让后续播放一直跳过 `/play`。
bool isCatPlayIncompatible(int? status, Map<String, dynamic>? body) {
  if (status == null || status == 401 || status >= 500) return false;
  final code = body?['code'];
  if (code is String && code.toUpperCase() == 'PANEL_LOGIN_REQUIRED') {
    return false;
  }
  if (status == 404) return true;
  final text = [
    body?['error'],
    body?['message'],
    code,
  ].whereType<String>().join(' ').toLowerCase();
  if (text.isEmpty) return false;
  return text.contains('no such vod') ||
      text.contains('unknown action') ||
      text.contains('unsupported action') ||
      text.contains('action not supported');
}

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

  bool? _panelAuthEnabled;
  bool _panelLoginRequired = false;

  /// 配置面板是否启用了访问密码；null 表示尚未从面板侧得知。
  bool? get panelAuthEnabled => _panelAuthEnabled;

  /// 最近一次面板请求是否因未登录面板被 401（PANEL_LOGIN_REQUIRED）。
  bool get panelLoginRequired => _panelLoginRequired;

  /// 面板备份恢复成功后由代理触发：App 根据此重载当前猫源并重同步站点。
  Future<void> Function()? onBackupRestored;

  String? get pendingSourceId => _pendingSourceId;

  String? get lastError => _lastError;

  /// 已确认 `/play` 不兼容直链的站点（sourceId|siteKey）。只记本次运行：
  /// 重启或备份恢复重新加载源后会重新探测，避免源码修好后永久跳过 `/play`。
  final Set<String> _directPlaySites = {};

  bool isDirectPlaySite(String sourceId, String siteKey) =>
      _directPlaySites.contains('$sourceId|$siteKey');

  void markDirectPlaySite(String sourceId, String siteKey) {
    _directPlaySites.add('$sourceId|$siteKey');
  }

  void clearDirectPlaySites() => _directPlaySites.clear();

  void markOpened(String? sourceId) {
    _pendingSourceId = sourceId;
    _lastError = null;
  }

  void notifyPanelChanged() => onPanelChanged?.call();

  /// `GET /website/panel-auth/status` 或登录/登出结果回填的面板密码状态。
  void reportPanelAuthStatus({required bool enabled, bool? authenticated}) {
    var changed = false;
    if (_panelAuthEnabled != enabled) {
      _panelAuthEnabled = enabled;
      changed = true;
    }
    if (authenticated == true && _panelLoginRequired) {
      _panelLoginRequired = false;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void reportPanelLoginRequired() {
    if (_panelLoginRequired) return;
    _panelLoginRequired = true;
    notifyListeners();
  }

  /// 已观察到一次成功的受保护面板请求：浏览器/WebView 当前已登录。
  void reportPanelAuthenticated() {
    if (!_panelLoginRequired) return;
    _panelLoginRequired = false;
    notifyListeners();
  }

  void notifyBackupRestored() {
    final handler = onBackupRestored;
    if (handler != null) unawaited(handler());
  }

  /// 备份恢复会替换面板配置、源文件与数据库；原版要求重启服务才完整生效。
  /// 这里卸载并重新加载当前猫源，再把站点列表同步回 App。
  Future<bool> reloadAfterRestore(AppStore store) async {
    final source = store.currentSource;
    final spider = store.spider;
    final md5Url = source == null ? null : store.spiderAddressOf(source);
    if (source == null || spider == null || md5Url == null) {
      _lastError = '当前没有可重新加载的猫源';
      return false;
    }
    final ok = await spider.ensureLoaded(
      id: source.id,
      md5Url: md5Url,
      force: true,
    );
    if (!ok) {
      _lastError = spider.lastError ?? '猫源重新加载失败，请稍后重试';
      return false;
    }
    // 备份里可能带着另一套面板密码配置与更新后的源文件，恢复后重新探测。
    _panelAuthEnabled = null;
    _panelLoginRequired = false;
    _directPlaySites.clear();
    _pendingSourceId = source.id;
    // 源刚刚已经强制重载过，同步站点列表时不必再重载一次。
    await syncIfNeeded(store, reloadForNewSites: false);
    return true;
  }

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
  Future<int> syncIfNeeded(
    AppStore store, {
    bool reloadForNewSites = true,
  }) {
    final inFlight = _syncing;
    if (inFlight != null) return inFlight;
    final future = _runSync(store, reloadForNewSites: reloadForNewSites);
    _syncing = future;
    future.whenComplete(() {
      if (identical(_syncing, future)) _syncing = null;
    }).ignore();
    return future;
  }

  Future<int> _runSync(
    AppStore store, {
    required bool reloadForNewSites,
  }) async {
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
      final count = await store.syncCatPanelSites(
        matches.first,
        reloadForNewSites: reloadForNewSites,
      );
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
    onBackupRestored = null;
    netdiskLoginShower = null;
    _retryPlayback = null;
    super.dispose();
  }
}
