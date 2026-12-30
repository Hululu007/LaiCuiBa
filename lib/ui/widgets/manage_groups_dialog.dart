/// 「管理分组」弹框：资源排列、显示“全部”分组，以及分组列表（重命名 / 解散 / 拖动顺序）。
///
/// 对齐原版：顶栏第一个按钮打开的独立弹框。资源排列与“全部”开关同时作用于
/// 资源页与首页「切换资源」弹框；分组顺序由自定义组拖拽决定，类型组不可拖动。
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../services/store.dart';
import 'confirm_dialog.dart' show showLcbConfirmDialog;
import 'lcb_dialog_shell.dart';
import 'remote_dialog_scope.dart';
import 'remote_focusable.dart';

const manageGroupsShellKey = ValueKey('manage-groups-shell');
const manageGroupsShowAllKey = ValueKey('manage-groups-show-all');
const renameGroupDialogKey = ValueKey('rename-group-dialog');
const renameGroupFieldKey = ValueKey('rename-group-field');
const renameGroupClearKey = ValueKey('rename-group-clear');
const renameGroupConfirmKey = ValueKey('rename-group-confirm');

Future<void> showManageGroupsDialog(BuildContext context) {
  return showRemoteDialog<void>(
    context: context,
    barrierColor: const Color(0x78000000),
    builder: (_) => const _ManageGroupsDialog(),
  );
}

