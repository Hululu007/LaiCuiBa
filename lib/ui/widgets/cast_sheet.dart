/// 1.1.9 投屏弹框：分组「DLNA 设备」+「重新搜索」胶囊行 + 原版提示；
/// 安卓端还有「系统投屏（屏幕镜像）」入口。
///
/// 发现是真 SSDP，找不到设备就说原版那两句话，不列假设备：
/// 无局域网时「手机没有连接 Wi-Fi，找不到同一局域网里的电视」；
/// 有局域网但无设备时「没有找到设备。请确认电视/盒子和手机连着同一个 Wi-Fi…」。
library;

import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../services/cast/dlna.dart';
import '../../services/system_cast.dart';
import 'lcb_dialog_shell.dart';
import 'package:lai_cui_ba/ui/widgets/remote_dialog_scope.dart';
import 'remote_focusable.dart';

typedef CastDiscovery
    = Future<List<DlnaDevice>> Function({Duration timeout});

/// 投屏设备列表。发现是真 SSDP，找不到设备就说原版那句话，不列假设备。
Future<DlnaDevice?> showCastSheet(
  BuildContext context, {
  CastDiscovery? discovery,
  Future<bool> Function()? hasLan,
  bool? showSystemCast,
}) =>
    showRemoteDialog<DlnaDevice>(
      context: context,
      builder: (_) => _CastSheet(
        discovery: discovery ?? Dlna.discover,
        hasLan: hasLan ?? _defaultHasLan,
        showSystemCast: showSystemCast ?? Platform.isAndroid,
      ),
    );

Future<bool> _defaultHasLan() async {
  try {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );
    // 安卓蜂窝（rmnet*/ccmni*）与 VPN（tun*/ppp*）也有 IPv4 地址，但它们不是
    // 电视所在的局域网；只认 Wi-Fi（wlan*）与有线（eth*），否则「没有连接 Wi-Fi」
    // 的提示几乎永远不会出现。其他平台沿用「存在非回环 IPv4 网卡」判断。
    if (Platform.isAndroid) {
      return interfaces.any(
        (item) =>
            item.addresses.isNotEmpty &&
            (item.name.startsWith('wlan') || item.name.startsWith('eth')),
      );
    }
    return interfaces.any((item) => item.addresses.isNotEmpty);
  } on Object {
    // 拿不到网卡信息时不误报「没有连接 Wi-Fi」。
    return true;
  }
}

class _CastSheet extends StatefulWidget {
  const _CastSheet({
    required this.discovery,
    required this.hasLan,
    required this.showSystemCast,
  });

  final CastDiscovery discovery;
  final Future<bool> Function() hasLan;
  final bool showSystemCast;

  @override
  State<_CastSheet> createState() => _CastSheetState();
}

class _CastSheetState extends State<_CastSheet> {
  List<DlnaDevice> _devices = const [];
  String? _error;
  bool _loading = true;
  bool _hasLan = true;
  String? _systemCastError;

  @override
  void initState() {
    super.initState();
    _checkLan();
    _discover();
  }

  Future<void> _checkLan() async {
    final hasLan = await widget.hasLan();
    if (mounted) setState(() => _hasLan = hasLan);
  }

  Future<void> _discover() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final devices = await widget.discovery();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _loading = false;
      });
    } on DlnaException catch (error) {
      if (!mounted) return;
      setState(() {
        _devices = const [];
        _error = error.message;
        _loading = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _devices = const [];
        _error = '投屏发现失败，请检查网络后重试';
        _loading = false;
      });
    }
  }

  Future<void> _openSystemCast() async {
    setState(() => _systemCastError = null);
    final opened = await SystemCast.openSettings();
    if (!mounted) return;
    if (opened) {
      Navigator.of(context).pop();
    } else {
      setState(() => _systemCastError =
          '没有找到系统投屏入口，请在手机控制中心里打开“投屏”');
    }
  }

  String get _hint {
    if (!_hasLan) return '手机没有连接 Wi-Fi，找不到同一局域网里的电视';
    if (_error != null) return _error!;
    if (_loading || _devices.isNotEmpty) {
      return '电视直接播放视频地址，手机可以锁屏或去做别的事。';
    }
    return '没有找到设备。请确认电视/盒子和手机连着同一个 Wi-Fi，并已打开 DLNA（多屏互动、无线投屏）功能。';
  }

  @override
  Widget build(BuildContext context) {
    return LcbDialogShell(
      title: '投屏',
      bottomPadding: 34,
      child: Padding(
        padding: const EdgeInsets.only(top: LcbDialogShell.titleGap),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'DLNA 设备',
              style: TextStyle(
                fontSize: LcbType.bodyLarge,
                fontWeight: FontWeight.w700,
                color: LcbColors.dialogQuiet,
              ),
            ),
            const SizedBox(height: 8),
            _CastRow(
              icon: Icons.refresh,
              label: _loading ? '正在搜索...' : '重新搜索',
              loading: _loading,
              onTap: _loading ? null : _discover,
            ),
            if (_devices.isNotEmpty) ...[
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _devices.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, index) {
                    final device = _devices[index];
                    return _CastRow(
                      icon: Icons.cast,
                      label: device.name,
                      onTap: () => Navigator.of(context).pop(device),
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              _hint,
              style: TextStyle(
                fontSize: LcbType.caption,
                color: LcbColors.dialogQuiet,
                height: 1.35,
              ),
            ),
            if (widget.showSystemCast) ...[
              const SizedBox(height: 20),
              _CastRow(
                icon: Icons.screen_share,
                label: '系统投屏（屏幕镜像）',
                circleColor: const Color(0xFFFE2C55),
                onTap: _openSystemCast,
              ),
              const SizedBox(height: 12),
              Text(
                _systemCastError ??
                    '把整个手机屏幕镜像到支持 Miracast / 小米投屏的电视上，画面和声音跟手机同步。',
                style: TextStyle(
                  fontSize: LcbType.caption,
                  color: _systemCastError == null
                      ? LcbColors.dialogQuiet
                      : LcbColors.primaryDim,
                  height: 1.35,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CastRow extends StatelessWidget {
  const _CastRow({
    required this.icon,
    required this.label,
    this.circleColor,
    this.loading = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final Color? circleColor;
  final bool loading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ClickGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 62,
          decoration: BoxDecoration(
            color: LcbColors.dialogGroup,
            borderRadius: BorderRadius.circular(31),
          ),
          padding: const EdgeInsets.fromLTRB(12, 0, 22, 0),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: circleColor ?? LcbColors.sysGray,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Icon(
                    icon,
                    size: 19,
                    color: LcbColors.dialogSurface,
                  ),
                ),
              ),
              const SizedBox(width: 22),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: LcbType.subtitle,
                    fontWeight: FontWeight.w600,
                    color: LcbColors.dialogFieldText,
                  ),
                ),
              ),
              if (loading)
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: LcbColors.dialogQuiet,
                  ),
                )
              else
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: LcbColors.dialogQuiet,
                ),
            ],
          ),
        ),
      );
}
