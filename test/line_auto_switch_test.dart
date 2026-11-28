import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/player/line_auto_switch.dart';

void main() {
  group('失败自动换线路', () {
    test('按顺序挑没试过的下一条，不重挑当前线路', () {
      final attempts = LineAutoSwitch();
      attempts.markTried(0);
      expect(attempts.next(0, 3), 1);

      attempts.markTried(1);
      expect(attempts.next(1, 3), 2);
    });

    test('末条线路之后绕回开头，仍跳过试过的', () {
      final attempts = LineAutoSwitch()
        ..markTried(2)
        ..markTried(0);
      expect(attempts.next(2, 3), 1);
    });

    test('全试完就停下来，不在两条坏线路之间来回跳', () {
      final attempts = LineAutoSwitch()
        ..markTried(0)
        ..markTried(1)
        ..markTried(2);
      expect(attempts.next(0, 3), isNull);
      expect(attempts.next(2, 3), isNull);
      expect(attempts.triedCount, 3);
    });

    test('只有一条线路时没有可换的', () {
      final attempts = LineAutoSwitch()..markTried(0);
      expect(attempts.next(0, 1), isNull);
      expect(attempts.next(0, 0), isNull);
    });

    test('用户手动重新选线路会重置尝试表', () {
      final attempts = LineAutoSwitch()
        ..markTried(0)
        ..markTried(1)
        ..markTried(2);
      expect(attempts.next(0, 3), isNull);

      attempts.reset();
      expect(attempts.triedCount, 0);
      expect(attempts.tried, isEmpty);
      expect(attempts.next(2, 3), 0);
    });
  });
}
