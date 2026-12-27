/// 1.1.9「TV友好功能」的局域网配对弹框：
/// 接收配置 / 发送到其他设备 / 扫码输入 / 扫码控制 / 网页端。
///
/// 复用 [LcbDialogShell]、[LcbDialogButton]、[LcbChoiceDialog] 同一套 1.1.9
/// 弹框样式：圆角分组底、48.5 行高与缩进分隔线、#EFEFF2 输入框、整条紫色主按钮。
/// 电视端起一个仅局域网可达的 HTTP 服务并显示二维码，手机/电脑扫码后打开页面
/// 即可发送配置、打字、操作画面或浏览收藏播放；关闭弹框即停服。
library;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/platform_info.dart' show lcbHasCameraScanner;
import '../../core/theme.dart';
import '../../services/backup.dart' show LcbBackup;
import '../../services/store.dart';
import '../../services/tv_lan_host.dart' show TvLanHost;
import '../../services/tv_lan_pairing.dart';
import '../../services/tv_mirror.dart' show TvLanBridge;
import 'input_dialog.dart' show showLcbInputDialog;
import 'lcb_dialog_shell.dart' show LcbDialogButton, LcbDialogShell;
import 'qr_scanner_page.dart' show LcbQrScanConfig, showLcbQrScanner;
import 'remote_dialog_scope.dart' show showRemoteDialog;
import 'remote_focusable.dart' show ClickGestureDetector;

const Map<String, String> tvLanCategoryLabels = {
  'sources': '资源',
  'danmaku': '弹幕源',
  'trakt': 'Trakt 追更',
  'favorites': '收藏',
  'history': '观看历史',
  'pages': '组件',
  'settings': '外观与播放设置',
};

const Map<String, String> _tvSendCategorySubtitles = {
  'sources': 'Emby 服务器与 TVBox 影视源',
  'danmaku': '弹幕服务器地址',
  'trakt': 'Trakt 登录状态，追更列表跟着账号走',
  'favorites': '收藏夹与收藏的影视',
  'history': '播放记录与进度',
  'pages': '组件仓库与自定义首页页面',
  'settings': '主题、强调色、弹幕样式等',
};

const String _tvReceiveHeading = '用手机扫码同步';
const String _tvReceiveDescription =
    '在手机上打开本应用，进入 设置 › 同步配置 › 发送到其他设备，扫描这个二维码。'
    '两台设备需要连在同一个局域网。';
const String _tvSendNote =
    '只会在对方设备上新增它没有的内容，不会删除或覆盖已有的资源。'
    '网盘凭据和 Emby 密码会在局域网内以明文传输，请只在信任的网络里使用。';
const String _tvScanHint =
    '在另一台设备（比如电视）上打开 设置 › 同步配置 › 接收配置，'
    '然后用这里扫它显示的二维码。';

Future<void> showTvReceiveDialog({
  required BuildContext context,
  required AppStore store,
  required TvLanMode mode,
  TvLanPairingServer? server,
  bool persistent = false,
}) =>
    showRemoteDialog<void>(
      context: context,
      // 接收配置扫一次码就会停服换 token，误点空白处关闭会让二维码直接失效，
      // 必须点右上角关闭钮或底部按钮退出。
      barrierDismissible: false,
      builder: (_) => _TvReceiveDialog(
        store: store,
        mode: mode,
        server: server,
        persistent: persistent,
      ),
    );

Future<void> showTvWebDialog({
  required BuildContext context,
  required AppStore store,
  TvLanPairingServer? server,
}) =>
    showTvReceiveDialog(
      context: context,
      store: store,
      mode: TvLanMode.web,
      server: server,
      persistent: true,
    );

typedef TvLanSendConfig = Future<void> Function(
  Uri pairingUri,
  Map<String, dynamic> bundle,
  Set<String> categories,
);

