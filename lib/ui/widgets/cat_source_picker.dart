/// The 猫源 picker shown when 设置 → 猫源配置与网盘登录 is tapped.
///
/// The original does not dive into a detail page: it puts up a small dialog
/// listing the configured 猫源, with the line "选择猫源，在浏览器中登录网盘或
/// 调整站点配置。登录由源自行保存。", and tapping a source opens that source's
/// own panel in the system browser. We keep the same shape and wording.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../ui/widgets/remote_dialog_scope.dart';

class CatSourcePick {
  const CatSourcePick(this.source, {this.manageRuntime = false});

  final SourceInfo? source;
  final bool manageRuntime;
}

/// Shows the picker. Returns the tapped source, or a [CatSourcePick] with
/// [manageRuntime] when the caller supplied a runtime entry.
Future<CatSourcePick> showCatSourcePicker(
  BuildContext context, {
  required List<SourceInfo> sources,
  String? Function(SourceInfo)? subtitleOf,
  VoidCallback? onManageRuntime,
}) {
  return showRemoteDialog<CatSourcePick>(
    context: context,
    builder: (ctx) => AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 12, 8),
      title: Row(
        children: [
          const Expanded(
            child: Text(
              '猫源配置与网盘登录',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
          SizedBox(
            width: 32,
            height: 32,
            child: IconButton(
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.close, size: 18),
              color: Colors.grey,
              tooltip: '关闭',
              onPressed: () => Navigator.of(ctx).pop(const CatSourcePick(null)),
            ),
          ),
        ],
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      // Wide enough for the original 31-character line to stay on one row, as
      // it does in 1.0.6; at 400 it wrapped and stopped matching the screenshot.
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '选择猫源，在浏览器中登录网盘或调整站点配置。登录由源自行保存。',
              style: TextStyle(fontSize: 13, color: Colors.black54),
            ),
            const SizedBox(height: 16),
            if (sources.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  '当前没有可配置的猫源；请先添加一个猫源订阅，再打开它的配置网页。',
                  style: TextStyle(fontSize: 13, color: Colors.black54),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 320),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: sources.length,
                  itemBuilder: (context, index) {
                    final source = sources[index];
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFEFE9F8),
                        child: Icon(
                          CupertinoIcons.globe,
                          size: 18,
                          color: Color(0xFF7B5AC4),
                        ),
                      ),
                      title: Text(source.name),
                      subtitle: subtitleOf == null
                          ? null
                          : Text(subtitleOf(source)!),
                      trailing: const Icon(
                        CupertinoIcons.chevron_right,
                        size: 16,
                        color: Colors.grey,
                      ),
                      onTap: () => Navigator.of(ctx).pop(
                        CatSourcePick(source),
                      ),
                    );
                  },
                ),
              ),
            if (onManageRuntime != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () {
                    Navigator.of(ctx).pop(
                      const CatSourcePick(null, manageRuntime: true),
                    );
                    onManageRuntime();
                  },
                  child: const Text('Node 运行时状态'),
                ),
              ),
          ],
        ),
      ),
    ),
  ).then((pick) => pick ?? const CatSourcePick(null));
}
