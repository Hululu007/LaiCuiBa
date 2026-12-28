/// 「扫码控制 → 控制（本机扫码）」的控制端会话。
///
/// 连接信息独立保存在本机，扫过一次后下次可直接点设备名重连；画面帧轮询
/// 与操作指令都走 [TvLanClient]，被控端与本机都是本应用时即可双向配合。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tv_lan_pairing.dart'
    show TvLanAction, TvLanClient, TvLanException, TvLanMode;

/// 记住的一台被控设备。
class TvLanDevice {
  const TvLanDevice({required this.name, required this.uri});

  final String name;
  final Uri uri;

  String get key => '${uri.host}:${uri.port}';

  Map<String, dynamic> toJson() => {
        'name': name,
        'uri': uri.toString(),
      };

  static TvLanDevice? fromJson(Map<String, dynamic> json) {
    final uri = TvLanClient.parsePairingUri(json['uri'] as String? ?? '');
    if (uri == null) return null;
    return TvLanDevice(
      name: json['name'] as String? ?? uri.host,
      uri: uri,
    );
  }
}

class TvLanControlSession extends ChangeNotifier {
  TvLanControlSession();

  static final TvLanControlSession instance = TvLanControlSession();

  static const _devicesKey = 'tv_lan_remembered_control_devices';

  Uri? pairingUri;
  String? deviceName;
  String? error;
  Uint8List? frame;
  bool isConnecting = false;
  List<TvLanDevice> remembered = const [];

  Timer? _pollTimer;
  bool _polling = false;
  bool _pollingActive = false;
  HttpClient? _http;

  bool get isConnected => pairingUri != null;

  Future<void> loadRemembered() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_devicesKey) ?? const [];
    final devices = <TvLanDevice>[];
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is! Map) continue;
        final device = TvLanDevice.fromJson(Map<String, dynamic>.from(decoded));
        if (device != null) devices.add(device);
      } on Object {
        // 忽略损坏的历史记录。
      }
    }
    remembered = devices;
    notifyListeners();
  }

  Future<void> _saveRemembered() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _devicesKey,
      [
        for (final device in remembered) jsonEncode(device.toJson()),
      ],
    );
  }

  /// 连接被控设备；[raw] 为被控端二维码里的地址。
  Future<bool> connect(
    String raw, {
    HttpClient? http,
    bool remember = true,
  }) async {
    final uri = TvLanClient.parsePairingUri(raw);
    if (uri == null) {
      error = '请粘贴被控设备二维码里的完整地址';
      notifyListeners();
      return false;
    }
    isConnecting = true;
    error = null;
    notifyListeners();
    try {
      final info = await TvLanClient.fetchInfo(uri, http: http);
      // 扫码输入与被控共用同一服务，任一入口启动的服务都能被这里控制。
      final mode = info['mode'];
      if (mode != TvLanMode.control.name && mode != TvLanMode.input.name) {
        throw const TvLanException('这个二维码不是「扫码控制 → 被控」的地址');
      }
      pairingUri = uri;
      deviceName = info['device'] as String? ?? uri.host;
      frame = null;
      if (remember) {
        final device = TvLanDevice(name: deviceName!, uri: uri);
        remembered = [
          device,
          ...remembered.where((e) => e.key != device.key),
        ].take(8).toList();
        await _saveRemembered();
      }
      return true;
    } on TvLanException catch (e) {
      error = e.message;
      return false;
    } finally {
      isConnecting = false;
      notifyListeners();
    }
  }

  Future<void> forget(TvLanDevice device) async {
    remembered = remembered.where((e) => e.key != device.key).toList();
    if (pairingUri?.host == device.uri.host &&
        pairingUri?.port == device.uri.port) {
      disconnect();
    }
    await _saveRemembered();
    notifyListeners();
  }

  void disconnect() {
    stopPolling();
    pairingUri = null;
    deviceName = null;
    frame = null;
    error = null;
    notifyListeners();
  }

  /// 打开控制页时开始拉帧；页面关闭即停止轮询，但保留连接信息便于回来继续。
  void startPolling({HttpClient? http}) {
    stopPolling();
    if (pairingUri == null) return;
    _http = http;
    _pollingActive = true;
    _pollTimer = Timer.periodic(const Duration(milliseconds: 450), (_) {
      unawaited(_pollOnce());
    });
    unawaited(_pollOnce());
  }

  void stopPolling() {
    _pollingActive = false;
    _pollTimer?.cancel();
    _pollTimer = null;
    _http?.close(force: true);
    _http = null;
  }

  Future<void> _pollOnce() async {
    if (!_pollingActive || _polling || pairingUri == null) return;
    _polling = true;
    try {
      final next = await TvLanClient.fetchFrame(pairingUri!, http: _http);
      if (!_pollingActive || pairingUri == null) return;
      if (next != null && next.isNotEmpty) {
        frame = next;
        error = null;
        notifyListeners();
      }
    } on Object {
      // 单帧失败不打断轮询，下一帧继续。
    } finally {
      _polling = false;
    }
  }

  Future<void> sendAction(TvLanAction action) async {
    final uri = pairingUri;
    if (uri == null) return;
    try {
      await TvLanClient.sendAction(uri, action, http: _http);
    } on TvLanException catch (e) {
      error = e.message;
      notifyListeners();
    }
  }
}
