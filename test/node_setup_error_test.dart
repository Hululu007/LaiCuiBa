import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/node_channel.dart';

void main() {
  group('nodeSetupReason', () {
    test('把原生 PlatformException(NODE, ...) 翻成人话', () {
      final raw = PlatformException(
        code: 'NODE',
        message: '还没有安装 Node.js 运行环境',
      );
      expect(nodeSetupReason(raw), nodeMissingNotice);
      // 反证：原文绝不能继续漏到界面上。
      expect(nodeSetupReason(raw), isNot(contains('PlatformException')));
    });

    test('架构不支持走单独的说明', () {
      expect(
        nodeSetupReason(
          PlatformException(code: 'NODE', message: '没有对应的 Node.js'),
        ),
        nodeUnsupportedNotice,
      );
    });

    test('其它异常原样不归类，交给调用方保留自己的措辞', () {
      expect(nodeSetupReason(PlatformException(code: 'HTTP', message: '500')), isNull);
      expect(nodeSetupReason('SocketException: Connection refused'), isNull);
      expect(nodeSetupReason(Exception('json decode failed')), isNull);
      expect(nodeSetupReason(null), isNull);
    });

    test('只有归一化后的文案才被认作安装引导', () {
      expect(isNodeSetupError(nodeMissingNotice), isTrue);
      expect(isNodeSetupError(nodeUnsupportedNotice), isTrue);
      expect(isNodeSetupError('PlatformException(NODE, ...)'), isFalse);
      expect(isNodeSetupError(null), isFalse);
    });
  });
}
