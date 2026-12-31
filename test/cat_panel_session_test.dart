import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/cat_panel_session.dart';

void main() {
  test('网盘登录引导转发给已注册的 shell，未注册时安全忽略', () async {
    final session = CatPanelSession();
    addTearDown(session.dispose);

    await session.promptNetdiskLogin('登录失效');
    final messages = <String?>[];
    session.netdiskLoginShower = (message) async => messages.add(message);
    await session.promptNetdiskLogin('夸克登录状态失效，请前往【配置】站源重新扫码');
    expect(messages, ['夸克登录状态失效，请前往【配置】站源重新扫码']);
    await session.promptNetdiskLogin();
    expect(messages, ['夸克登录状态失效，请前往【配置】站源重新扫码', null]);
  });

  test('重试播放回调只在仍属于当前请求时被清除', () {
    final session = CatPanelSession();
    addTearDown(session.dispose);
    var first = 0;
    var second = 0;

    final firstToken = session.setPlaybackRetry(() => first++);
    final secondToken = session.setPlaybackRetry(() => second++);
    // 旧请求晚到的清理不能把新一集的重试回调清掉。
    session.clearPlaybackRetry(firstToken);
    session.invokePlaybackRetry();
    expect(second, 1);
    expect(first, 0);

    session.clearPlaybackRetry(secondToken);
    session.invokePlaybackRetry();
    expect(second, 1);

    session.setPlaybackRetry(() => first++);
    session.clearAllPlaybackRetry();
    session.invokePlaybackRetry();
    expect(first, 0);
  });

  test('markOpened 重置上一次同步错误', () {
    final session = CatPanelSession();
    addTearDown(session.dispose);
    session.markOpened('demo');
    expect(session.pendingSourceId, 'demo');
    expect(session.lastError, isNull);
  });

  test('面板密码与登录失效状态只在变化时通知', () {
    final session = CatPanelSession();
    addTearDown(session.dispose);
    var notified = 0;
    session.addListener(() => notified++);

    expect(session.panelAuthEnabled, isNull);
    expect(session.panelLoginRequired, isFalse);

    session.reportPanelAuthStatus(enabled: true, authenticated: false);
    expect(session.panelAuthEnabled, isTrue);
    // 状态接口报 authenticated:false 不代表刚被 401 拒绝，不据此标登录失效。
    expect(session.panelLoginRequired, isFalse);
    expect(notified, 1);

    session.reportPanelAuthStatus(enabled: true, authenticated: false);
    expect(notified, 1, reason: '状态没变不应重复通知');

    session.reportPanelLoginRequired();
    expect(session.panelLoginRequired, isTrue);
    expect(notified, 2);
    session.reportPanelLoginRequired();
    expect(notified, 2);

    session.reportPanelAuthStatus(enabled: true, authenticated: true);
    expect(session.panelLoginRequired, isFalse);
    expect(notified, 3);
  });

  test('备份恢复回调随会话注册与释放', () async {
    final session = CatPanelSession();
    var restored = 0;
    session.onBackupRestored = () async => restored++;
    session.notifyBackupRestored();
    await Future<void>.delayed(Duration.zero);
    expect(restored, 1);
    session.dispose();
    session.notifyBackupRestored();
    await Future<void>.delayed(Duration.zero);
    expect(restored, 1);
  });

  test('直链不兼容站点按 sourceId + siteKey 记忆，可整体清除', () {
    final session = CatPanelSession();
    addTearDown(session.dispose);
    expect(session.isDirectPlaySite('src-a', 'nodejs_a'), isFalse);
    session.markDirectPlaySite('src-a', 'nodejs_a');
    expect(session.isDirectPlaySite('src-a', 'nodejs_a'), isTrue);
    // 另一份源或另一个站点不能被连带跳过 /play。
    expect(session.isDirectPlaySite('src-b', 'nodejs_a'), isFalse);
    expect(session.isDirectPlaySite('src-a', 'nodejs_b'), isFalse);
    session.clearDirectPlaySites();
    expect(session.isDirectPlaySite('src-a', 'nodejs_a'), isFalse);
  });

  test('isCatPlayIncompatible 只在源不兼容信号上返回 true', () {
    expect(isCatPlayIncompatible(404, {'error': 'no such vod'}), isTrue);
    expect(isCatPlayIncompatible(404, null), isTrue);
    expect(isCatPlayIncompatible(200, {'error': 'unknown action'}), isTrue);
    expect(isCatPlayIncompatible(400, {'message': 'Unknown action'}), isTrue);
    expect(isCatPlayIncompatible(200, {'error': 'unsupported action'}), isTrue);
    // 登录失效绝不回退。
    expect(
      isCatPlayIncompatible(401, {'code': 'PANEL_LOGIN_REQUIRED'}),
      isFalse,
    );
    expect(isCatPlayIncompatible(401, null), isFalse);
    expect(
      isCatPlayIncompatible(200, {'code': 'PANEL_LOGIN_REQUIRED'}),
      isFalse,
    );
    // 5xx 与超时（无状态码）绝不回退。
    expect(isCatPlayIncompatible(500, {'error': 'no such vod'}), isFalse);
    expect(isCatPlayIncompatible(503, {'error': 'unknown action'}), isFalse);
    expect(isCatPlayIncompatible(null, null), isFalse);
    // 正常成功或无信息响应不算不兼容。
    expect(isCatPlayIncompatible(200, {}), isFalse);
    expect(
      isCatPlayIncompatible(200, {'url': 'https://cdn.example/a.m3u8'}),
      isFalse,
    );
  });
}
