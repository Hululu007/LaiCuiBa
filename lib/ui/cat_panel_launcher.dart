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

/// Opens a source's own panel from any surface (settings picker, playback
/// failure). Kept in one place so both paths share the same honest no-source
/// behaviour instead of one of them opening a blank page.
///
/// The original opens this address in the **system browser** (verified on the
/// BieCuiLe desktop app), not an embedded WebView: the panel is an ordinary
/// loopback page and the browser owns the login/Cookie state. On Windows the
/// shell call lives in [openInSystemBrowser] so no Pigeon channel is involved.
///
/// [source] lets the settings picker open a source other than the active one;
/// omitted means the current source (the playback failure case).
Future<void> openCatPanel(
  BuildContext context, {
  required AppStore store,
  SourceInfo? source,
  CatPanelLauncher? launcher,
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
    failureMessage: () => spider == null
        ? '没有可用的猫源运行环境，无法打开配置网页。'
        : spider.lastError,
  );
  final proxied = await _throughProxy(target, spider?.sourcePort);
  if (!context.mounted) return;
  CatPanelSync.markOpened(picked?.id);
  await presentCatPanelTarget(
    context,
    target: proxied,
    launcher: launcher ?? openInSystemBrowser,
  );
}

/// Routes the panel through the local reverse proxy so 「源仓库」 can fall back
/// to the app's GitHub mirrors when the 猫源 runtime's bare axios call to
/// raw.githubusercontent.com times out. If the proxy cannot bind, the original
/// loopback panel URL is still used.
Future<CatPanelTarget> _throughProxy(
  CatPanelTarget target,
  int? sourcePort,
) async {
  final uri = target.uri;
  if (uri == null || sourcePort == null) return target;
  final proxyUri = await CatPanelProxy.instance.start(sourcePort);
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
  final launched = await launcher(uri);
  if (launched || !context.mounted) return;
  await showLcbNoticeDialog(
    context: context,
    title: '猫源配置网页',
    message: '无法打开系统浏览器，请手动访问 $uri 登录网盘后重试。',
  );
}
