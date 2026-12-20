import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../services/player/volume_step.dart' show maxVolume;
import 'glass_surface.dart';
import 'shell_bottom_nav.dart';
import 'remote_focusable.dart';

/// 播放页底部那条悬浮控制条，完全照用户给的原版全屏截图排：
///
/// * 一根细进度条在上，紫色已播 + 白色滑块；
/// * 下一行左边是 `01:41 / 48:25` 加 上一集 / 快退10 / 播放暂停 / 快进10 / 下一集；
/// * 右边是一排操作按钮：倍速 / 字幕 / 比例 / 画面 / 信息 / 投屏 / 选集 /
///   画中画 / 音量 / 全屏，按「播放页按钮样式」显示文字或图标。
///
/// 原版没有「轨道」按钮，也没有片头胶囊；这两件事分别放在画面面板和右键进度条里。
/// 弹幕开关也已从底栏拿掉：横屏时长显示到 `01:31:00` 这种带时分秒的长串后，
/// 多一个按钮就会把滚动栏最边上的图标挤出可视区；弹幕仍由设置页配置、播放页渲染。
/// 缓冲转圈同样不画：media_kit 的 buffering 事件在部分源上播放全程都报 true，
/// 一圈转个不停还把右侧滚动栏里的字幕键挤出可视区。播放/暂停键与进度条已经
/// 是足够的播放态反馈，诊断面板仍会记录原始 buffering 值。不要再加回来。
/// 竖屏按「只留常用」收起：上一集、投屏、比例、画面、信息不显示；桌面端保持原版一排。
class PlayerBar extends StatelessWidget {
  const PlayerBar({
    super.key,
    required this.playing,
    required this.position,
    required this.duration,
    this.live = false,
    required this.rate,
    required this.visible,
    required this.onTogglePlay,
    required this.onSeekStart,
    required this.onSeekEnd,
    required this.onSeekChanged,
    required this.onRatePanel,
    required this.rateOpen,
    required this.onSubtitle,
    required this.subtitleOpen,
    required this.onDanmaku,
    required this.danmakuOn,
    required this.danmakuAsking,
    required this.onAspect,
    required this.aspectOpen,
    required this.onPicture,
    required this.pictureOpen,
    required this.onInfo,
    required this.infoOpen,
    required this.onEpisodes,
    required this.episodesOpen,
    required this.episodeCount,
    required this.onSkipPanel,
    this.onTracks,
    this.tracksOpen = false,
    this.onNext,
    this.onPrev,
    this.onBack10,
    this.onForward10,
    this.onCast,
    this.casting = false,
    this.onMiniWindow,
    this.onFullScreen,
    this.miniWindow = false,
    this.fullScreen = false,
    this.volume = 100,
    this.onVolumeChanged,
    this.iconMode = false,
    this.bottomInset = 0,
  });

  final bool playing;
  final Duration position;
  final Duration duration;

  /// 直播没有时间轴：进度条不可拖，时间位显示「直播中」，±10 秒按钮收起。
  final bool live;
  final double rate;
  final bool visible;
  final VoidCallback onTogglePlay;
  final VoidCallback onSeekStart;
  final VoidCallback onSeekEnd;
  final ValueChanged<double> onSeekChanged;

  /// 倍速：原版是右上角那一排里的小图标，点开给几档。
  final VoidCallback onRatePanel;
  final bool rateOpen;
  final VoidCallback onSubtitle;
  final bool subtitleOpen;
  final VoidCallback onDanmaku;
  final bool danmakuOn;
  final bool danmakuAsking;

  /// 轨道（线路/画质/声音）保留参数兼容旧调用，但按钮已经移进画面面板。
  final VoidCallback? onTracks;
  final bool tracksOpen;

  final VoidCallback onAspect;
  final bool aspectOpen;
  final VoidCallback onPicture;
  final bool pictureOpen;
  final VoidCallback onInfo;
  final bool infoOpen;
  final VoidCallback onEpisodes;
  final bool episodesOpen;
  final int episodeCount;

  /// 右键（或长按）进度条打开本剧片头片尾；原版底栏没有这个按钮。
  final VoidCallback onSkipPanel;

