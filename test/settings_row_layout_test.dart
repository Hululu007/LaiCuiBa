import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lai_cui_ba/ui/widgets/settings_row_layout.dart';

void main() {
  testWidgets('行宽会限制右侧值的最大宽度，长值单行省略且标题不换行', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: SettingsRowLayout(
              builder: (context, valueMaxWidth) => Row(
                children: [
                  const Expanded(
                    child: Text(
                      '很长的设置项标题，用来确认不会被右侧值挤到换行',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: valueMaxWidth),
                    child: const Text(
                      'https://very-long-mirror.example.com/some/very/long/path',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    final valueWidth = tester
        .getSize(
          find.text('https://very-long-mirror.example.com/some/very/long/path'),
        )
        .width;
    expect(
      valueWidth,
      lessThanOrEqualTo(300 * kSettingsRowValueMaxFraction + 0.01),
    );
    final titleSize = tester.getSize(find.text('很长的设置项标题，用来确认不会被右侧值挤到换行'));
    expect(titleSize.height, lessThan(40));
  });
}
