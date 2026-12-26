/// 1.1.9「TV友好功能」的局域网配对弹框：接收配置 / 发送到其他设备 / 扫码输入。
///
/// 电视端起一个仅局域网可达的 HTTP 服务并显示二维码；手机/电脑扫码后在浏览器
/// 里勾选要同步的内容或直接打字。所有请求都带会话随机 token，关闭弹框即停服。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/theme.dart';
import '../../services/backup.dart' show LcbBackup;
import '../../services/store.dart';
import '../../services/tv_lan_pairing.dart';
import 'lcb_dialog_shell.dart';
import 'remote_dialog_scope.dart';
import 'remote_focusable.dart';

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
}) =>
    showRemoteDialog<void>(
      context: context,
      builder: (_) => _TvReceiveDialog(
        store: store,
        mode: mode,
        server: server,
      ),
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
  });

  final AppStore store;
  final TvLanMode mode;
  final TvLanPairingServer? server;

  @override
  State<_TvReceiveDialog> createState() => _TvReceiveDialogState();
}

class _TvReceiveDialogState extends State<_TvReceiveDialog> {
  late final _server = widget.server ?? TvLanPairingServer();
  Uri? _uri;
  String _status = '等待其他设备发送…';
  final List<String> _receivedText = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _server.onConfig = _onConfig;
    _server.onInput = _onInput;
    _start();
  }

  Future<void> _start() async {
    try {
      final uri = await _server.start(mode: widget.mode);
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
    unawaited(_server.stop());
    super.dispose();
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
    final url = _uri?.toString() ?? '';
    final title = widget.mode == TvLanMode.input ? '扫码输入' : '接收配置';
    return LcbDialogShell(
      title: title,
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (url.isNotEmpty) ...[
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(10),
                child: QrImageView(
                  data: url,
                  size: 190,
                  version: QrVersions.auto,
                  backgroundColor: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SelectableText(
              url,
              key: const Key('tv_pairing_url'),
              style: TextStyle(fontSize: 12, color: LcbColors.settingsQuiet),
            ),
            const SizedBox(height: 10),
            ClickGestureDetector(
              onTap: _copyUrl,
              child: Text(
                '复制配对地址',
                style: TextStyle(fontSize: 14, color: LcbColors.sysBlue),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Text(
            _status,
            key: const Key('tv_pairing_status'),
            style: TextStyle(fontSize: 14, color: LcbColors.text),
          ),
          if (_receivedText.isNotEmpty) ...[
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 160),
              child: ListView.builder(
                itemCount: _receivedText.length,
                itemBuilder: (context, i) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _receivedText[i],
                          style: TextStyle(fontSize: 14, color: LcbColors.text),
                        ),
                      ),
                      ClickGestureDetector(
                        onTap: () async {
                          await Clipboard.setData(
                            ClipboardData(text: _receivedText[i]),
                          );
                          if (!mounted) return;
                          setState(() => _status = '已复制文字');
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            '复制',
                            style: TextStyle(
                              fontSize: 13,
                              color: LcbColors.sysBlue,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(fontSize: 13, color: LcbColors.sysRed),
            ),
          ],
          const SizedBox(height: 16),
          Center(
            child: ClickGestureDetector(
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                decoration: BoxDecoration(
                  color: LcbColors.sysBlue,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Text(
                  '关闭',
                  style: TextStyle(fontSize: 14, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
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
    return LcbDialogShell(
      title: '发送到其他设备',
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '扫描电视上「接收配置」显示的二维码，把地址粘贴到这里，'
            '再选择要同步的内容。两台设备需在同一局域网。',
            style: TextStyle(fontSize: 13, color: LcbColors.settingsQuiet),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('tv_send_url'),
            controller: _controller,
            decoration: const InputDecoration(
              hintText: 'http://192.168.x.x:xxxx/?t=...',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            style: TextStyle(fontSize: 13, color: LcbColors.text),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final key in LcbBackup.categoryKeys)
                ClickGestureDetector(
                  key: Key('tv_send_category:$key'),
                  onTap: () => setState(() {
                    if (_selected.contains(key)) {
                      _selected.remove(key);
                    } else {
                      _selected.add(key);
                    }
                  }),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: _selected.contains(key)
                          ? LcbColors.sysBlue.withValues(alpha: 0.12)
                          : LcbColors.searchFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _selected.contains(key)
                            ? LcbColors.sysBlue
                            : LcbColors.cardDivider,
                      ),
                    ),
                    child: Text(
                      tvLanCategoryLabels[key] ?? key,
                      style: TextStyle(
                        fontSize: 13,
                        color: _selected.contains(key)
                            ? LcbColors.sysBlue
                            : LcbColors.text,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          if (_status != null) ...[
            const SizedBox(height: 12),
            Text(
              _status!,
              key: const Key('tv_send_status'),
              style: TextStyle(fontSize: 13, color: LcbColors.sysGreen),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(
              _error!,
              style: TextStyle(fontSize: 13, color: LcbColors.sysRed),
            ),
          ],
          const SizedBox(height: 16),
          Center(
            child: ClickGestureDetector(
              key: const Key('tv_send_submit'),
              onTap: _sending ? null : _send,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                decoration: BoxDecoration(
                  color: LcbColors.sysBlue,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _sending ? '发送中…' : '发送',
                  style: const TextStyle(fontSize: 14, color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