  final VoidCallback? onNext;
  final VoidCallback? onPrev;
  final VoidCallback? onBack10;
  final VoidCallback? onForward10;
  final VoidCallback? onCast;
  final bool casting;
  final VoidCallback? onMiniWindow;
  final VoidCallback? onFullScreen;
  final bool miniWindow;
  final bool fullScreen;

  /// 音量滑杆：原版底栏确实有，滚轮调音量的做法只是我们早先的误判。
  final double volume;
  final ValueChanged<double>? onVolumeChanged;

  /// player_buttons 设置：原版截图是图标，所以默认应走图标；文字只是可选项。
  final bool iconMode;

  /// 系统导航栏压在画面上的高度（`MediaQuery.viewPadding.bottom`）。
  ///
  /// 播放页是独立全屏路由，没有 SafeArea 兜底；Android 默认 edgeToEdge，竖屏
  /// 时系统导航栏就浮在画面最下面，原来只留 12 的边距，进度条和那一排按钮正好
  /// 缩进导航栏底下（用户反馈：竖屏底栏被导航栏遮挡）。沉浸全屏时这个值自然
  /// 是 0，横屏不会多出一截空白。
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final totalMs = duration.inMilliseconds;
    final value = totalMs <= 0
        ? 0.0
        : (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
    final glass = StoreScope.maybeOf(context)?.settings.liquidGlass ?? false;
    final viewWidth = MediaQuery.sizeOf(context).width;
    final phone = shellUsesBottomNav(viewWidth);
    final timeStyle = TextStyle(
      fontSize: phone ? 10.5 : 11.5,
      color: const Color(0xFFDDDDDD),
    );
    // 固定时间槽位：时长从 00:00:00 加载成 01:31:00 时宽度不变，右侧按钮栏不抖。
    final clockSlot = live
        ? Text('直播中', style: timeStyle)
        : SizedBox(
            width: _timeSlotWidth(timeStyle),
            child: Text(
              '${_fmt(position)} / ${_fmt(duration)}',
              style: timeStyle,
              overflow: TextOverflow.clip,
            ),
          );

    return AnimatedOpacity(
      opacity: visible ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      child: IgnorePointer(
        ignoring: !visible,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: LcbGlassSurface(
            enabled: glass,
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(LcbRadius.panel),
            child: Container(
              margin: EdgeInsets.fromLTRB(
                phone ? 12 : 20,
                0,
                phone ? 12 : 20,
                (phone ? 12 : 20) + bottomInset,
              ),
              padding: EdgeInsets.fromLTRB(phone ? 12 : 18, 8, phone ? 12 : 18, 10),
              // Desktop keeps the original 80%-of-window bar. A phone has no
              // room for a 480px minimum, so let it use the full safe width.
              constraints: BoxConstraints(
                minWidth: phone ? 0 : 480,
                maxWidth: phone
                    ? viewWidth - 24
                    : math.min(viewWidth * 0.8, 1600),
              ),
              decoration: BoxDecoration(
                color: glass
                    ? const Color(0x991A1A20)
                    : const Color(0xCC1A1A20),
                borderRadius: BorderRadius.circular(LcbRadius.panel),
              ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 22,
                  // 直播的"进度"只是实时流滑动窗口，mpv 报的 duration 会随
                  // 分片滚动、position 会回到零；让它显示成可拖的时间条只会
                  // 让人以为播到头又重播。这里留一根静态细线，不接 seek。
                  child: live
                      ? Center(
                          child: Container(
                            height: 3,
                            decoration: BoxDecoration(
                              color: const Color(0x66FFFFFF),
                              borderRadius: BorderRadius.circular(LcbRadius.hairline),
                            ),
                          ),
                        )
                      : Tooltip(
                          message: '右键设置本剧片头片尾',
                          waitDuration: const Duration(milliseconds: 800),
                          child: GestureDetector(
                            onSecondaryTap: onSkipPanel,
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 5,
                                ),
                                overlayShape: SliderComponentShape.noOverlay,
                                activeTrackColor: LcbColors.primary,
                                inactiveTrackColor: const Color(0x66FFFFFF),
                                thumbColor: Colors.white,
                              ),
                              child: Slider(
                                value: value,
                                onChangeStart: totalMs <= 0
                                    ? null
                                    : (_) => onSeekStart(),
                                onChanged: totalMs <= 0 ? null : onSeekChanged,
                                onChangeEnd: totalMs <= 0
                                    ? null
                                    : (_) => onSeekEnd(),
                              ),
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: 3),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (live)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: Color(0xFF4CAF50),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        clockSlot,
                        SizedBox(width: phone ? 8 : 14),
                        // 竖屏用「选集」面板回到上一集，底栏不再并排塞两个切集键。
                        if (onPrev != null && !phone) ...[
                          _RoundButton(
                            key: const ValueKey('player-prev'),
                            icon: Icons.skip_previous,
                            onTap: onPrev,
                            compact: phone,
                          ),
                          const SizedBox(width: 2),
                        ],
                        if (!live) ...[
                          _RoundButton(
                            key: const ValueKey('player-back-10'),
                            icon: Icons.replay_10,
                            onTap: onBack10,
                            compact: phone,
                          ),
                          const SizedBox(width: 2),
                        ],
                        _RoundButton(
                          key: const ValueKey('player-play-pause'),
                          icon: playing ? Icons.pause : Icons.play_arrow,
                          onTap: onTogglePlay,
                          compact: phone,
                        ),
                        if (!live) ...[
                          const SizedBox(width: 2),
                          _RoundButton(
                            key: const ValueKey('player-forward-10'),
                            icon: Icons.forward_10,
                            onTap: onForward10,
                            compact: phone,
                          ),
                        ],
                        if (onNext != null) ...[
                          const SizedBox(width: 2),
                          _RoundButton(
                            key: const ValueKey('player-next'),
                            icon: Icons.skip_next,
                            onTap: onNext,
                            compact: phone,
                          ),
                        ],
                      ],
                    ),
                    // The right-hand icon rail scrolls from the end. Without a
                    // dedicated gutter its left edge (volume slider) sits right
                    // against the next-episode button on a phone.
                    if (phone) const SizedBox(width: 10),
                    Expanded(
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(
                          context,
                        ).copyWith(scrollbars: false),
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          reverse: true,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              _BarButton(
                                key: const ValueKey('player-rate'),
                                label: '倍速',
                                icon: Icons.speed,
                                active: rateOpen || rate != 1.0,
                                onTap: onRatePanel,
                                iconMode: iconMode,
                              ),
                              const SizedBox(width: 4),
                              _BarButton(
                                key: const ValueKey('player-subtitle'),
                                label: '字幕',
                                icon: Icons.closed_caption,
                                active: subtitleOpen,
                                onTap: onSubtitle,
                                iconMode: iconMode,
                              ),
                              // 竖屏只留常用项：比例/画面/信息/投屏在手机上
                              // 收起，桌面原版那一排保持不变。
                              if (!phone) ...[
                                const SizedBox(width: 4),
                                _BarButton(
                                  key: const ValueKey('player-aspect'),
                                  label: '比例',
                                  icon: Icons.aspect_ratio,
                                  active: aspectOpen,
                                  onTap: onAspect,
                                  iconMode: iconMode,
                                ),
                                const SizedBox(width: 4),
                                _BarButton(
                                  key: const ValueKey('player-picture'),
                                  label: '画面',
                                  icon: Icons.tune,
                                  active: pictureOpen,
                                  onTap: onPicture,
                                  iconMode: iconMode,
                                ),
                                const SizedBox(width: 4),
                                _BarButton(
                                  key: const ValueKey('player-info'),
                                  label: '信息',
                                  icon: Icons.info_outline,
                                  active: infoOpen,
                                  onTap: onInfo,
                                  iconMode: iconMode,
                                ),
                                const SizedBox(width: 4),
                                _BarButton(
                                  key: const ValueKey('player-cast'),
                                  label: '投屏',
                                  icon: Icons.cast,
                                  active: casting,
                                  onTap: onCast ?? () {},
                                  iconMode: iconMode,
                                ),
                              ],
                              if (episodeCount > 1) ...[
                                const SizedBox(width: 4),
                                _BarButton(
                                  key: const ValueKey('player-episodes'),
                                  label: '选集',
                                  icon: Icons.list,
                                  active: episodesOpen,
                                  onTap: onEpisodes,
                                  iconMode: iconMode,
                                ),
                              ],
                              // 画中画是桌面窗口能力；Android 上传 null 时不显示，
                              // 免得摆一个点了没反应的假按钮。
                              if (onMiniWindow case final mini?) ...[
                                const SizedBox(width: 4),
                                _BarButton(
                                  key: const ValueKey('player-mini-window'),
                                  label: '画中画',
                                  icon: Icons.picture_in_picture_alt,
                                  active: miniWindow,
                                  onTap: mini,
                                  iconMode: iconMode,
                                ),
                              ],
                              // 竖屏音量交给手势/物理键：底栏这根 44px 滑杆
                              // 会把滚动栏里的「选集」挤出可视区，只剩一个
                              // 显示不全的残片。桌面保持原版那一排不变。
                              if (!phone) ...[
                                const SizedBox(width: 6),
                                _volumeControl(context),
                                const SizedBox(width: 6),
                              ],
                              _BarButton(
                                key: const ValueKey('player-fullscreen'),
                                label: '全屏',
                                icon: fullScreen
                                    ? Icons.fullscreen_exit
                                    : Icons.fullscreen,
                                active: false,
                                onTap: onFullScreen ?? () {},
                                iconMode: iconMode,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _volumeControl(BuildContext context) {
    final icon = volume <= 0 ? Icons.volume_off : Icons.volume_up;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: Colors.white),
        const SizedBox(width: 6),
        SizedBox(
          width: 64,
          height: 22,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4),
              overlayShape: SliderComponentShape.noOverlay,
              activeTrackColor: Colors.white,
              inactiveTrackColor: const Color(0x55FFFFFF),
              thumbColor: Colors.white,
            ),
            child: Slider(
              value: volume.clamp(0, maxVolume).toDouble(),
              min: 0,
              max: maxVolume,
              onChanged: onVolumeChanged ?? (_) {},
            ),
          ),
        ),
      ],
    );
  }
}

