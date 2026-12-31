import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/cat_panel.dart';
import '../services/cat_panel_proxy.dart';
import '../services/store.dart';
import '../services/system_browser.dart';
import 'widgets/notice_dialog.dart' show showLcbNoticeDialog;

/// How the panel URL is handed to the OS. Injected in tests so none of them
/// spawn a real browser process.
typedef CatPanelLauncher = Future<bool> Function(Uri uri);

/// Opens the panel inside the app (the original's mobile「在应用里打开」).
typedef CatPanelInAppOpener =
    Future<void> Function(BuildContext context, Uri uri);

/// Opens a source's own panel from any surface (settings picker, playback
/// failure, config QR sheet, panel-originated `openInternalWebview`). Kept in
/// one place so every path shares the proxy, the sync marker and the same
/// honest no-source behaviour instead of one of them opening a blank page.
///
/// Desktop opens the loopback panel in the system browser; mobile can ask for
/// the in-app WebView via [preferInApp]. [source] lets the settings picker open
/// a source other than the active one; omitted means the current source.
Future<void> openCatPanel(
  BuildContext context, {
  required AppStore store,
  SourceInfo? source,
  CatPanelLauncher? launcher,
  bool preferInApp = false,
  CatPanelInAppOpener? inAppOpener,
  Future<Uri?> Function(int port)? proxyStarter,
}) async {
  final spider = store.spider;
  final picked = source ?? store.currentSource;
  final target = await resolveCatPanelTarget(
    sourcePort: () => spider?.sourcePort,
    loadedId: () => spider?.loadedId,
    sourceId: picked?.id,
    subscriptionUrl: picked == null ? null : store.spiderAddressOf(picked),
    ensureLoaded: (id, url) async {
      if (spider == null) return false;
      return spider.ensureLoaded(id: id, md5Url: url);
    },
    failureMessage: () =>
        spider == null ? '没有可用的猫源运行环境，无法打开配置网页。' : spider.lastError,
  );
  final proxied = proxyStarter == null
      ? await _withProxyStarter(
          target,
          spider?.sourcePort,
          (port) => CatPanelProxy.instance.start(
            port,
            session: store.catPanelSession,
          ),
        )
      : await _withProxyStarter(target, spider?.sourcePort, proxyStarter);
  if (!context.mounted) return;
  store.catPanelSession.markOpened(picked?.id);
  await presentCatPanelTarget(
    context,
    target: proxied,
    launcher: launcher ?? openInSystemBrowser,
    preferInApp: preferInApp,
    inAppOpener: inAppOpener,
  );
}

/// Routes the panel through the local reverse proxy so 「源仓库」 can fall back
/// to the app's GitHub mirrors when the 猫源 runtime's bare axios call to
/// raw.githubusercontent.com times out. If the proxy cannot bind, the original
/// loopback panel URL is still used.
Future<CatPanelTarget> _withProxyStarter(
  CatPanelTarget target,
  int? sourcePort,
  Future<Uri?> Function(int port) starter,
) async {
  final uri = target.uri;
  if (uri == null || sourcePort == null) return target;
  final proxyUri = await starter(sourcePort);
  if (proxyUri == null) return target;
  return CatPanelTarget(proxyUri, reason: target.reason);
}


/// Shared presentation so tests can inject a launcher that records the URL
/// instead of spawning a real browser, and so every surface gets the same
/// honest "no panel" / "open it yourself" wording.
Future<void> presentCatPanelTarget(
  BuildContext context, {
  required CatPanelTarget target,
  required CatPanelLauncher launcher,
  bool preferInApp = false,
  CatPanelInAppOpener? inAppOpener,
}) async {
  if (!context.mounted) return;
  final uri = target.uri;
  if (uri == null) {
    await showLcbNoticeDialog(
      context: context,
      title: '猫源配置网页',
      message: target.reason ?? '当前没有可打开的配置网页。',
    );
    return;
  }
  if (preferInApp && inAppOpener != null) {
    await inAppOpener(context, uri);
    return;
  }
  final launched = await launcher(uri);
  if (launched || !context.mounted) return;
  await showLcbNoticeDialog(
    context: context,
    title: '猫源配置网页',
    message: '无法打开系统浏览器，请手动访问 $uri 登录网盘后重试。',
  );
}
