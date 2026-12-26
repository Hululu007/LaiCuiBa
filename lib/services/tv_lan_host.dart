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

import 'tv_lan_pairing.dart'
    show TvLanMode, TvLanPairingServer;
import 'tv_mirror.dart' show TvLanBridge;

class TvLanHost extends ChangeNotifier {
  TvLanHost._();

  static final TvLanHost instance = TvLanHost._();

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

    final target = server ?? TvLanBridge.createServer();
    try {
      final started = await target.start(
        mode: value,
        bindAddress: bindAddress,
      );
      if (generation != _generation) {
        await target.stop();
        throw StateError('局域网服务已被其它启动请求取代');
      }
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