/// 时间照内容自适应：剧集没有小时段就是两段 `mm:ss`，电影才摆三段 `h:mm:ss`。
/// 格式本身会随时长变化，但外层 [_timeSlotWidth] 预留了固定槽位，所以变化不会
/// 推动右侧按钮栏。
String _fmt(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  final s = d.inSeconds % 60;
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:$mm:$ss';
  return '$mm:$ss';
}

/// 时间槽位按最宽的 `00:00:00 / 00:00:00`（电影三段 + 占位零）预留固定宽度。
/// 剧集只显示两段、时长未加载时显示 `00:00`，文本左对齐靠在槽里，右边留白——
/// 无论内容从两段跳到三段、还是从 `00:00` 加载出真实时长，播放键横坐标都不动。
double _timeSlotWidth(TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: '00:00:00 / 00:00:00', style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

class _RoundButton extends StatefulWidget {
  const _RoundButton({
    super.key,
    required this.icon,
    this.onTap,
    this.compact = false,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final bool compact;

  @override
  State<_RoundButton> createState() => _RoundButtonState();
}

class _RoundButtonState extends State<_RoundButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ClickGestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: widget.compact ? 28 : 32,
          height: widget.compact ? 28 : 32,
          decoration: BoxDecoration(
            color: _hover ? const Color(0x33FFFFFF) : Colors.transparent,
            shape: BoxShape.circle,
          ),
          child: Icon(widget.icon, size: widget.compact ? 18 : 20, color: Colors.white),
        ),
      ),
    );
  }
}

class _BarButton extends StatefulWidget {
  const _BarButton({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
    required this.icon,
    this.iconMode = false,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final IconData icon;
  final bool iconMode;

  @override
  State<_BarButton> createState() => _BarButtonState();
}

class _BarButtonState extends State<_BarButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.active ? LcbColors.primary : Colors.white;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: ClickGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 30,
          constraints: const BoxConstraints(minWidth: 28),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _hover ? const Color(0x1AFFFFFF) : Colors.transparent,
            borderRadius: BorderRadius.circular(LcbRadius.sm),
          ),
          child: widget.iconMode
              ? Icon(widget.icon, size: 18, color: color)
              : Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: LcbType.body,
                    fontWeight: widget.active ? FontWeight.w600 : FontWeight.w400,
                    color: color,
                  ),
                ),
        ),
      ),
    );
  }
}
