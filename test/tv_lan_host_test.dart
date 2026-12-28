// 常驻被控服务、控制端会话与客户端控制指令的端到端验证（真实 loopback HTTP）。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/tv_lan_control_session.dart';
import 'package:lai_cui_ba/services/tv_lan_host.dart';
import 'package:lai_cui_ba/services/tv_lan_input_session.dart';
import 'package:lai_cui_ba/services/tv_lan_pairing.dart';
import 'package:lai_cui_ba/services/tv_mirror.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await TvLanHost.instance.stop();
    TvLanControlSession.instance.disconnect();
  });

  tearDown(() async {
    await TvLanHost.instance.stop();
    TvLanControlSession.instance.disconnect();
    TvLanHost.debugServerOverride = null;
  });

  test('被控服务常驻宿主：重复开启复用、切换模式先停旧服务、停止释放', () async {
    final controlServer = TvLanPairingServer(
      frameProvider: () async => Uint8List.fromList([137, 80, 78, 71]),
      screenSizeProvider: () => const Size(1280, 720),
      onAction: (_) {},
    );
    final webServer = TvLanPairingServer();

    final first = await TvLanHost.instance.start(
      TvLanMode.control,
      bindAddress: InternetAddress.loopbackIPv4,
      server: controlServer,
    );
    expect(TvLanHost.instance.isRunning(TvLanMode.control), isTrue);
    expect(TvLanHost.instance.uri, first);

    final again = await TvLanHost.instance.start(
      TvLanMode.control,
      server: controlServer,
    );
    expect(again, first);

    await TvLanHost.instance.start(
      TvLanMode.web,
      bindAddress: InternetAddress.loopbackIPv4,
      server: webServer,
    );
    expect(TvLanHost.instance.isRunning(TvLanMode.control), isFalse);
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isTrue);
    expect(first.port, isNot(TvLanHost.instance.uri!.port));

    await TvLanHost.instance.stop();
    expect(TvLanHost.instance.server, isNull);
    expect(TvLanHost.instance.uri, isNull);
  });

  test('扫码输入与被控共用同一常驻服务：同地址同口令同二维码，切换入口不重启', () async {
    final inputServer = TvLanPairingServer();
    final controlServer = TvLanPairingServer();

    final inputUri = await TvLanHost.instance.start(
      TvLanMode.input,
      bindAddress: InternetAddress.loopbackIPv4,
      server: inputServer,
    );
    expect(TvLanHost.instance.isRunning(TvLanMode.input), isTrue);
    expect(TvLanHost.instance.isRunning(TvLanMode.control), isTrue);
    expect(TvLanHost.instance.uri, inputUri);
    final link = TvLanClient.pairingLink(inputUri);

    // 另一个入口（被控）再次开启：复用同一服务实例、地址与二维码，不重启。
    final controlUri = await TvLanHost.instance.start(
      TvLanMode.control,
      bindAddress: InternetAddress.loopbackIPv4,
      server: controlServer,
    );
    expect(controlUri, inputUri);
    expect(TvLanHost.instance.server, same(inputServer));
    expect(TvLanHost.instance.uri, controlUri);
    expect(TvLanHost.instance.isRunning(TvLanMode.input), isTrue);
    expect(TvLanHost.instance.isRunning(TvLanMode.control), isTrue);
    expect(TvLanClient.pairingLink(controlUri), link);
    expect(controlUri.port, inputUri.port);
  });

  test('扫码输入/被控常驻服务固定请求 19980，端口被占时退回随机端口', () async {
    final primary = _PortServer(
      Uri.parse('http://192.168.1.8:19980/?t=token-1&lcb=1'),
    );
    TvLanHost.debugServerOverride = primary;
    final started = await TvLanHost.instance.start(
      TvLanMode.input,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    expect(primary.ports, [19980]);
    expect(started.port, 19980);
    expect(TvLanHost.instance.isRunning(TvLanMode.control), isTrue);

    // 另一个入口直接复用同一服务，不再调用 start。
    final reused = await TvLanHost.instance.start(TvLanMode.control);
    expect(reused, started);
    expect(primary.ports, [19980]);
    await TvLanHost.instance.stop();

    final fallback = _PortServer(
      Uri.parse('http://192.168.1.8:45678/?t=token-2&lcb=1'),
    )..failOnPort.add(19980);
    TvLanHost.debugServerOverride = fallback;
    final retried = await TvLanHost.instance.start(
      TvLanMode.control,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    expect(fallback.ports, [19980, 0]);
    expect(retried.port, 45678);
  });

  test('控制端扫码连接后拉帧、发送指令，并记住设备便于下次重连', () async {
    final actions = <TvLanAction>[];
    TvLanBridge.onAction = actions.add;
    addTearDown(TvLanBridge.clear);

    final controlled = TvLanPairingServer(
      deviceName: '客厅电视',
      frameProvider: () async => Uint8List.fromList([137, 80, 78, 71, 9]),
      screenSizeProvider: () => const Size(1280, 720),
      onAction: TvLanBridge.onAction,
    );
    final uri = await TvLanHost.instance.start(
      TvLanMode.control,
      bindAddress: InternetAddress.loopbackIPv4,
      server: controlled,
    );

    final session = TvLanControlSession.instance;
    await session.loadRemembered();
    expect(await session.connect(uri.toString()), isTrue);
    expect(session.isConnected, isTrue);
    expect(session.deviceName, '客厅电视');
    expect(session.remembered.map((e) => e.name), contains('客厅电视'));

    session.startPolling();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(session.frame, [137, 80, 78, 71, 9]);
    session.stopPolling();

    await session.sendAction(
      const TvLanAction(type: TvLanActionType.tap, x: 0.2, y: 0.4),
    );
    await session.sendAction(
      const TvLanAction(type: TvLanActionType.key, key: 'down'),
    );
    expect(actions.map((a) => a.type), [
      TvLanActionType.tap,
      TvLanActionType.key,
    ]);
    expect(actions.last.key, 'down');

    // 重新加载本机记住的设备列表后可用设备名直接重连。
    session.disconnect();
    await session.loadRemembered();
    expect(session.remembered.single.name, '客厅电视');
    expect(await session.connect(session.remembered.single.uri.toString()), isTrue);
    expect(session.deviceName, '客厅电视');

    // 忘记设备：断开当前连接、清空记忆并落盘，重新加载后不再出现。
    await session.forget(session.remembered.single);
    expect(session.remembered, isEmpty);
    expect(session.isConnected, isFalse);
    await session.loadRemembered();
    expect(session.remembered, isEmpty);
  });

  test('扫码输入常驻口令持久化：重启沿用同一 token，重置才轮换', () async {
    await TvLanHost.instance.start(
      TvLanMode.input,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    final token1 = TvLanHost.instance.server!.token;
    expect(token1, isNotEmpty);
    await TvLanHost.instance.stop();

    // 电视重启/重新进入输入页：已记住设备里的旧 token 仍应有效。
    final second = await TvLanHost.instance.start(
      TvLanMode.input,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    expect(
      TvLanHost.instance.server!.token,
      token1,
      reason: '重启后应沿用已持久化的口令，已记住设备/已配对手机不用重新扫码',
    );
    expect(second.queryParameters['token'], token1);
    await TvLanHost.instance.stop();

    // 被控入口启动也复用同一口令与二维码：两个入口扫的是同一个码。
    final shared = await TvLanHost.instance.start(
      TvLanMode.control,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    expect(TvLanHost.instance.server!.token, token1);
    expect(TvLanClient.pairingLink(shared), contains('?t=$token1&lcb=1'));
    await TvLanHost.instance.stop();

    // 重置二维码：强制换新口令，旧手机随之失效。
    await TvLanHost.instance.start(
      TvLanMode.input,
      bindAddress: InternetAddress.loopbackIPv4,
      rotateToken: true,
    );
    expect(TvLanHost.instance.server!.token, isNot(token1));
  });

  test('扫码输入入口启动的服务也能被控制端扫码连接，输入会话也在线', () async {
    final controlled = TvLanPairingServer(
      deviceName: '客厅电视',
      frameProvider: () async => Uint8List.fromList([137, 80, 78, 71, 3]),
      screenSizeProvider: () => const Size(1280, 720),
    );
    final uri = await TvLanHost.instance.start(
      TvLanMode.input,
      bindAddress: InternetAddress.loopbackIPv4,
      server: controlled,
    );
    final link = Uri.parse(TvLanClient.pairingLink(uri));

    // 控制端扫同一个二维码：/api/info 报 input 也允许建立连接。
    final session = TvLanControlSession.instance;
    await session.loadRemembered();
    expect(await session.connect(link.toString()), isTrue);
    expect(session.deviceName, '客厅电视');
    expect(session.isConnected, isTrue);
    session.disconnect();

    // 扫码输入端轮询同一服务：mode 为 input，在线；把返回改成 control 也兼容。
    final input = TvLanInputSession.instance;
    await input.loadPaired();
    await input.remember(link, name: '客厅电视');
    TvLanClient.debugInfoFetchOverride = (uri, http) async => {
      'mode': 'control',
      'device': '客厅电视',
      'inputFocused': false,
    };
    addTearDown(() {
      TvLanClient.debugInfoFetchOverride = null;
      input.stopWatching();
    });
    input.startWatching();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(input.paired, isNotEmpty);
    expect(input.isOnline(input.paired.first), isTrue);
  });

  test('网页端常驻服务固定请求 8765，端口被占时退回随机端口并保留访问码刷新通知', () async {
    final primary = _PortServer(
      Uri.parse('http://192.168.1.8:8765/?token=token-1'),
    );
    TvLanHost.debugServerOverride = primary;
    final started = await TvLanHost.instance.start(
      TvLanMode.web,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    expect(primary.ports, [8765]);
    expect(primary.deviceNameSet, isFalse, reason: '注入服务不探测本机设备名');
    expect(started.port, 8765);
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isTrue);
    expect(TvLanHost.instance.uri?.port, 8765);

    var notified = 0;
    void listener() => notified++;
    TvLanHost.instance.addListener(listener);
    addTearDown(() => TvLanHost.instance.removeListener(listener));
    final revisions = TvLanHost.instance.revision.value;
    primary.onAccessCodeChanged?.call();
    expect(TvLanHost.instance.revision.value, revisions + 1);
    expect(notified, 1);

    await TvLanHost.instance.stop();
    expect(TvLanHost.instance.isRunning(TvLanMode.web), isFalse);

    final fallback = _PortServer(
      Uri.parse('http://192.168.1.8:45678/?token=token-2'),
    )..failOnPort.add(8765);
    TvLanHost.debugServerOverride = fallback;
    final retried = await TvLanHost.instance.start(
      TvLanMode.web,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    expect(fallback.ports, [8765, 0]);
    expect(retried.port, 45678);
    expect(TvLanHost.instance.server, same(fallback));
  });
}

class _PortServer extends TvLanPairingServer {
  _PortServer(this.fixedUri);

  final Uri fixedUri;
  final List<int> ports = [];
  final Set<int> failOnPort = {};

  bool get deviceNameSet => deviceName != 'LaiCuiBa';

  @override
  Future<Uri> start({
    TvLanMode mode = TvLanMode.receive,
    InternetAddress? bindAddress,
    int port = 0,
    String? token,
  }) async {
    ports.add(port);
    if (failOnPort.remove(port)) {
      throw const SocketException('port occupied');
    }
    return fixedUri;
  }

  @override
  Future<void> stop() async {}
}
