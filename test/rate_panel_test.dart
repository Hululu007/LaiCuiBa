import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/widgets/rate_panel.dart';

Widget _wrap(Widget child) => MaterialApp(
  home: Scaffold(
    backgroundColor: Colors.black,
    body: Center(child: child),
  ),
);

void main() {
  test('倍速档位固定且文案不带多余小数', () {
    expect(kPlaybackRateStops, [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]);
    expect(formatPlaybackRate(0.5), '0.5x');
    expect(formatPlaybackRate(0.75), '0.75x');
    expect(formatPlaybackRate(1.0), '1x');
    expect(formatPlaybackRate(1.5), '1.5x');
    expect(formatPlaybackRate(2.0), '2x');
    // 旧连续滑块留下的值吸附到最近的固定档位。
    expect(snapPlaybackRate(1.38), 1.5);
    expect(snapPlaybackRate(0.3), 0.5);
    expect(snapPlaybackRate(2.7), 2.0);
  });

  testWidgets('面板只列出固定档位，当前档位值与显示一致', (tester) async {
    await tester.pumpWidget(_wrap(RatePanel(rate: 1.0, onRate: (_) {})));
    final value = tester.widget<Text>(
      find.byKey(const ValueKey('player-rate-value')),
    );
    expect(value.data, '1x');
    for (final stop in kPlaybackRateStops) {
      expect(find.text(formatPlaybackRate(stop)), findsWidgets);
    }
    expect(find.textContaining('0.0x'), findsNothing);
    expect(find.textContaining('1.00x'), findsNothing);
  });

  testWidgets('点按滑块只产生固定档位，松手回调结束', (tester) async {
    final emitted = <double>[];
    var ends = 0;
    await tester.pumpWidget(
      _wrap(
        RatePanel(
          rate: 1.0,
          onRate: emitted.add,
          onRateEnd: () => ends++,
        ),
      ),
    );
    final slider = find.byKey(const ValueKey('player-rate-slider'));
    final rect = tester.getRect(slider);
    await tester.tapAt(Offset(rect.right - 24, rect.center.dy));
    await tester.pumpAndSettle();
    expect(emitted, [2.0]);
    expect(ends, 1);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('player-rate-value'))).data,
      '2x',
    );
  });

  testWidgets('拖动过程中逐档生效，松手前不结束', (tester) async {
    final emitted = <double>[];
    var ends = 0;
    await tester.pumpWidget(
      _wrap(
        RatePanel(
          rate: 1.0,
          onRate: emitted.add,
          onRateEnd: () => ends++,
        ),
      ),
    );
    final slider = find.byKey(const ValueKey('player-rate-slider'));
    final rect = tester.getRect(slider);
    final gesture = await tester.startGesture(
      Offset(rect.center.dx, rect.center.dy),
    );
    await tester.pump();
    await gesture.moveTo(Offset(rect.left + 20, rect.center.dy));
    await tester.pump();
    expect(emitted, isNotEmpty);
    expect(
      emitted.every(kPlaybackRateStops.contains),
      isTrue,
      reason: '拖动只能落在固定档位: $emitted',
    );
    expect(ends, 0, reason: '拖动中面板不应被收起');
    await gesture.up();
    await tester.pumpAndSettle();
    expect(ends, 1);
    expect(emitted.last, 0.5);
  });

  testWidgets('初始倍速不在档位上时对齐到最近档位', (tester) async {
    final emitted = <double>[];
    await tester.pumpWidget(
      _wrap(
        RatePanel(rate: 1.38, onRate: emitted.add, onRateEnd: () {}),
      ),
    );
    await tester.pump();
    expect(emitted, [1.5]);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('player-rate-value'))).data,
      '1.5x',
    );
  });
}
