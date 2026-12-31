/// Resolves the address of a catvod (猫源) source's own config panel.
///
/// The original 猫源 serves its management panel at `GET /website` on the
/// fastify server (the panel route group is registered with prefix `/website`;
/// the bare `/` is a 404). The扫码/Cookie login controls live inside that
/// page. The app never implements a cloud OAuth flow itself: it just opens the
/// source's panel. This file owns the only two decisions needed to do that
/// honestly -- which address is the panel, and what to say when there is no
/// running source to open.
library;

import 'package:flutter/foundation.dart' show VoidCallback;

import 'store.dart';
import 'tv_lan_pairing.dart' show lanIpv4Addresses;

/// A panel address, or the honest reason why there is none.
class CatPanelTarget {
  const CatPanelTarget(this.uri, {this.reason});

  final Uri? uri;
  final String? reason;

  bool get ok => uri != null;
}

/// Builds the panel URL for a running source port.
///
/// Returns null rather than a blank page for a missing/invalid port: opening
/// `about:blank` would look like a working panel while showing nothing.
/// [host] defaults to loopback; the mobile QR card swaps in a LAN address via
/// [catPanelLanUri] so another device on the same Wi-Fi can scan it.
Uri? catPanelUri(int? port, {String host = '127.0.0.1'}) {
  if (port == null || port <= 0 || port > 65535) return null;
  // The panel group is registered under /website, so the bare root is a 404.
  return Uri.parse('http://$host:$port/website');
}

/// Replaces the loopback host with the first LAN IPv4 address, matching the
/// original's phone-side QR card (which points at the LAN address so a PC or
/// another phone on the same Wi-Fi can open the panel).
///
/// Falls back to [loopback] when there is no LAN address; never returns null
/// for a valid loopback so a QR card always has an address to display.
Future<Uri?> catPanelLanUri(
  Uri? loopback, {
  Future<List<String>> Function()? addresses,
}) async {
  if (loopback == null) return null;
  final list = await (addresses ?? lanIpv4Addresses)();
  for (final address in list) {
    if (address.isNotEmpty && !address.contains(':')) {
      return loopback.replace(host: address);
    }
  }
  return loopback;
}

/// Finds an already-running panel, or boots the current source once to get it.
///
/// Dependencies are passed in as narrow callbacks so this can be tested
/// without a Node runtime, a bundle download or an [AppStore].
Future<CatPanelTarget> resolveCatPanelTarget({
  required int? Function() sourcePort,
  String? Function()? loadedId,
  required String? sourceId,
  required String? subscriptionUrl,
  required Future<bool> Function(String id, String md5Url) ensureLoaded,
  String? Function()? failureMessage,
}) async {
  final running = catPanelUri(sourcePort());
  // The runtime holds one source at a time. Reuse the running panel only when
  // it belongs to the source the user actually picked, otherwise boot the
  // chosen subscription so the browser lands on that source's own panel.
  final current = loadedId?.call();
  if (running != null && (current == null || current == sourceId)) {
    return CatPanelTarget(running);
  }

  final id = sourceId;
  final url = subscriptionUrl;
  if (id == null || id.isEmpty || url == null || url.isEmpty) {
    return const CatPanelTarget(
      null,
      reason: '当前没有已加载的猫源，也没有可启动的猫源订阅；'
        '请先添加一个猫源，再打开它的配置网页。',
    );
  }

  final ok = await ensureLoaded(id, url);
  if (!ok) {
    return CatPanelTarget(
      null,
      reason: failureMessage?.call() ?? '猫源启动失败，请检查网络后重试',
    );
  }

  final booted = catPanelUri(sourcePort());
  if (booted == null) {
    return const CatPanelTarget(
      null,
      reason: '猫源已启动，但没有返回可用的配置网页地址。',
    );
  }
  return CatPanelTarget(booted);
}

/// Bridges edits made in the source's own config panel back into the app.
///
/// Opening the panel hands control to the system browser, where the user can
/// import/enable sites or scan a netdisk QR code. Flutter does not get a
/// "browser closed" event, so [panelOpened] is set on launch and consumed on
/// the next app resume: [syncIfNeeded] then asks the running source for its
/// own site list (and any other runtime state) so the app's search/home chips
/// match what the user just configured.
class CatPanelSync {
  static String? pendingSourceId;

  /// Reason the last sync did not complete, surfaced to the UI so a
  /// password-protected panel (401) is not mistaken for "nothing changed".
  static String? lastError;

  /// Called when the panel itself reports a change (repository import via
  /// [CatPanelProxy] or the in-app WebView closing), so the app syncs right
  /// away instead of waiting for the next [AppLifecycleState.resumed].
  static VoidCallback? onPanelChanged;

  static void markOpened(String? sourceId) => pendingSourceId = sourceId;

  static Future<int> syncIfNeeded(AppStore store) async {
    final id = pendingSourceId;
    if (id == null) return 0;
    final matches = [for (final source in store.sources) if (source.id == id) source];
    if (matches.isEmpty || store.spiderAddressOf(matches.first) == null) {
      // The source no longer exists or is not panel-capable: retrying on every
      // resume would never succeed, so drop the flag.
      if (pendingSourceId == id) pendingSourceId = null;
      lastError = null;
      return 0;
    }
    try {
      final count = await store.syncCatPanelSites(matches.first);
      if (count == null) {
        // Runtime/list unavailable right now (panel password 401, not loaded,
        // route absent, ...): keep pending so the next resume retries instead
        // of silently losing the edits made in the panel.
        final reason = store.spider?.lastError;
        lastError = (reason != null && reason.isNotEmpty)
            ? reason
            : '猫源站点列表同步失败，请检查配置网页是否需要登录';
        return 0;
      }
      if (pendingSourceId == id) pendingSourceId = null;
      lastError = null;
      return count;
    } on Object {
      // A sync failure (or even a store/spider exception) must never escape
      // into the lifecycle callback; keep pending for the next resume.
      lastError = '猫源站点列表同步失败，请稍后重试';
      return 0;
    }
  }
}