/// 「发送到其他设备」入口：手机端先进入原版「扫描同步码」页，扫到电视
/// 「接收配置」的二维码后直接进入「选择要同步的内容」；电脑端没有相机扫码，
/// 退回粘贴配对地址弹框。两段流程与电视端接收二维码形成闭环。
Future<void> showTvSendFlow({
  required BuildContext context,
  required AppStore store,
  TvLanSendConfig? sender,
}) async {
  if (!lcbHasCameraScanner) {
    await showTvSendDialog(context: context, store: store, sender: sender);
    return;
  }
  final result = await showLcbQrScanner(
    context,
    config: const LcbQrScanConfig(
      title: '扫描同步码',
      invalidNotice: '这不是「接收配置」的二维码，请对准电视上的接收配置二维码',
      hint: _tvScanHint,
      expectedMode: 'receive',
    ),
  );
  if (!context.mounted || result == null) return;
  String? raw = result.text?.trim();
  if (result.manual) {
    final entered = await showLcbInputDialog(
      context: context,
      title: '输入电视地址',
      hint: '粘贴电视「接收配置」二维码里的配对地址',
      current: '',
      presets: const [],
      confirmLabel: '连接',
    );
    if (!context.mounted || entered == null || entered.trim().isEmpty) return;
    raw = entered.trim();
  }
  if (raw == null || raw.isEmpty) return;
  final uri = TvLanClient.parsePairingUri(raw);
  if (uri == null) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('请粘贴电视端二维码里的配对地址')),
    );
    return;
  }
  await showTvSendDialog(
    context: context,
    store: store,
    sender: sender,
    initialUri: uri,
  );
}

Future<void> showTvSendDialog({
  required BuildContext context,
  required AppStore store,
  TvLanSendConfig? sender,
  Uri? initialUri,
}) =>
    showRemoteDialog<void>(
      context: context,
      builder: (_) => _TvSendDialog(
        store: store,
        sender: sender,
        initialUri: initialUri,
      ),
    );

class _TvReceiveDialog extends StatefulWidget {
  const _TvReceiveDialog({
    required this.store,
    required this.mode,
    this.server,
    this.persistent = false,
  });

  final AppStore store;
  final TvLanMode mode;
  final TvLanPairingServer? server;

  /// 扫码控制 / 网页端服务由 [TvLanHost] 常驻持有，关闭弹框不停止服务。
  final bool persistent;

  @override
  State<_TvReceiveDialog> createState() => _TvReceiveDialogState();
}

class _TvReceiveDialogState extends State<_TvReceiveDialog> {
  TvLanPairingServer? _server;
  Uri? _uri;

  /// 空值表示还没有收到事件，按模式展示默认状态文案（见 [_defaultStatus]）。
  String? _status;
  final List<String> _receivedText = [];
  String? _error;

  bool get _isReceive => widget.mode == TvLanMode.receive;

  String _defaultStatus(String? host) => switch (widget.mode) {
    TvLanMode.control => '服务已在后台运行，关闭弹框仍可继续控制',
    TvLanMode.web => '服务已在后台运行，关闭弹框仍可浏览收藏',
    TvLanMode.input => '等待其他设备发送…',
    TvLanMode.receive => host == null || host.isEmpty
        ? '正在启动局域网服务…'
        : '本机地址 $host，等待连接…',
  };

  /// control / web 模式需要 Shell 注册的抓帧、动作与播放能力；
  /// 同时把收到操作的结果反馈在弹框状态行上。
  void _decorateHostServer(TvLanPairingServer server) {
    final onAction = server.onAction;
    server.onAction = (action) {
      onAction?.call(action);
      if (!mounted) return;
      setState(() {
        _error = null;
        _status = '已收到手机操作';
      });
    };
    final onPlay = server.onPlay;
    server.onPlay = (key, episodeIndex) {
      onPlay?.call(key, episodeIndex);
      if (!mounted) return;
      setState(() {
        _error = null;
        _status = '已开始在电视上播放';
      });
    };
  }

  @override
  void initState() {
    super.initState();
    if (widget.persistent) {
      _startHost();
    } else {
      _server = widget.server ?? TvLanBridge.createServer();
      _server!.onConfig = _onConfig;
      _server!.onInput = _onInput;
      _start();
    }
  }

