import 'package:flutter/material.dart';

import '../../core/theme.dart';
import 'player_panel_chrome.dart';

/// 播放页「倍速」滑块的可选档位（x）。
///
/// 只在这些常见档位间吸附：不用在 0.5x–2x 之间拖出 1.38x 这类难以复现
/// 的值，刻度文字也能真正落在对应的滑块位置上。
const List<double> kPlaybackRateStops = [
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  2.0,
];

/// 倍速文案：整数档不带小数（1x、2x），其余档保留最短小数（0.75x、1.25x）。
String formatPlaybackRate(double rate) {
  if (rate == rate.roundToDouble()) return '${rate.round()}x';
  return '${rate.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '')}x';
}

/// 离 [rate] 最近的固定档位下标。
int playbackRateStopIndex(double rate) {
  var best = 0;
  for (var i = 1; i < kPlaybackRateStops.length; i++) {
    if ((rate - kPlaybackRateStops[i]).abs() <
        (rate - kPlaybackRateStops[best]).abs()) {
      best = i;
    }
  }
  return best;
}

/// 把任意倍速吸附到最近的固定档位。
double snapPlaybackRate(double rate) =>
    kPlaybackRateStops[playbackRateStopIndex(rate)];

/// 播放页底栏「倍速」按钮弹出的面板。
///
/// 滑块只在 [kPlaybackRateStops] 的固定档位间拖动吸附：拖动过程中逐档生效
/// 但面板不收起，松手才通过 [onRateEnd] 通知播放页收起；下面一行刻度与
/// 各档位一一对应。
class RatePanel extends StatefulWidget {
  const RatePanel({
    super.key,
    required this.rate,
    required this.onRate,
    this.onRateEnd,
  });

  final double rate;
  final ValueChanged<double> onRate;

  /// 拖动/点选结束时回调一次，播放页据此收起面板。
  final VoidCallback? onRateEnd;

  @override
  State<RatePanel> createState() => _RatePanelState();
}

class _RatePanelState extends State<RatePanel> {
  late int _index = playbackRateStopIndex(widget.rate);
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    // 当前倍速不在固定档位上（旧版连续滑块留下的值，或 mpv.conf 里的
    // speed）时，先对齐到最近档位，保证显示与实际速度一致。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final snapped = kPlaybackRateStops[_index];
      if ((widget.rate - snapped).abs() > 1e-4) widget.onRate(snapped);
    });
  }

  @override
  void didUpdateWidget(covariant RatePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 拖动中 mpv 回传的中间倍速不能把滑块拽回去；松手或外部改倍速时才同步。
    if (_dragging || widget.rate == oldWidget.rate) return;
    final next = playbackRateStopIndex(widget.rate);
    if (next != _index) _index = next;
  }

  void _onChanged(double value) {
    final next = value.round().clamp(0, kPlaybackRateStops.length - 1);
    if (next == _index) return;
    setState(() => _index = next);
    widget.onRate(kPlaybackRateStops[next]);
  }

  void _onChangeEnd(double value) {
    _dragging = false;
    final next = value.round().clamp(0, kPlaybackRateStops.length - 1);
    if (next != _index) {
      setState(() => _index = next);
      widget.onRate(kPlaybackRateStops[next]);
    }
    widget.onRateEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final selected = kPlaybackRateStops[_index];
    return PlayerPanelShell(
      width: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
            child: Text(
              formatPlaybackRate(selected),
              key: const ValueKey('player-rate-value'),
              style: const TextStyle(
                fontSize: LcbType.hero,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: LcbColors.primary,
              inactiveTrackColor: const Color(0x44FFFFFF),
              thumbColor: Colors.white,
              overlayShape: SliderComponentShape.noOverlay,
              trackHeight: 3,
              tickMarkShape: const RoundSliderTickMarkShape(tickMarkRadius: 1.5),
              activeTickMarkColor: const Color(0x99FFFFFF),
              inactiveTickMarkColor: const Color(0x55FFFFFF),
            ),
            child: Slider(
              key: const ValueKey('player-rate-slider'),
              value: _index.toDouble(),
              min: 0,
              max: (kPlaybackRateStops.length - 1).toDouble(),
              divisions: kPlaybackRateStops.length - 1,
              onChangeStart: (_) => _dragging = true,
              onChanged: _onChanged,
              onChangeEnd: _onChangeEnd,
            ),
          ),
          Padding(
            // ignore: prefer_const_constructors
            padding: EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (var i = 0; i < kPlaybackRateStops.length; i++)
                  // 窄屏或放大字号时按档位等宽缩放，避免刻度文字互相挤压溢出。
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        formatPlaybackRate(kPlaybackRateStops[i]),
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: LcbType.micro,
                          fontWeight: i == _index
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: i == _index
                              ? Colors.white
                              : LcbColors.quietLabel,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          // ignore: prefer_const_constructors
          PanelNote(
            '拖动滑块调倍速。播放时长按画面临时用 2x，可在 设置 > 播放 > 长按倍速 里改。',
          ),
        ],
      ),
    );
  }
}
