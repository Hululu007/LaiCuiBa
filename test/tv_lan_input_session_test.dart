import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lai_cui_ba/services/tv_lan_input_session.dart';
import 'package:lai_cui_ba/services/tv_lan_pairing.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TvLanInputSession.instance.stopWatching();
    await TvLanInputSession.instance.loadPaired();
  });

  tearDown(() => TvLanInputSession.instance.stopWatching());

  test('已配对输入设备：记住、同地址更新置顶、持久化、忽略非输入链接、移除', () async {
    final session = TvLanInputSession.instance;
    const rawA = 'http://172.16.101.47:19980/?t=oldtoken&lcb=1';
    const rawB = 'laicuiba-sync:http://172.16.101.48:19980/input?token=def';
    await session.remember(Uri.parse(rawA), name: 'Redmi 22041216C');
    expect(session.paired.single.name, 'Redmi 22041216C');
    expect(session.paired.single.address, '172.16.101.47:19980');
    expect(session.isOnline(session.paired.single), isTrue);

    await session.remember(Uri.parse(rawB), name: '客厅电视');
    expect(session.paired.map((d) => d.name), ['客厅电视', 'Redmi 22041216C']);

    // 同一地址重新扫码：更新 token 与名称并不重复，置顶。
    const rawANew = 'http://172.16.101.47:19980/?t=newtoken&lcb=1';
    await session.remember(Uri.parse(rawANew), name: 'Redmi 22041216C');
    expect(session.paired.map((d) => d.name), ['Redmi 22041216C', '客厅电视']);
    expect(session.paired.first.uri.queryParameters['t'], 'newtoken');

    // 非输入模式的二维码不会被记成输入设备。
    await session.remember(
      Uri.parse('laicuiba-sync:http://172.16.101.49:1234/control?token=x'),
      name: '控制设备',
    );
    expect(session.paired, hasLength(2));

    await session.loadPaired();
    expect(session.paired.map((d) => d.name), ['Redmi 22041216C', '客厅电视']);

    await session.forget(session.paired.first);
    expect(session.paired.map((d) => d.name), ['客厅电视']);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('tv_lan_paired_input_devices'), hasLength(1));
  });

  test('前台检测在线状态：对方服务可达为在线并同步真实设备名，停掉后变离线', () async {
    final session = TvLanInputSession.instance;
    final server = TvLanPairingServer(deviceName: 'Redmi 22041216C');
    final uri = await server.start(
      mode: TvLanMode.input,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    addTearDown(server.stop);

    await session.remember(uri, name: uri.host);
    session.startWatching();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(session.paired.single.name, 'Redmi 22041216C');
    expect(session.isOnline(session.paired.single), isTrue);

    await server.stop();
    await session.refreshOnline();
    expect(session.isOnline(session.paired.single), isFalse);
    expect(session.paired.single.name, 'Redmi 22041216C');
    session.stopWatching();
  });
}
