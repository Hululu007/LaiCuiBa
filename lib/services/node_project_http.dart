import 'dart:async';
import 'dart:io';

/// 探测本机项目的某个监听端口是否真的能提供登记的输出路径。
///
/// 守护型项目（如自带自更新面板的项目）常在同一个进程里先监听面板端口，
/// 再由子进程监听业务端口；只取「第一个监听端口」会把面板当成 M3U 出口，
/// 导致自动注入的直播源返回 404。对候选端口逐个请求 `127.0.0.1:<port><path>`，
/// 只有返回 2xx/3xx 的才是真正的输出端口。
Future<bool> nodeProjectPathReachable(int port, String path) async {
  if (port <= 0 || port > 65535 || !path.startsWith('/')) return false;
  final client = HttpClient()
    ..connectionTimeout = const Duration(milliseconds: 500);
  try {
    final request = await client
        .getUrl(Uri(host: '127.0.0.1', port: port, path: path))
        .timeout(const Duration(milliseconds: 700));
    final response = await request.close().timeout(
      const Duration(milliseconds: 900),
    );
    await response.drain<void>().timeout(const Duration(milliseconds: 900));
    return response.statusCode >= 200 && response.statusCode < 400;
  } on Object {
    return false;
  } finally {
    client.close();
  }
}
