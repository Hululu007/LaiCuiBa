/// 1.1.9「第三方环境插件配置」与「TVBox 兼容环境」两页。
///
/// 原版截图（1344×850）逐像素量取：第一页是一行入口卡 + 一段说明；第二页是
/// 两张卡片，第一张四行（含一个开关），第二张两行，各带一段说明。行内没有
/// 图标，文字左距卡片 16；分割线和带图标卡片一样从卡片左 66 起、右边距 16。
///
/// 本版跑猫源 / TVBox 影视源用的是内置 Node 与 Python 运行时，不加载第三方
/// apk 环境插件。所以两页照原版摆出结构与文案，「未安装」是真实状态；
/// 「自动启动」只保存用户选择，不伪造已经启动；安装 / 配置窗口 / 停止三个
/// 入口给诚实说明，不写假值。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../widgets/l10n_text.dart' show LText;
import 'remote_focusable.dart';

/// 电脑端「第三方环境插件配置」的 TVBox 兼容环境入口行；手机端原生支持
/// TVBox，整页改用安卓端的三项插件入口，不走这里。
const thirdPartyEnvEntry = 'TVBox 兼容环境';
const thirdPartyEnvSubtitle = 'jar / JS 站点与扫码登录，环境插件单独安装';
const thirdPartyEnvNote =
    'TVBox 环境插件单独下载，从文件安装一次，软件更新后继续复用。';

/// 第二页四行 + 两行的逐字文案。
const tvboxPluginTitle = 'TVBox 环境插件';
const tvboxPluginSubtitle = '请使用随 Windows 版本单独提供的环境插件 ZIP';
const tvboxInstallTitle = '从文件安装环境插件';
const tvboxInstallSubtitle = '下载完成后选择 ZIP 文件';
const tvboxAutostartTitle = '自动启动 TVBox 兼容环境';
const tvboxStatusTitle = '兼容环境状态';
const tvboxNotInstalled = '未安装';
const tvboxFirstNote =
    '环境插件与主程序分开提供，请先下载 Windows TVBox 环境插件 ZIP，再从文件安装一次；'
    '以后更新软件无需重新下载环境，源配置和登录信息会保留。';
const tvboxOpenWindow = '打开源配置窗口';
const tvboxStop = '停止 TVBox 兼容环境';
const tvboxSecondNote =
    '源自带的原生配置、扫码登录和应用跳转会显示在配置窗口中；菜单、输入框与二维码沿用软件弹窗。'
    '停止环境会释放资源，下一次打开时会自动启动。';

/// 外层设置页已经包了 ListView，这里只返回要铺进去的行。
List<Widget> thirdPartyEnvRows({required VoidCallback onOpenDetail}) => [
      _Card(
        child: _BareRow(
          title: thirdPartyEnvEntry,
          subtitle: thirdPartyEnvSubtitle,
          value: tvboxNotInstalled,
          onTap: onOpenDetail,
        ),
      ),
      const _Note(thirdPartyEnvNote),
    ];

class TvBoxEnvRows extends StatelessWidget {
  const TvBoxEnvRows({super.key, required this.onNotice});

  /// 未接入的插件操作统一走这里给诚实说明。
  final VoidCallback onNotice;

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final s = store.settings;
    const autostartKey = 'tvboxEnvAutostart';
    final autostart = s.extra[autostartKey] as bool? ?? true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Card(
          child: Column(
            children: [
              const _BareRow(
                title: tvboxPluginTitle,
                subtitle: tvboxPluginSubtitle,
                value: tvboxNotInstalled,
              ),
              const _Divider(),
              _BareRow(
                title: tvboxInstallTitle,
                subtitle: tvboxInstallSubtitle,
                onTap: onNotice,
              ),
              const _Divider(),
              _BareRow(
                title: tvboxAutostartTitle,
                toggle: autostart,
                onToggle: (value) => store.updateSettings(
                  s.copyWith(extra: {...s.extra, autostartKey: value}),
                ),
              ),
              const _Divider(),
              const _BareRow(
                title: tvboxStatusTitle,
                value: tvboxNotInstalled,
              ),
            ],
          ),
        ),
        const _Note(tvboxFirstNote),
        const SizedBox(height: 8),
        _Card(
          child: Column(
            children: [
              _BareRow(title: tvboxOpenWindow, onTap: onNotice),
              const _Divider(),
              _BareRow(title: tvboxStop, onTap: onNotice),
            ],
          ),
        ),
        const _Note(tvboxSecondNote),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
          color: LcbColors.card,
          borderRadius: BorderRadius.circular(LcbMetrics.settingsCardRadius),
        ),
        child: child,
      );
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Divider(
        height: 1,
        thickness: 1,
        indent: 66,
        endIndent: 16,
        color: LcbColors.cardDivider,
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
        child: LText(
          text,
          style: TextStyle(
            fontSize: 12.5,
            height: 1.55,
            color: LcbColors.settingsQuiet,
          ),
        ),
      );
}

/// 无图标的设置行：原版这页文字左距卡片 16，不是带图标行的 66。
class _BareRow extends StatelessWidget {
  const _BareRow({
    required this.title,
    this.subtitle,
    this.value,
    this.toggle,
    this.onToggle,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final String? value;
  final bool? toggle;
  final ValueChanged<bool>? onToggle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = SizedBox(
      height: subtitle != null
          ? LcbMetrics.settingsRowHeight
          : LcbMetrics.settingsRowCompactHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LText(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: LcbColors.text,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 3),
                    LText(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: LcbColors.settingsQuiet,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (value != null) ...[
              const SizedBox(width: 12),
              LText(
                value!,
                style: TextStyle(
                  fontSize: 14.5,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            ],
            if (toggle != null)
              Padding(
                padding: const EdgeInsets.only(left: 12),
                child: _EnvSwitch(value: toggle!),
              )
            else if (onTap != null)
              Padding(
padding: const EdgeInsets.only(left: 4),
                child: Icon(
                  CupertinoIcons.chevron_forward,
                  size: 17,
                  color: LcbColors.settingsQuiet,
                ),
              ),
          ],
        ),
      ),
    );
    if (onTap == null && onToggle == null) return content;
    return ClickGestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onToggle == null
          ? onTap
          : () => onToggle!(toggle == true ? false : true),
      child: content,
    );
  }
}

/// 跟设置页其他开关同一套外观，独立一份避免跨文件依赖私有类。
class _EnvSwitch extends StatelessWidget {
  const _EnvSwitch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        width: 50,
        height: 30,
        decoration: BoxDecoration(
          color: value ? LcbColors.primaryDim : LcbColors.switchOff,
          borderRadius: BorderRadius.circular(15),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Container(
              width: 26,
              height: 26,
              decoration: const BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x1F000000),
                    blurRadius: 2,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