class _ManageGroupsDialog extends StatelessWidget {
  const _ManageGroupsDialog();

  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final settings = store.settings;
    final groups = store.sourceGroups;
    return LcbDialogShell(
      title: '管理分组',
      bottomPadding: 18,
      shellKey: manageGroupsShellKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: LcbDialogShell.titleGap),
          Container(
            decoration: BoxDecoration(
              color: LcbColors.dialogGroup,
              borderRadius: BorderRadius.circular(LcbRadius.panel),
            ),
            child: Column(
              children: [
                _LayoutRow(
                  layout: settings.sourceLayout,
                  onChanged: store.setSourceLayout,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Divider(height: 1, color: LcbColors.dialogDivider),
                ),
                _ShowAllRow(
                  value: settings.showAllSourceGroup,
                  onChanged: store.setShowAllSourceGroup,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (groups.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                '还没有可管理的分组',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: LcbType.bodyLarge,
                  color: LcbColors.settingsQuiet,
                ),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: LcbColors.dialogGroup,
                borderRadius: BorderRadius.circular(LcbRadius.panel),
              ),
              constraints: const BoxConstraints(maxHeight: 340),
              child: ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                padding: EdgeInsets.zero,
                itemCount: groups.length,
                onReorderItem: (oldIndex, newIndex) =>
                    _onReorder(store, groups, oldIndex, newIndex),
                itemBuilder: (context, index) {
                  final group = groups[index];
                  return _GroupRow(
                    key: ValueKey('manage-groups-row-${group.name}'),
                    index: index,
                    group: group,
                    onRename: () => _rename(context, store, group),
                    onDissolve: group.isCustom
                        ? () => _dissolve(context, store, group)
                        : null,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  void _onReorder(
    AppStore store,
    List<SourceGroupInfo> groups,
    int oldIndex,
    int newIndex,
  ) {
    if (oldIndex < 0 || oldIndex >= groups.length) return;
    // 类型组不能拖动；自定义组可以拖到任意位置（包括类型组之间）。
    if (!groups[oldIndex].isCustom) return;
    // onReorderItem 的 newIndex 已按移除后的列表调整过，直接按 removeAt/insert 使用。
    final names = [for (final group in groups) group.name];
    final moved = names.removeAt(oldIndex);
    final target = newIndex.clamp(0, names.length);
    names.insert(target, moved);
    store.setSourceGroupOrder(names);
  }

  Future<void> _rename(
    BuildContext context,
    AppStore store,
    SourceGroupInfo group,
  ) async {
    final name = await showRemoteDialog<String>(
      context: context,
      barrierColor: const Color(0x78000000),
      builder: (_) => _RenameGroupDialog(initialName: group.name),
    );
    if (name == null || name.isEmpty || !context.mounted) return;
    await store.renameSourceGroup(group.name, name);
  }

  Future<void> _dissolve(
    BuildContext context,
    AppStore store,
    SourceGroupInfo group,
  ) async {
    final ok = await showLcbConfirmDialog(
      context: context,
      title: '解散“${group.name}”？',
      message: '里面的 ${group.count} 个资源不会删除，会回到按类型的分组。',
      confirmLabel: '解散',
    );
    if (ok != true || !context.mounted) return;
    await store.dissolveSourceGroup(group.name);
  }
}

/// 蓝色圆形图标 + 行标题，与截图里的两行设置项外观一致。
class _LeadingBadge extends StatelessWidget {
  const _LeadingBadge({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(color: LcbColors.sysBlue, shape: BoxShape.circle),
    child: Icon(icon, size: 18, color: Colors.white),
  );
}

class _LayoutRow extends StatelessWidget {
  const _LayoutRow({required this.layout, required this.onChanged});

  final String layout;
  final ValueChanged<String> onChanged;

  static const _options = <(String, IconData, String)>[
    ('card', CupertinoIcons.rectangle_grid_2x2, '矩形卡片'),
    ('list', CupertinoIcons.list_bullet, '列表项卡片'),
    ('folder', CupertinoIcons.folder, '文件夹'),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      child: Row(
        children: [
          const _LeadingBadge(icon: CupertinoIcons.square_grid_2x2),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '资源排列',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.section,
                fontWeight: FontWeight.w600,
                color: LcbColors.text,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: LcbColors.dialogField,
              borderRadius: BorderRadius.circular(LcbRadius.card),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (value, icon, label) in _options)
                  Semantics(
                    label: label,
                    selected: layout == value,
                    child: RemoteGestureDetector(
                      key: ValueKey('manage-groups-layout-$value'),
                      onTap: () => onChanged(value),
                      behavior: HitTestBehavior.opaque,
                      debugLabel: 'manage-groups-layout:$value',
                      borderRadius: 9,
                      child: Container(
                        width: 38,
                        height: 32,
                        margin: const EdgeInsets.only(left: 2),
                        decoration: BoxDecoration(
                          color: layout == value
                              ? LcbColors.primaryDim
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Icon(
                          icon,
                          size: 17,
                          color: layout == value
                              ? Colors.white
                              : LcbColors.dialogQuiet,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ShowAllRow extends StatelessWidget {
  const _ShowAllRow({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Row(
        children: [
          const _LeadingBadge(icon: CupertinoIcons.square_grid_2x2),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '显示“全部”分组',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: LcbType.section,
                fontWeight: FontWeight.w600,
                color: LcbColors.text,
              ),
            ),
          ),
          RemoteGestureDetector(
            key: manageGroupsShowAllKey,
            onTap: () => onChanged(!value),
            behavior: HitTestBehavior.opaque,
            debugLabel: 'manage-groups-show-all',
            borderRadius: 15,
            child: _GroupSwitch(value: value),
          ),
        ],
      ),
    );
  }
}

class _GroupSwitch extends StatelessWidget {
  const _GroupSwitch({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 160),
    curve: Curves.easeOut,
    width: 50,
    height: 30,
    decoration: BoxDecoration(
      color: value ? LcbColors.primaryDim : LcbColors.switchOff,
      borderRadius: LcbRadius.pill(30),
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

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    super.key,
    required this.index,
    required this.group,
    required this.onRename,
    this.onDissolve,
  });

  final int index;
  final SourceGroupInfo group;
  final VoidCallback onRename;
  final VoidCallback? onDissolve;

  @override
  Widget build(BuildContext context) {
    final handle = Icon(
      CupertinoIcons.line_horizontal_3,
      size: 18,
      color: LcbColors.fieldHint,
    );
    return SizedBox(
      height: 58,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            if (group.isCustom)
              ReorderableDragStartListener(
                key: ValueKey('manage-groups-drag-${group.name}'),
                index: index,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 8,
                  ),
                  child: handle,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: handle,
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: LcbType.section,
                      fontWeight: FontWeight.w600,
                      color: LcbColors.text,
                    ),
                  ),
                  if (!group.isCustom)
                    Text(
                      '${group.count} 个资源 · 按类型',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: LcbType.caption,
                        color: LcbColors.settingsQuiet,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            RemoteGestureDetector(
              key: ValueKey('manage-groups-rename-${group.name}'),
              onTap: onRename,
              behavior: HitTestBehavior.opaque,
              debugLabel: 'manage-groups-rename:${group.name}',
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                  CupertinoIcons.pencil,
                  size: 17,
                  color: LcbColors.textSecondary,
                ),
              ),
            ),
            if (onDissolve != null)
              RemoteGestureDetector(
                key: ValueKey('manage-groups-delete-${group.name}'),
                onTap: onDissolve!,
                behavior: HitTestBehavior.opaque,
                debugLabel: 'manage-groups-delete:${group.name}',
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    CupertinoIcons.xmark_circle,
                    size: 19,
                    color: LcbColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 重命名分组弹框：文件夹图标输入框 + 清除钮 + 紫色「完成」。
class _RenameGroupDialog extends StatefulWidget {
  const _RenameGroupDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameGroupDialog> createState() => _RenameGroupDialogState();
}

class _RenameGroupDialogState extends State<_RenameGroupDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    final canSubmit = _controller.text.trim().isNotEmpty;
    return LcbDialogShell(
      title: '重命名分组',
      width: 480,
      bottomPadding: 18,
      shellKey: renameGroupDialogKey,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 18),
          Container(
            key: renameGroupFieldKey,
            height: 48,
            padding: const EdgeInsets.only(left: 14, right: 8),
            decoration: BoxDecoration(
              color: LcbColors.dialogField,
              borderRadius: BorderRadius.circular(LcbRadius.field),
            ),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.folder,
                  size: 17,
                  color: LcbColors.dialogQuiet,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    maxLines: 1,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      hintText: '分组名称',
                      hintStyle: TextStyle(
                        fontSize: LcbType.title,
                        color: LcbColors.fieldHint,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    style: TextStyle(
                      fontSize: LcbType.title,
                      color: LcbColors.dialogTitle,
                    ),
                  ),
                ),
                if (_controller.text.isNotEmpty)
                  RemoteGestureDetector(
                    key: renameGroupClearKey,
                    onTap: () => setState(_controller.clear),
                    behavior: HitTestBehavior.opaque,
                    debugLabel: 'rename-group-clear',
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.cancel,
                        size: 18,
                        color: LcbColors.fieldHint,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          LcbDialogButton(
            key: renameGroupConfirmKey,
            label: '完成',
            onPressed: canSubmit ? _submit : null,
            disabledFill: LcbColors.primaryDim.withValues(alpha: 0.45),
            disabledForeground: Colors.white,
          ),
        ],
      ),
    );
  }
}
