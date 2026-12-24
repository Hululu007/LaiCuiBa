import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/runtime_paths.dart';
import 'package:lai_cui_ba/services/widgets/widget_runtime.dart';

/// 只读写 Widget.storage 的最小脚本：`set` 参数非空时写入，否则读取。
const _storageProbe = '''
var WidgetMetadata = {
  id: 'test.storage.probe',
  title: '存储探针',
  modules: [{ id: 'probe', title: '探针', functionName: 'probe', type: 'media_list', params: [] }]
};
async function probe(params) {
  if (params && params.set !== undefined) {
    Widget.storage.set('site', params.set);
  }
  var value = Widget.storage.get('site', 'missing');
  return [{ id: 'probe', title: String(value), mediaType: 'movie' }];
}
''';

void main() {
  test('宿主源码读取 LCB_WIDGET_STORAGE 环境变量', () {
    final host = File('assets/runtime/node/widget_host.js').readAsStringSync();
    expect(host, contains('LCB_WIDGET_STORAGE'));
    expect(host, contains('widget_storage'));
  });

  test('Widget.storage 跨进程落到 widget_storage.json', () async {
    final runtime = RuntimePaths.resolve();
    if (runtime == null || !runtime.widgetAvailable) return;

    final tempDir = await Directory.systemTemp.createTemp('lcb-widget-storage');
    addTearDown(() => tempDir.delete(recursive: true));
    final storagePath = '${tempDir.path}/widget_storage.json';
    final script = File('${tempDir.path}/probe.js')
      ..writeAsStringSync(_storageProbe);

    final first = WidgetRuntime(
      nodePath: runtime.node,
      hostScript: runtime.widgetHost,
      storagePath: storagePath,
    );
    addTearDown(() => first.dispose());
    final saved = await first.load(script.path, 'probe', {'set': '示例站点'});
    expect(saved.items.single['title'], '示例站点');
    expect(File(storagePath).existsSync(), isTrue);
    expect(jsonDecode(File(storagePath).readAsStringSync()), {'site': '示例站点'});

    // 第二个宿主进程读同一路径，证明不是只留在内存里。
    final second = WidgetRuntime(
      nodePath: runtime.node,
      hostScript: runtime.widgetHost,
      storagePath: storagePath,
    );
    addTearDown(() => second.dispose());
    final restored = await second.load(script.path, 'probe', {});
    expect(restored.items.single['title'], '示例站点');

    // 没有配置路径时退回纯内存：读不到落盘值，也不报错。
    final memoryOnly = WidgetRuntime(
      nodePath: runtime.node,
      hostScript: runtime.widgetHost,
    );
    addTearDown(() => memoryOnly.dispose());
    final fallback = await memoryOnly.load(script.path, 'probe', {});
    expect(fallback.items.single['title'], 'missing');
  });
}
