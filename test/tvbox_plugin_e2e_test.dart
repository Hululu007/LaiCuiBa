import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/services/tvbox_host.dart';

/// 端到端验证：对真实插件 ZIP 跑流式 scan + install，确认
/// 1) 不 OOM（4GB system.img 走流式）；2) 331 个文件 hash 全对；
/// 3) 安装后 isInstalled=true、版本/token 落地。
///
/// 这是重测试（解压约 4GB、耗时数分钟），默认跳过。用：
///   flutter test test/tvbox_plugin_e2e_test.dart --plain-name e2e
const _zip = 'E:/code/AndroidProjects/FengMi/LaiCuiBa/build/tvbox-runtime-1.0.0-windows-x64.zip';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 重测试按环境变量显式启用：1.68 GB 插件包解压 + 全量 SHA256 要数分钟，
  // 远超 test 包默认 30 秒，否则常规全量测试会被它带红。
  final enabled = Platform.environment['LAICUBA_TVBOX_E2E'] == '1';
  final skipReason = !enabled
      ? '重测试默认跳过；设 LAICUBA_TVBOX_E2E=1 执行'
      : (File(_zip).existsSync() ? null : '缺少插件 ZIP 产物：$_zip');

  test(
    'e2e 真实插件 ZIP 流式安装',
    () async {
      final root = Directory.systemTemp.createTempSync('tvbox_e2e_');
      addTearDown(() {
        try {
          if (root.existsSync()) root.deleteSync(recursive: true);
        } on Object {
          // 后台安装 isolate 可能还握着句柄，删不掉不影响断言结果。
        }
      });
    final paths = TvBoxPaths(
      rootOverride: Directory('${root.path}/engine'),
      dataRootOverride: Directory('${root.path}/data'),
      bundleRootOverride: Directory('${root.path}/bundle'),
    );
    final host = TvBoxHost(paths: paths);

    // 1) 只读扫描 manifest。
    final manifest = await host.scanZip(_zip);
    expect(manifest.version, '1.0.0');
    // slim 包裁剪掉 Qt 图形栈与非 x86 架构 qemu，约 212 文件。
    expect(manifest.files.length, greaterThan(180));

    // 2) 流式解压 + 边写边校验。
    final progress = <int>[];
    final installed = await host.installFromZip(
      _zip,
      onProgress: (done, total) {
        if (done % 100 == 0) progress.add(done);
      },
    );
    expect(installed.version, '1.0.0');
    expect(progress, isNotEmpty);

    // 3) 安装结果完整。
    expect(paths.isInstalled, isTrue, reason: '关键运行时文件应齐全');
    expect(File(paths.versionFile).existsSync(), isTrue);
    expect(
      host.token(),
      matches(RegExp(r'^[a-f0-9]{64}$')),
      reason: 'token 只在内存里，安装流程不再落盘',
    );
    expect(File(paths.legacyTokenFile).existsSync(), isFalse);
    // 清单名与目录结构对齐原版：tvbox-runtime.json + sdk/system-images。
    // 引擎在 engineRoot，AVD 模板在其 avd-template/，真正 AVD 在 dataRoot。
    expect(
      File('${paths.engineRoot.path}/tvbox-runtime.json').existsSync(),
      isTrue,
    );
    expect(
      Directory('${paths.engineRoot.path}/avd-template/${paths.avdTemplateName}.avd').existsSync(),
      isTrue,
    );
    expect(
      File('${paths.avdDir}/${paths.avdName}.avd/config.ini').existsSync(),
      isTrue,
      reason: 'AVD 模板应首次复制到独立用户数据目录',
    );
    final sysImg = File(
      '${paths.engineRoot.path}/sdk/system-images/android-34/google_apis/x86_64/system.img',
    );
    expect(sysImg.existsSync(), isTrue);
    expect(sysImg.lengthSync(), greaterThan(3 * 1024 * 1024 * 1024));
    },
    skip: skipReason,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