  Future<void> _startHost() async {
    try {
      final active = TvLanHost.instance;
      // 若当前模式已在运行，直接复用；否则装饰新服务以回传操作反馈。
      final decorate =
          widget.server != null || !active.isRunning(widget.mode);
      final uri = await active.start(
        widget.mode,
        server: widget.server,
      );
      if (decorate && active.server != null) {
        _decorateHostServer(active.server!);
      }
      if (!mounted) return;
      setState(() => _uri = uri);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = '无法启动局域网服务：$e');
    }
  }

  Future<void> _start() async {
    final server = _server;
    if (server == null) return;
    try {
      final uri = await server.start(mode: widget.mode);
      if (!mounted) return;
      setState(() => _uri = uri);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = '无法启动局域网服务：$e');
    }
  }

  Future<void> _onConfig(
    Set<String> categories,
    Map<String, dynamic> bundle,
  ) async {
    try {
      await LcbBackup.applySelectedCategories(
        widget.store,
        bundle,
        categories,
      );
      if (!mounted) return;
      setState(() {
        _error = null;
        _status = '已同步 ${categories.length} 项内容：'
            '${categories.map((c) => tvLanCategoryLabels[c] ?? c).join('、')}';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _error = '接收配置失败：$e');
    }
  }

  void _onInput(String text) {
    if (!mounted) return;
    setState(() {
      _error = null;
      _status = '已收到手机发来的文字';
      _receivedText.insert(0, text);
    });
  }

  @override
  void dispose() {
    // 常驻模式的服务由 TvLanHost 持有，关闭弹框不停止。
    if (!widget.persistent) unawaited(_server?.stop());
    super.dispose();
  }

  Future<void> _copyUrl() async {
    final uri = _uri;
    if (uri == null) return;
    await Clipboard.setData(ClipboardData(text: TvLanClient.pairingLink(uri)));
    if (!mounted) return;
    setState(() => _status = '已复制配对地址');
  }

  @override
  Widget build(BuildContext context) {
    final title = switch (widget.mode) {
      TvLanMode.input => '扫码输入',
      TvLanMode.control => '扫码控制',
      TvLanMode.web => '网页端',
      TvLanMode.receive => '接收配置',
    };
    return ListenableBuilder(
      listenable: TvLanHost.instance,
      builder: (context, _) {
        final host = TvLanHost.instance;
        final running = !widget.persistent || host.isRunning(widget.mode);
        final uri = widget.persistent ? host.uri : _uri;
        final url = running && uri != null
            ? TvLanClient.pairingLink(uri)
            : '';
        if (_isReceive) {
          return LcbDialogShell(
            title: title,
            width: 558,
            bottomPadding: 24,
            closeKey: const Key('tv_receive_close'),
            child: _buildReceiveBody(url, running, uri?.host),
          );
        }
        return LcbDialogShell(
          title: title,
          width: 558,
          bottomPadding: 20,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: LcbDialogShell.titleGap),
              if (url.isNotEmpty) ...[
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: LcbColors.dialogGroup,
                    borderRadius: BorderRadius.circular(LcbRadius.sheet),
                  ),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(LcbRadius.card),
                          ),
                          child: QrImageView(
                            data: url,
                            size: 180,
                            version: QrVersions.auto,
                            backgroundColor: Colors.white,
                          ),
                        ),
                      ),
                      Divider(
                        height: 1,
                        indent: 16,
                        endIndent: 16,
                        color: LcbColors.dialogDivider,
                      ),
                      SizedBox(
                        height: 48,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              Expanded(
                                child: SelectableText(
                                  url,
                                  key: const Key('tv_pairing_url'),
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: LcbType.caption,
                                    color: LcbColors.dialogQuiet,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              ClickGestureDetector(
                                onTap: _copyUrl,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: Icon(
                                    CupertinoIcons.doc_on_doc,
                                    size: 17,
                                    color: LcbColors.primaryDim,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: LcbColors.dialogGroup,
                  borderRadius: BorderRadius.circular(LcbRadius.sheet),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      _error != null
                          ? CupertinoIcons.exclamationmark_circle
                          : CupertinoIcons.info_circle,
                      size: 18,
                      color: _error != null
                          ? LcbColors.sysRed
                          : LcbColors.primaryDim,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _error ??
                            (running
                                ? (_status ?? _defaultStatus(uri?.host))
                                : '服务已停止'),
                        key: const Key('tv_pairing_status'),
                        style: TextStyle(
                          fontSize: LcbType.bodyLarge,
                          color: _error != null
                              ? LcbColors.sysRed
                              : LcbColors.dialogTitle,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_receivedText.isNotEmpty) ...[
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _receivedText.length,
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      indent: 16,
                      endIndent: 16,
                      color: LcbColors.dialogDivider,
                    ),
                    itemBuilder: (context, i) => SizedBox(
                      height: 48,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _receivedText[i],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: LcbType.title,
                                  color: LcbColors.dialogTitle,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            ClickGestureDetector(
                              onTap: () async {
                                await Clipboard.setData(
                                  ClipboardData(text: _receivedText[i]),
                                );
                                if (!mounted) return;
                                setState(() => _status = '已复制文字');
                              },
                              child: Text(
                                '复制',
                                style: TextStyle(
                                  fontSize: LcbType.bodyLarge,
                                  color: LcbColors.primaryDim,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              LcbDialogButton(
                label: widget.persistent ? '关闭（后台继续）' : '关闭',
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 原版移动端「接收配置」内容：白底二维码卡 + 居中标题 + 说明 + 状态行。
  /// 弹框外壳沿用我们自己的 [LcbDialogShell]（标题 + 右上关闭圆钮），
  /// 不带底部按钮、地址行与信息分组。
  Widget _buildReceiveBody(String url, bool running, String? host) {
    final waiting = _error == null && _status == null && running;
    final statusText =
        _error ??
        (_status ??
            (!running
                ? '服务已停止'
                : _defaultStatus(host)));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: LcbDialogShell.titleGap),
        Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Container(
              key: const Key('tv_receive_qr_card'),
              width: 252,
              height: 252,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 18,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: url.isEmpty
                  ? Icon(
                      CupertinoIcons.antenna_radiowaves_left_right,
                      size: 44,
                      color: LcbColors.sidebarLabel,
                    )
                  : QrImageView(
                      key: const Key('tv_receive_qr'),
                      data: url,
                      size: 220,
                      version: QrVersions.auto,
                      backgroundColor: Colors.white,
                    ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          _tvReceiveHeading,
          key: const Key('tv_receive_heading'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            height: 1.2,
            color: LcbColors.dialogTitle,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _tvReceiveDescription,
          key: const Key('tv_receive_description'),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: LcbType.title,
            height: 1.4,
            color: LcbColors.sysGray,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (waiting) ...[
              const CupertinoActivityIndicator(radius: 8),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                statusText,
                key: const Key('tv_pairing_status'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  color: _error != null ? LcbColors.sysRed : LcbColors.chevron,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _TvSendDialog extends StatefulWidget {
  const _TvSendDialog({
    required this.store,
    this.sender,
    this.initialUri,
  });

  final AppStore store;
  final TvLanSendConfig? sender;

  /// 扫到 / 解析好电视配对地址后，直接进入「选择要同步的内容」。
  final Uri? initialUri;

  @override
  State<_TvSendDialog> createState() => _TvSendDialogState();
}

class _TvSendDialogState extends State<_TvSendDialog> {
  final _controller = TextEditingController();
  Uri? _targetUri;

  /// 原版「选择要同步的内容」默认打开：资源、弹幕源、Trakt 追更、组件；
  /// 收藏、观看历史、外观与播放设置默认关闭。
  final _selected = <String>{'sources', 'danmaku', 'trakt', 'pages'};
  bool _sending = false;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _targetUri = widget.initialUri;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    final uri = TvLanClient.parsePairingUri(_controller.text);
    if (uri == null) {
      setState(() => _error = '请粘贴电视端二维码里的配对地址');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _targetUri = uri;
      _error = null;
      _status = null;
    });
  }

  Future<void> _send() async {
    final uri = _targetUri;
    if (uri == null) return;
    if (_selected.isEmpty) {
      setState(() => _error = '请至少选择一项内容');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
      _status = null;
    });
    try {
      final bundle = LcbBackup.buildBundle(
        widget.store,
        categories: _selected,
      );
      final send = widget.sender ?? TvLanClient.sendConfig;
      await send(uri, bundle, _selected);
      if (!mounted) return;
      setState(() => _status = '已发送 ${_selected.length} 项内容到电视');
    } on TvLanException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _categorySubtitle(String key) {
    final base = _tvSendCategorySubtitles[key] ?? '';
    if (key == 'settings') return '$base · 当前设置';
    final count = LcbBackup.items(widget.store, key).length;
    return '$base · $count 项';
  }

  @override
  Widget build(BuildContext context) {
    final target = _targetUri;
    final keys = LcbBackup.categoryKeys.toList();
    if (target == null) {
      return LcbDialogShell(
        title: '发送到其他设备',
        width: 558,
        bottomPadding: 20,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: LcbDialogShell.titleGap),
            Text(
              '扫描电视上「接收配置」显示的二维码，把地址粘贴到这里，'
              '再选择要同步的内容。两台设备需在同一局域网。',
              style: TextStyle(
                fontSize: LcbType.caption,
                color: LcbColors.sysGray,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 12),
            // 与 LcbInputDialog 完全同款的输入框：48 高、dialogField 底、圆角 card。
            Container(
              height: 48,
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: LcbColors.dialogField,
                borderRadius: BorderRadius.circular(LcbRadius.card),
              ),
              child: TextField(
                key: const Key('tv_send_url'),
                controller: _controller,
                maxLines: 1,
                decoration: InputDecoration(
                  hintText: 'laicuiba-sync:http://192.168.x.x:xxxx/sync?token=...',
                  hintStyle: TextStyle(
                    fontSize: LcbType.title,
                    color: LcbColors.sidebarLabel,
                  ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                style: TextStyle(
                  fontSize: LcbType.title,
                  color: LcbColors.dialogTitle,
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const Key('tv_send_status'),
                style: TextStyle(
                  fontSize: LcbType.caption,
                  color: LcbColors.sysRed,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 20),
            LcbDialogButton(
              key: const Key('tv_send_next'),
              label: '下一步',
              onPressed: _next,
            ),
          ],
        ),
      );
    }

    return LcbDialogShell(
      title: '选择要同步的内容',
      width: 558,
      bottomPadding: 20,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '发送到 ${target.host}',
              key: const Key('tv_send_target'),
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                color: LcbColors.sysGray,
              ),
            ),
          ),
          const SizedBox(height: 12),
          // 原版「选择要同步的内容」：大圆角分组卡、7 个带说明与开关的同步项，
          // 行高 65、分隔线从卡片左侧缩进 62，与 1.1.9 移动端截图一致。
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: LcbColors.dialogGroup,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < keys.length; i++) ...[
                  _TvSendCategoryRow(
                    key: Key('tv_send_category:${keys[i]}'),
                    title: tvLanCategoryLabels[keys[i]] ?? keys[i],
                    subtitle: _categorySubtitle(keys[i]),
                    selected: _selected.contains(keys[i]),
                    onTap: () => setState(() {
                      final key = keys[i];
                      if (_selected.contains(key)) {
                        _selected.remove(key);
                      } else {
                        _selected.add(key);
                      }
                    }),
                  ),
                  if (i != keys.length - 1)
                    Divider(
                      height: 1,
                      indent: 62,
                      endIndent: 16,
                      color: LcbColors.dialogDivider,
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              _tvSendNote,
              key: const Key('tv_send_note'),
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                height: 1.35,
                color: LcbColors.sysGray,
              ),
            ),
          ),
          if (_status != null || _error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error ?? _status!,
              key: const Key('tv_send_status'),
              style: TextStyle(
                fontSize: LcbType.caption,
                color: _error != null ? LcbColors.sysRed : LcbColors.sysGreen,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 18),
          LcbDialogButton(
            key: const Key('tv_send_submit'),
            label: _sending ? '发送中…' : '发送',
            height: 48,
            radius: 16,
            fontSize: 17,
            onPressed: _sending ? null : _send,
          ),
        ],
      ),
    );
  }
}

/// 「选择要同步的内容」一行：标题 16 粗体 + 灰色说明（含条目数）+ 右侧开关。
/// 整行可点，键盘/遥控焦点描边与其它弹框选项行一致。
class _TvSendCategoryRow extends StatefulWidget {
  const _TvSendCategoryRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TvSendCategoryRow> createState() => _TvSendCategoryRowState();
}

class _TvSendCategoryRowState extends State<_TvSendCategoryRow> {
  late final FocusNode _focusNode = FocusNode(
    debugLabel: 'tv-send-category:${widget.title}',
  );
  bool _focused = false;

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: _focused
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF5B4BDB), width: 2),
            )
          : const BoxDecoration(),
      child: InkWell(
        focusNode: _focusNode,
        onFocusChange: (focused) {
          if (_focused != focused) setState(() => _focused = focused);
        },
        focusColor: const Color(0x1A5B4BDB),
        onTap: widget.onTap,
        child: SizedBox(
          height: 65,
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          height: 1.25,
                          color: LcbColors.dialogTitle,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: LcbType.bodyLarge,
                          height: 1.2,
                          color: LcbColors.sysGray,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _TvSendSwitch(value: widget.selected),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 与设置页 [_Switch] 同款：50×30 胶囊轨道、26 白色圆钮、开启取主色。
class _TvSendSwitch extends StatelessWidget {
  const _TvSendSwitch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      width: 50,
      height: 30,
      decoration: BoxDecoration(
        color: value ? LcbColors.primaryDim : LcbColors.switchOff,
        borderRadius: LcbRadius.pill(30),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Color(0x1F000000),
                  blurRadius: 2,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
