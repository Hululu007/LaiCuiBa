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

import '../../core/theme.dart';
import '../../services/backup.dart' show LcbBackup;
import '../../services/store.dart';
import '../../services/tv_lan_host.dart' show TvLanHost;
import '../../services/tv_lan_pairing.dart';
import '../../services/tv_mirror.dart' show TvLanBridge;
import 'lcb_dialog_shell.dart'
    show LcbDialogButton, LcbDialogShell;
import 'remote_dialog_scope.dart' show showRemoteDialog;
import 'remote_focusable.dart' show ClickGestureDetector;

const Map<String, String> tvLanCategoryLabels = {
  'sources': '资源',
  'danmaku': '弹幕',
  'trakt': '追更',
  'favorites': '收藏',
  'history': '观看历史',
  'pages': '组件与页面',
  'settings': '外观与播放设置',
};

Future<void> showTvReceiveDialog({
  required BuildContext context,
  required AppStore store,
  required TvLanMode mode,
  TvLanPairingServer? server,
  bool persistent = false,
}) =>
    showRemoteDialog<void>(
      context: context,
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

Future<void> showTvSendDialog({
  required BuildContext context,
  required AppStore store,
  TvLanSendConfig? sender,
}) =>
    showRemoteDialog<void>(
      context: context,
      builder: (_) => _TvSendDialog(store: store, sender: sender),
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
  late String _status = switch (widget.mode) {
    TvLanMode.control => '服务已在后台运行，关闭弹框仍可继续控制',
    TvLanMode.web => '服务已在后台运行，关闭弹框仍可浏览收藏',
    _ => '等待其他设备发送…',
  };
  final List<String> _receivedText = [];
  String? _error;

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

  Future<void> _stopHost() async {
    await TvLanHost.instance.stop();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _copyUrl() async {
    final url = _uri?.toString();
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: url));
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
        final url = widget.persistent
            ? (running ? host.uri?.toString() ?? '' : '')
            : _uri?.toString() ?? '';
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
                              padding: const EdgeInsets.symmetric(horizontal: 4),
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
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                    _error ?? (running ? _status : '服务已停止'),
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
          if (widget.persistent) ...[
            LcbDialogButton(
              key: const Key('tv_web_stop'),
              label: '停止服务',
              height: 44,
              fill: LcbColors.dialogField,
              foreground: LcbColors.sysRed,
              onPressed: running ? _stopHost : null,
            ),
            const SizedBox(height: 10),
          ],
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
}

class _TvSendDialog extends StatefulWidget {
  const _TvSendDialog({required this.store, this.sender});

  final AppStore store;
  final TvLanSendConfig? sender;

  @override
  State<_TvSendDialog> createState() => _TvSendDialogState();
}

class _TvSendDialogState extends State<_TvSendDialog> {
  final _controller = TextEditingController();
  final _selected = <String>{...LcbBackup.categoryKeys};
  bool _sending = false;
  String? _status;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final uri = TvLanClient.parsePairingUri(_controller.text);
    if (uri == null) {
      setState(() => _error = '请粘贴电视端二维码里的配对地址');
      return;
    }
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

  @override
  Widget build(BuildContext context) {
    final allSelected = _selected.length == LcbBackup.categoryKeys.length;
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
                hintText: 'http://192.168.x.x:xxxx/?t=...',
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
          const SizedBox(height: 16),
          // 与 LcbChoiceDialog 同款的圆角选项组：48.5 行高、缩进分隔线、
          // 半粗体标签与紫色勾选。
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: LcbColors.dialogGroup,
              borderRadius: BorderRadius.circular(LcbRadius.sheet),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 42,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: ClickGestureDetector(
                        onTap: () => setState(() {
                          if (allSelected) {
                            _selected.clear();
                          } else {
                            _selected.addAll(LcbBackup.categoryKeys);
                          }
                        }),
                        child: Text(
                          allSelected ? '全部取消' : '全部选择',
                          style: TextStyle(
                            fontSize: LcbType.bodyLarge,
                            color: LcbColors.primaryDim,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: LcbColors.dialogDivider,
                ),
                for (var i = 0; i < LcbBackup.categoryKeys.length; i++) ...[
                  _TvCategoryRow(
                    key: Key('tv_send_category:${LcbBackup.categoryKeys.elementAt(i)}'),
                    label: tvLanCategoryLabels[LcbBackup.categoryKeys.elementAt(i)] ??
                        LcbBackup.categoryKeys.elementAt(i),
                    selected: _selected.contains(
                      LcbBackup.categoryKeys.elementAt(i),
                    ),
                    onTap: () => setState(() {
                      final key = LcbBackup.categoryKeys.elementAt(i);
                      if (_selected.contains(key)) {
                        _selected.remove(key);
                      } else {
                        _selected.add(key);
                      }
                    }),
                  ),
                  if (i != LcbBackup.categoryKeys.length - 1)
                    Divider(
                      height: 1,
                      indent: 66,
                      endIndent: 16,
                      color: LcbColors.dialogDivider,
                    ),
                ],
              ],
            ),
          ),
          if (_status != null || _error != null) ...[
            const SizedBox(height: 12),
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
          const SizedBox(height: 20),
          LcbDialogButton(
            key: const Key('tv_send_submit'),
            label: _sending ? '发送中…' : '发送',
            onPressed: _sending ? null : _send,
          ),
        ],
      ),
    );
  }
}

/// 与 [LcbChoiceDialog] 的 `_ChoiceOptionRow` 同款：焦点描边、半粗体标签、
/// 右侧紫色勾选；这里承载多选而非单选。
class _TvCategoryRow extends StatefulWidget {
  const _TvCategoryRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_TvCategoryRow> createState() => _TvCategoryRowState();
}

class _TvCategoryRowState extends State<_TvCategoryRow> {
  late final FocusNode _focusNode = FocusNode(
    debugLabel: 'tv-category:${widget.label}',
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
              borderRadius: BorderRadius.circular(10),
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
        child: Padding(
          padding: const EdgeInsets.only(left: 18, right: 20),
          child: SizedBox(
            height: 48.5,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LcbType.title,
                      fontWeight: FontWeight.w600,
                      color: LcbColors.dialogTitle,
                    ),
                  ),
                ),
                if (widget.selected)
                  Icon(Icons.check, size: 18, color: LcbColors.primaryDim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
