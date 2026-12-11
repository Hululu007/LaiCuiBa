import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/market_action.dart';

void main() {
  test('空 action 是普通卡片', () {
    expect(parseMarketAction(null).kind, MarketActionKind.none);
    expect(parseMarketAction('  ').kind, MarketActionKind.none);
  });

  test('zip 直链识别为本地更新，保留原地址', () {
    const url = 'http://38.76.197.172:25252/仅供测试/小虎斑.zip/小虎斑.zip';
    final action = parseMarketAction(url);
    expect(action.kind, MarketActionKind.localUpdate);
    expect(action.value, url);
  });

  test('大写的 HTTPS zip 链接同样识别', () {
    final action = parseMarketAction('HTTPS://example.com/a.zip');
    expect(action.kind, MarketActionKind.localUpdate);
  });

  test('说明-前缀识别为打开网站，剥掉前缀', () {
    final action = parseMarketAction('说明-https://hb.xn--yet24tmq1a.site/');
    expect(action.kind, MarketActionKind.website);
    expect(action.value, 'https://hb.xn--yet24tmq1a.site/');
  });

  test('说明-后为空不当作网站', () {
    expect(parseMarketAction('说明-  ').kind, MarketActionKind.none);
  });

  test('更新提示开关识别为开关动作', () {
    expect(parseMarketAction('更新提示开关').kind, MarketActionKind.noticeToggle);
  });

  test('普通 http 影视地址不是 zip 更新', () {
    final action = parseMarketAction('https://example.com/detail.html');
    expect(action.kind, MarketActionKind.none);
  });

  test('市场包完整地址（目录地址 + 文件名）识别为本地更新', () {
    const url =
        'http://103.205.254.65:25252/仅供测试/小虎斑.zip/小虎斑.zip';
    final action = parseMarketAction(url);
    expect(action.kind, MarketActionKind.localUpdate);
    expect(action.value, url);
  });

  test('市场包文件名还原百分号编码的中文', () {
    final uri = Uri.parse(
      'http://103.205.254.65:25252/仅供测试/%E5%B0%8F%E8%99%8E%E6%96%91.zip/'
      '%E5%B0%8F%E8%99%8E%E6%96%91.zip',
    );
    expect(marketDownloadName(uri), '小虎斑.zip');
    expect(marketDownloadName(Uri.parse('http://x/a.zip')), 'a.zip');
  });

  test('还原服务端未百分号编码的中文 Location', () {
    expect(decodeMarketLocation('ä»ä¾æµè¯'), '仅供测试');
    expect(
      decodeMarketLocation('/%E4%BB%85%E4%BE%9B%E6%B5%8B%E8%AF%95/a.zip'),
      '/%E4%BB%85%E4%BE%9B%E6%B5%8B%E8%AF%95/a.zip',
    );
  });

  test('跳转地址支持绝对路径与相对路径，并做 IDNA 规范化', () {
    final current = Uri.parse(
      'http://38.76.197.172:25252/仅供测试/小虎斑.zip/小虎斑.zip',
    );
    final absolute = marketRedirectUri(
      current,
      'http://hb.小虎斑.site:25252/a.zip',
    );
    expect(absolute.host, 'hb.xn--yet24tmq1a.site');

    final relative = marketRedirectUri(current, '/pkg/other.zip');
    expect(relative.toString(), 'http://38.76.197.172:25252/pkg/other.zip');
  });
}
