/// 手机端猫源「配置」二维码卡片与三方式打开抽屉（对齐原版 1.1.9 手机端）。
///
/// 原版手机端不是「系统浏览器 + 127.0.0.1」：首页摆出指向局域网地址的二维码
/// 卡片（含「通用配置」「弹幕服务」两张功能卡），点开后弹出三方式抽屉——
/// 「在应用里打开 / 用浏览器打开 / 复制地址」，其中应用内打开用的是内嵌 WebView。
/// 这里把这条链路集中在一个文件里，供首页配置和播放失败弹窗共用。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme.dart';
import '../../services/cat_panel.dart';
import '../../services/cat_panel_session.dart' show CatPanelSession;
import '../../services/store.dart';
import '../../services/system_browser.dart' show openInSystemBrowser;
import '../cat_panel_launcher.dart' show openCatPanel, resolveCatPanel;
import 'lcb_dialog_shell.dart';

/// 手机端「配置」卡片点击后弹的三方式抽屉。
///
/// [loopbackUri] 是应用内/本机浏览器实际访问的地址（经代理的 loopback）；
/// 二维码与「复制地址」用 [lanUri]（同一 Wi-Fi 下的局域网地址）。
Future<void> showCatPanelOpenSheet(
  BuildContext context, {
  required AppStore store,
  required Uri loopbackUri,
  String title = '猫源配置网页',
  Future<Uri?> Function(Uri?)? lanResolver,
  Future<bool> Function(Uri)? browserLauncher,
  Future<void> Function(BuildContext, Uri)? inAppOpener,
}) async {
  final lan = await (lanResolver ?? catPanelLanUri)(loopbackUri);
  final qrTarget = lan ?? loopbackUri;
  if (!context.mounted) return;
  final session = store.catPanelSession;
  final authHint = session.panelLoginRequired
      ? '配置面板需要登录：请在弹出的页面输入面板密码（本应用不保存密码）。'
      : session.panelAuthEnabled == true
      ? '该面板已开启访问密码，打开后需先输入面板密码（本应用不保存密码）。'
      : null;

  final chosen = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: LcbColors.dialogSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(LcbRadius.sheet),
      ),
    ),
    builder: (_) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: LcbColors.dialogField,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                title,
                style: TextStyle(
                  fontSize: LcbType.section,
                  fontWeight: FontWeight.w600,
                  color: LcbColors.dialogTitle,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                loopbackUri.toString(),
                style: TextStyle(
                  fontSize: LcbType.body,
                  color: LcbColors.dialogQuiet,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                qrTarget.host == '127.0.0.1' || qrTarget.host == 'localhost'
                    ? '未检测到局域网地址，仅本机可打开（配置网盘账号、Cookie 等）'
                    : '同一 Wi-Fi 下的电脑、手机扫码也能打开（配置网盘账号、Cookie 等）',
                style: TextStyle(
                  fontSize: LcbType.label,
                  height: 1.5,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            ),
            if (authHint != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
                child: Text(
                  authHint,
                  style: TextStyle(
                    fontSize: LcbType.label,
                    height: 1.5,
                    color: LcbColors.settingsQuiet,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(6),
                child: QrImageView(
                  data: qrTarget.toString(),
                  size: 116,
                  eyeStyle: const QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: Colors.black,
                  ),
                  dataModuleStyle: const QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: Text(
                qrTarget.toString(),
                style: TextStyle(
                  fontSize: LcbType.label,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                children: [
                  LcbDialogButton(
                    label: '在应用里打开',
                    height: 44,
                    onPressed: () => Navigator.of(context).pop('in-app'),
                  ),
                  const SizedBox(height: 6),
                  LcbDialogButton(
                    label: '用浏览器打开',
                    height: 44,
                    onPressed: () => Navigator.of(context).pop('browser'),
                  ),
                  const SizedBox(height: 6),
                  LcbDialogButton(
                    label: '复制地址',
                    height: 44,
                    fill: LcbColors.dialogField,
                    foreground: LcbColors.primaryDim,
                    onPressed: () => Navigator.of(context).pop('copy'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
      ),
    ),
  );
  if (chosen == null || !context.mounted) return;
  switch (chosen) {
    case 'in-app':
      if (inAppOpener != null) {
        await inAppOpener(context, loopbackUri);
      } else {
        await openCatPanel(
          context,
          store: store,
          preferInApp: true,
          inAppOpener: (context, uri) => openCatPanelInApp(
            context,
            uri,
            session: store.catPanelSession,
          ),
        );
      }
    case 'browser':
      await openCatPanel(
        context,
        store: store,
        launcher: browserLauncher ?? openInSystemBrowser,
      );
    case 'copy':
      await Clipboard.setData(ClipboardData(text: qrTarget.toString()));
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showSnackBar(const SnackBar(content: Text('配置地址已复制')));
      }
  }
}

/// 应用内 WebView 页面（原版手机端「在应用里打开」）。
Future<void> openCatPanelInApp(
  BuildContext context,
  Uri uri, {
  CatPanelSession? session,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => CatPanelWebViewPage(uri: uri, session: session),
    ),
  );
}

class CatPanelWebViewPage extends StatefulWidget {
  const CatPanelWebViewPage({super.key, required this.uri, this.session});

  final Uri uri;

  /// 关闭后通知所属会话立即同步站点；独立页面测试可为空。
  final CatPanelSession? session;

  @override
  State<CatPanelWebViewPage> createState() => _CatPanelWebViewPageState();
}

class _CatPanelWebViewPageState extends State<CatPanelWebViewPage> {
  InAppWebViewController? _controller;
  bool _canGoBack = false;

  @override
  void dispose() {
    // 应用内 WebView 的打开/关闭不会触发 AppLifecycleState.resumed；
    // 面板里点过「保存」或调整过站点开关后，返回即同步到 App。
    widget.session?.notifyPanelChanged();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_canGoBack,
    onPopInvokedWithResult: (didPop, _) async {
      if (didPop) return;
      final controller = _controller;
      if (controller != null && await controller.canGoBack()) {
        controller.goBack();
        return;
      }
      if (mounted && context.mounted) Navigator.of(context).pop();
    },
    child: Scaffold(
      appBar: AppBar(
        title: const Text('猫源配置网页'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        actions: [
          if (_canGoBack)
            IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => unawaited(_controller?.goBack()),
            ),
        ],
      ),
      body: InAppWebView(
        initialUrlRequest: URLRequest(url: WebUri(widget.uri.toString())),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          domStorageEnabled: true,
          mediaPlaybackRequiresUserGesture: false,
          // 面板需要访问本机 /website，允许混合内容以免二维码/静态脚本被拦。
          mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
        ),
        onWebViewCreated: (controller) => _controller = controller,
        onUpdateVisitedHistory: (_, __, ___) async {
          if (!mounted) return;
          final canBack = await _controller?.canGoBack() ?? false;
          if (canBack != _canGoBack) setState(() => _canGoBack = canBack);
        },
      ),
    ),
  );
}

/// 手机端首页的猫源「配置」二维码卡片。
///
/// 只在当前源是可打开配置网页的猫源时显示；地址走局域网，供同 Wi-Fi 设备扫码。
class CatPanelQrCard extends StatefulWidget {
  const CatPanelQrCard({
    super.key,
    required this.store,
    this.lanResolver,
    this.proxyStarter,
  });

  final AppStore store;
  final Future<Uri?> Function(Uri?)? lanResolver;

  /// Test seam for the local proxy; production uses [CatPanelProxy.instance].
  final Future<Uri?> Function(int port)? proxyStarter;

  @override
  State<CatPanelQrCard> createState() => _CatPanelQrCardState();
}

class _CatPanelQrCardState extends State<CatPanelQrCard> {
  static const _danmuPath = '/website/danmu/setting';

  Uri? _loopback;
  String? _resolvedSourceId;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChanged);
    _refresh();
  }

  @override
  void didUpdateWidget(CatPanelQrCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.store, widget.store)) {
      oldWidget.store.removeListener(_onStoreChanged);
      widget.store.addListener(_onStoreChanged);
      _refresh();
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    super.dispose();
  }

  /// 首页首帧时猫源可能还没启动完成：只挂一次组件的话地址会一直为空。
  /// store 异步就绪后（或切换了猫源）自动重试解析。
  void _onStoreChanged() {
    final source = widget.store.currentSource;
    if (_resolving) return;
    if (source?.id != _resolvedSourceId ||
        (_loopback == null &&
            source != null &&
            widget.store.spiderAddressOf(source) != null)) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    if (_resolving) return;
    _resolving = true;
    final source = widget.store.currentSource;
    _resolvedSourceId = source?.id;
    Uri? resolved;
    try {
      // 走与「打开配置网页」相同的解析 + 代理入口：二维码里的局域网地址
      // 指向代理端口（猫源运行时本身只监听 127.0.0.1，直连 LAN 打不开）。
      final uri = await resolveCatPanel(
        widget.store,
        source: source,
        proxyStarter: widget.proxyStarter,
      );
      resolved = uri.uri;
    } finally {
      _resolving = false;
    }
    if (!mounted) return;
    setState(() {
      _loopback = resolved;
    });
    if (widget.store.currentSource?.id != _resolvedSourceId) {
      _onStoreChanged();
    }
  }

  Future<void> _open(String title, Uri loopback, Uri? lan) async {
    final resolved =
        lan ?? await (widget.lanResolver ?? catPanelLanUri)(loopback);
    if (!mounted) return;
    await showCatPanelOpenSheet(
      context,
      store: widget.store,
      loopbackUri: loopback,
      title: title,
      lanResolver: (_) async => resolved,
    );
  }

  @override
  Widget build(BuildContext context) {
    final loopback = _loopback;
    if (loopback == null) return const SizedBox.shrink();
    return FutureBuilder<Uri?>(
      future: (widget.lanResolver ?? catPanelLanUri)(loopback),
      builder: (context, snapshot) {
        final lan = snapshot.data ?? loopback;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _QrTile(
              key: const ValueKey('cat-panel-main-qr'),
              label: '配置',
              address: lan.toString(),
              onTap: () => unawaited(_open('猫源配置网页', loopback, lan)),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _QrTile(
                    key: const ValueKey('cat-panel-general-qr'),
                    label: '通用配置',
                    address: lan.toString(),
                    compact: true,
                    onTap: () => unawaited(_open('通用配置', loopback, lan)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _QrTile(
                    key: const ValueKey('cat-panel-danmu-qr'),
                    label: '弹幕服务',
                    address: lan.replace(path: _danmuPath).toString(),
                    compact: true,
                    onTap: () => unawaited(
                      _open(
                        '弹幕服务',
                        loopback.replace(path: _danmuPath),
                        lan.replace(path: _danmuPath),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _QrTile extends StatelessWidget {
  const _QrTile({
    super.key,
    required this.label,
    required this.address,
    required this.onTap,
    this.compact = false,
  });

  final String label;
  final String address;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) => Material(
    color: LcbColors.card,
    borderRadius: BorderRadius.circular(LcbRadius.card),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(LcbRadius.card),
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: compact ? LcbType.body : LcbType.section,
                    fontWeight: FontWeight.w600,
                    color: LcbColors.text,
                  ),
                ),
                const Spacer(),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: LcbColors.textTertiary,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(6),
                child: QrImageView(data: address, size: compact ? 96 : 150),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              address,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.label,
                color: LcbColors.settingsQuiet,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
