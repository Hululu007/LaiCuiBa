import 'package:flutter_test/flutter_test.dart';
import 'package:lai_cui_ba/ui/widgets/focus_ring.dart';

void main() {
  test('平台默认：Android(TV) 画框，桌面不画', () {
    // 测试宿主是 Windows，属于桌面，默认不画框。
    expect(focusRingVisibleByPlatform(), isFalse,
        reason: 'CI/本机测试跑在桌面，应命中「桌面不画框」分支');
  });

  test('显式覆盖优先于平台默认值', () {
    expect(showFocusRing(true), isTrue);
    expect(showFocusRing(false), isFalse);
    expect(showFocusRing(null), focusRingVisibleByPlatform());
  });
}
