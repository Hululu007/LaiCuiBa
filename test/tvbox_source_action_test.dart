import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/py_host.dart';
import 'package:lai_cui_ba/services/tvbox_source.dart';

import 'support/fake_py_host.dart';

/// The shell is a host: EVERY card's `action` string goes to the source
/// verbatim — config panels, market cards, and any custom verbs. It never
/// enumerates or reinterprets an instruction.
void main() {
  test('action 原样交还源：method=action, args 首位是指令本身', () async {
    List<Object?>? seen;
    final host = FakePyHost(bodies: {
      'action': (args) {
        seen = args;
        return '{"ok":true}';
      },
    });
    final source = TvBoxSource(
      host: host,
      key: 'p|设置',
      path: 'csp_ConfigCAT',
      siteKey: '设置',
    );

    final reply = await source.action('网盘排序');

    expect(host.calls, ['action']);
    expect(seen, ['网盘排序']);
    expect(reply, {'ok': true});
    // Login/QR panels keep the call open while the user scans; the 25s host
    // budget must not fire in their face.
    expect(host.lastTimeout, greaterThan(const Duration(minutes: 10)));
  });

  test('英文源指令同样原样交还，不被改写', () async {
    List<Object?>? seen;
    final host = FakePyHost(bodies: {
      'action': (args) {
        seen = args;
        return '{}';
      },
    });
    final source = TvBoxSource(
      host: host,
      key: 'p|MDrive',
      path: 'csp_MyCloudCAT',
      siteKey: 'MDrive',
    );

    await source.action('quarkClean');

    expect(seen, ['quarkClean']);
  });

  test('源弹出自己的面板后空应答，也视为已交还', () async {
    final host = FakePyHost(bodies: {
      'action': (_) => '',
    });
    final source = TvBoxSource(host: host, key: 'p|设置', path: 'csp_ConfigCAT');

    final reply = await source.action('panSortShow');

    expect(host.calls, ['action']);
    expect(reply, isEmpty);
  });

  test('jar 的 action 返回 null（JSONObject.NULL）也视为已交还', () async {
    final host = FakePyHost(bodies: {
      'action': (_) => 'null',
    });
    final source = TvBoxSource(host: host, key: 'p|网盘', path: 'csp_ConfigCAT');

    final reply = await source.action('天翼网盘');

    expect(host.calls, ['action']);
    expect(reply, isEmpty);
  });

  test('首次面板因宿主临时状态失败时自动重试一次', () async {
    var attempts = 0;
    final host = FakePyHost(bodies: {
      'action': (_) {
        if (++attempts == 1) {
          throw const PyHostException('NullPointerException: getTheme()');
        }
        return '{}';
      },
    });
    final source = TvBoxSource(host: host, key: 'p|设置', path: 'csp_ConfigCAT');

    final reply = await source.action('网盘排序');

    expect(attempts, 2);
    expect(host.calls, ['action', 'action']);
    expect(reply, isEmpty);
  });

  test('源没有实现 action 时不抛错，返回 null', () async {
    final host = FakePyHost(bodies: {});
    final source = TvBoxSource(host: host, key: 'p|x', path: 'csp_X');

    final reply = await source.action('anything');

    expect(reply, isNull);
  });

  test('登录面板超过预算不报失败：超时视为已交还，且不重试', () async {
    // B站/UC/百度 login draw their own AlertDialog, which does not suspend
    // catvod's CallTimeout. The call unwinds 30 minutes later; that is a late
    // false alarm, not a source that refused the action.
    final host = FakePyHost(bodies: {
      'action': (_) => throw TimeoutException('面板超时'),
    });
    final source = TvBoxSource(host: host, key: 'p|设置', path: 'csp_ConfigCAT');

    final reply = await source.action('B站登录');

    expect(reply, isEmpty, reason: '超时是成功交还，不是失败');
    expect(host.calls, ['action'], reason: '超时不应触发重试');
  });

  test('市场卡片的 action 也原样交还源，壳子不枚举不代理', () async {
    // zip 直链、说明-URL、更新提示开关过去是壳子枚举代理的；纯壳子模式下
    // 这三类指令必须和网盘排序一样逐字送到源，由 Market.action() 自己处理。
    for (final raw in [
      'http://38.76.197.172:25252/仅供测试/小虎斑.zip/小虎斑.zip',
      '说明-https://hb.xn--yet24tmq1a.site/',
      '更新提示开关',
    ]) {
      List<Object?>? seen;
      final host = FakePyHost(bodies: {
        'action': (args) {
          seen = args;
          return 'null';
        },
      });
      final source = TvBoxSource(
        host: host,
        key: '测试|csp_MarketCAT',
        path: 'csp_MarketCAT',
        siteKey: '测试',
      );

      await source.action(raw);

      expect(host.calls, ['action'], reason: '$raw 应交由源处理');
      expect(seen, [raw], reason: '$raw 必须逐字送达，不能被改写');
    }
  });
}
