import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/services/player/gesture_position.dart';
import 'package:lai_cui_ba/ui/widgets/picture_gesture_area.dart';

void main() {
  test('1.1.9 播放手势位置：左右半边映射与拖动方向', () {
    expect(
      gestureTargetFor('volumeLeft', left: true),
      PlayerGestureTarget.volume,
    );
    expect(
      gestureTargetFor('volumeLeft', left: false),
      PlayerGestureTarget.brightness,
    );
    expect(
      gestureTargetFor('brightnessLeft', left: true),
      PlayerGestureTarget.brightness,
    );
    expect(
      gestureTargetFor('brightnessLeft', left: false),
      PlayerGestureTarget.volume,
    );

    expect(dragVolume(100, -100), greaterThan(100));
    expect(dragVolume(100, 100), lessThan(100));
    expect(dragVolume(150, -1000), 150);
    expect(dragBrightness(0, -100), greaterThan(0));
    expect(dragBrightness(0, 100), lessThan(0));
    expect(dragBrightness(-100, 1000), -100);
  });

  testWidgets('竖向拖动按按下时的左右半边回报，跨中线不换目标', (tester) async {
    final drags = <PictureVerticalDrag>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox.expand(
            child: PictureGestureArea(
              onTap: () {},
              onScroll: (_) {},
              onLongPressStart: () {},
              onLongPressEnd: () {},
              onVerticalDrag: drags.add,
            ),
          ),
        ),
      ),
    );

    var gesture = await tester.startGesture(const Offset(100, 200));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    // 拖过中线，仍按按下时的左半边算。
    await gesture.moveBy(const Offset(700, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(drags, isNotEmpty);
    expect(drags.every((d) => d.left), isTrue);
    expect(drags.any((d) => d.dy < 0), isTrue);

    drags.clear();
    gesture = await tester.startGesture(const Offset(700, 200));
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(drags, isNotEmpty);
    expect(drags.every((d) => !d.left), isTrue);
    expect(drags.any((d) => d.dy > 0), isTrue);
  });
}
