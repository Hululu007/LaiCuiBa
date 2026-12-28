/// 「扫码控制 / 网页端 / 扫码输入」的常驻局域网服务宿主。
///
/// 这几项不是一次性配对动作：电视开启后，用户要关掉二维码弹框继续正常看片、
/// 用手机操作、扫码输入文字或让电脑浏览器随时浏览收藏，因此服务生命周期由
/// [TvLanHost] 持有，与弹框解耦；关闭弹框或离开设置页都不停止服务，直到切换
/// 模式或退出应用。「接收配置」仍是一次性弹框服务，不经过这里。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device_name.dart' show lcbDeviceName;
import 'tv_lan_pairing.dart'
    show TvLanMode, TvLanPairingServer;
import 'tv_mirror.dart' show TvLanBridge;

/// 常驻服务口令的持久化键：电视重启或切换服务后仍沿用同一口令，已记住的
/// 手机/设备不会因为 token 轮换被 401；只有「重置二维码」才换新口令。
String _tokenKey(TvLanMode mode) => 'tv_lan_host_token_${mode.name}';

/// 读取上次持久化的口令；测试/无存储环境失败时退回 null（生成新口令）。
Future<String?> _loadSavedToken(TvLanMode mode) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_tokenKey(mode))?.trim();
    return (token == null || token.isEmpty) ? null : token;
  } on Object {
    return null;
  }
}

Future<void> _saveToken(TvLanMode mode, String token) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tokenKey(mode), token);
  } on Object {
    // 存储不可用时只在本次运行沿用口令，不阻断服务启动。
  }
}

class TvLanHost extends ChangeNotifier {
  TvLanHost._();

  static final TvLanHost instance = TvLanHost._();

  /// 仅供测试注入假服务：设置后 [start] 不经过 [TvLanBridge]，也不探测本机
  /// 设备名、不写入口令持久化，避免单元测试真实绑定端口或写用户存储。
  @visibleForTesting
  static TvLanPairingServer? debugServerOverride;

  TvLanMode? mode;
  Uri? uri;
  String? error;
  TvLanPairingServer? server;

  /// 设置页 [_Row.valueListenable] 需要 [ValueListenable]；每次状态变化自增。
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  int _generation = 0;
  bool _running = false;

  @override
  void notifyListeners() {
    revision.value++;
    super.notifyListeners();
  }

  bool isRunning(TvLanMode value) => _running && mode == value;

  /// 启动或复用常驻服务。切换模式时先停掉旧服务，避免占用两个端口。
  ///
  /// [server] 仅供测试注入假服务；正常运行时由 [TvLanBridge] 创建。
  Future<Uri> start(
    TvLanMode value, {
    InternetAddress? bindAddress,
    TvLanPairingServer? server,
    bool rotateToken = false,
  }) async {
    assert(
      value == TvLanMode.control ||
          value == TvLanMode.web ||
          value == TvLanMode.input,
      '常驻服务仅用于扫码控制、网页端与扫码输入',
    );
    final generation = ++_generation;
    if (_running && this.server != null) {
      if (mode == value && uri != null) return uri!;
      await _closeServer();
    }
    if (generation != _generation) {
      throw StateError('局域网服务已被其它启动请求取代');
    }

    final injected = server ?? debugServerOverride;
    final fromBridge = injected == null;
    final target = injected ?? TvLanBridge.createServer();
    if (fromBridge) {
      target.deviceName = await lcbDeviceName();
    }
    // 扫码输入：重启后沿用同一口令，已记住设备/已配对手机不用重扫；只有
    // 「重置二维码」用 [rotateToken] 强制换新。控制/网页端没有重置入口，仍按
    // 原行为每次启动换口令，避免旧链接长期有效。注入的假服务不碰本机存储。
    final persistToken = value == TvLanMode.input && (fromBridge || rotateToken);
    final savedToken = persistToken && !rotateToken
        ? await _loadSavedToken(value)
        : null;
    try {
      Uri started;
      if (server == null && value == TvLanMode.web) {
        // 网页端固定用原版端口 8765，地址栏里直接是 http://<本机IP>:8765；
        // 端口被占用时退回随机端口，避免整个网页端开不起来。
        try {
          started = await target.start(
            mode: value,
            bindAddress: bindAddress,
            port: 8765,
            token: savedToken,
          );
        } on SocketException {
          started = await target.start(
            mode: value,
            bindAddress: bindAddress,
            token: savedToken,
          );
        }
      } else {
        started = await target.start(
          mode: value,
          bindAddress: bindAddress,
          port: 0,
          token: savedToken,
        );
      }
      if (generation != _generation) {
        await target.stop();
        throw StateError('局域网服务已被其它启动请求取代');
      }
      if (persistToken && target.token.isNotEmpty) {
        await _saveToken(value, target.token);
      }
      // 访问码连续输错自动轮换后，通知监听者刷新设置页显示的访问码。
      target.onAccessCodeChanged = notifyListeners;
      this.server = target;
      mode = value;
      uri = started;
      error = null;
      _running = true;
      notifyListeners();
      return started;
    } on Object catch (e) {
      if (generation == _generation) {
        error = '无法启动局域网服务：$e';
        notifyListeners();
      }
      rethrow;
    }
  }

  Future<void> stop() async {
    _generation++;
    await _closeServer();
  }

  Future<void> _closeServer() async {
    final current = server;
    _running = false;
    server = null;
    mode = null;
    uri = null;
    error = null;
    notifyListeners();
    if (current != null) {
      await current.stop();
    }
  }
}
