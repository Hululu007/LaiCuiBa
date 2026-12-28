/// 手机端「扫码输入 → 用本机打字」的已配对设备会话。
///
/// 扫过码的电视会记住（名称 + 配对地址），下次在页面里直接点设备打开输入窗，
/// 长按可移除。只在本应用处于前台时轮询对方的 `/api/info` 判断在线状态。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tv_lan_pairing.dart' show TvLanClient, TvLanMode;

/// 记住的一台可输入设备（电视台）。
class TvLanInputDevice {
  const TvLanInputDevice({required this.name, required this.uri});

  final String name;
  final Uri uri;

  String get key => '${uri.host}:${uri.port}';

  String get address => '${uri.host}:${uri.port}';

  Map<String, dynamic> toJson() => {
        'name': name,
        'uri': uri.toString(),
      };

  static TvLanInputDevice? fromJson(Map<String, dynamic> json) {
    final uri = TvLanClient.parsePairingUri(json['uri'] as String? ?? '');
    if (uri == null) return null;
    final mode = TvLanClient.modeOf(uri);
    if (mode != null && mode != TvLanMode.input) return null;
    final rawName = (json['name'] as String? ?? '').trim();
    return TvLanInputDevice(
      name: rawName.isEmpty ? uri.host : rawName,
      uri: uri,
    );
  }
}

class TvLanInputSession extends ChangeNotifier {
  TvLanInputSession();

  static final TvLanInputSession instance = TvLanInputSession();

  static const _devicesKey = 'tv_lan_paired_input_devices';

  List<TvLanInputDevice> paired = const [];

  final Map<String, bool> _online = <String, bool>{};

  Timer? _watchTimer;
  HttpClient? _http;
  bool _watching = false;
  bool _polling = false;

  bool isOnline(TvLanInputDevice device) => _online[device.key] == true;

  Future<void> loadPaired() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_devicesKey) ?? const [];
    final devices = <TvLanInputDevice>[];
    for (final item in raw) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is! Map) continue;
        final device = TvLanInputDevice.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        if (device != null) devices.add(device);
      } on Object {
        // 忽略损坏的历史记录。
      }
    }
    paired = devices;
    _online.clear();
    notifyListeners();
  }

  Future<void> _savePaired() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _devicesKey,
      [for (final device in paired) jsonEncode(device.toJson())],
    );
  }

  /// 记住一台可输入设备；同一 host:port 只保留最新一条并置顶。
  Future<void> remember(Uri rawUri, {String? name}) async {
    final uri = TvLanClient.parsePairingUri(rawUri.toString()) ?? rawUri;
    final mode = TvLanClient.modeOf(uri);
    if (mode != null && mode != TvLanMode.input) return;
    final key = '${uri.host}:${uri.port}';
    TvLanInputDevice? existing;
    for (final device in paired) {
      if (device.key == key) {
        existing = device;
        break;
      }
    }
    final given = name?.trim();
    final String resolved = (given != null && given.isNotEmpty)
        ? (given == uri.host && existing != null ? existing.name : given)
        : (existing?.name ?? uri.host);
    final device = TvLanInputDevice(name: resolved, uri: uri);
    paired = [
      device,
      ...paired.where((e) => e.key != key),
    ].take(8).toList();
    _online[key] = true;
    await _savePaired();
    notifyListeners();
  }

  Future<void> forget(TvLanInputDevice device) async {
    paired = paired.where((e) => e.key != device.key).toList();
    _online.remove(device.key);
    await _savePaired();
    notifyListeners();
  }

  /// 输入窗或在线轮询探到对方状态：更新在线标记，拿到真实设备名时同步刷新。
  void noteProbe(Uri rawUri, {required bool online, String? name}) {
    final uri = TvLanClient.parsePairingUri(rawUri.toString()) ?? rawUri;
    final key = '${uri.host}:${uri.port}';
    var changed = false;
    var saved = false;
    if (_online[key] != online) {
      _online[key] = online;
      changed = true;
    }
    final index = paired.indexWhere((d) => d.key == key);
    if (index >= 0) {
      final device = paired[index];
      final trimmed = name?.trim();
      if (trimmed != null && trimmed.isNotEmpty && trimmed != device.name) {
        paired = [
          ...paired.sublist(0, index),
          TvLanInputDevice(name: trimmed, uri: device.uri),
          ...paired.sublist(index + 1),
        ];
        changed = true;
        saved = true;
      }
    }
    if (changed) notifyListeners();
    if (saved) unawaited(_savePaired());
  }

  /// 前台时开始定时检测已配对设备是否在线；没有设备或已在检测时保持原样。
  void startWatching({HttpClient? http}) {
    if (paired.isEmpty) return;
    if (_watching) return;
    _http = http;
    _watching = true;
    _watchTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(refreshOnline());
    });
    unawaited(refreshOnline());
  }

  void stopWatching() {
    _watching = false;
    _watchTimer?.cancel();
    _watchTimer = null;
    _http?.close(force: true);
    _http = null;
  }

  Future<void> refreshOnline() async {
    if (!_watching || _polling) return;
    _polling = true;
    try {
      final targets = List<TvLanInputDevice>.of(paired);
      for (final device in targets) {
        if (!_watching) break;
        var online = false;
        String? name;
        try {
          final info = await TvLanClient.fetchInfo(device.uri, http: _http);
          // 扫码输入与被控共用同一服务，任一入口启动的服务都算在线。
          final mode = info['mode'];
          if (mode == TvLanMode.input.name || mode == TvLanMode.control.name) {
            online = true;
            final rawName = info['device'];
            if (rawName is String && rawName.trim().isNotEmpty) {
              name = rawName.trim();
            }
          }
        } on Object {
          online = false;
        }
        if (!_watching) break;
        noteProbe(device.uri, online: online, name: name);
      }
    } finally {
      _polling = false;
    }
  }
}
