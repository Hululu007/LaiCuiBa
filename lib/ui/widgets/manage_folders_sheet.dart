import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/store_scope.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../services/store.dart';
import 'package:lai_cui_ba/ui/widgets/remote_dialog_scope.dart';

/// 管理收藏夹 dialog: lists the folders with rename / delete, and a "新建收藏夹"
/// action that prompts for a name. Wired to the folder glyph on the favourites
/// header. Deleting a folder returns its favourites to the uncategorised pool.
Future<void> showManageFoldersSheet(BuildContext context) {
  return showRemoteDialog<void>(
    context: context,
    builder: (_) => const _ManageFoldersDialog(),
  );
}

/// 原版收藏页第二个图标：直接新建收藏夹。
Future<void> showCreateFolderDialog(BuildContext context) => showRemoteDialog<void>(
  context: context,
  builder: (_) => const _CreateFolderDialog(),
);

class _CreateFolderDialog extends StatefulWidget {
  const _CreateFolderDialog();

  @override
  State<_CreateFolderDialog> createState() => _CreateFolderDialogState();
}

class _CreateFolderDialogState extends State<_CreateFolderDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    title: const Text(
      '新建收藏夹',
      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
    content: SizedBox(
      width: 360,
      child: TextField(
        controller: _controller,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: '收藏夹名称',
          isDense: true,
          border: OutlineInputBorder(),
        ),
        onSubmitted: (_) => _submit(context),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: () => _submit(context),
        child: const Text('确定'),
      ),
    ],
  );

  Future<void> _submit(BuildContext context) async {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    await StoreScope.of(context).createFavoriteFolder(name);
    if (context.mounted) Navigator.of(context).pop();
  }
}

/// 追剧页没有登录时的空态按钮：只说明去哪里登录，不假装已经授权。
Future<void> showTraktLoginDialog(BuildContext context) => showRemoteDialog<void>(
  context: context,
  builder: (_) => AlertDialog(
    backgroundColor: Colors.white,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    title: const Text(
      'Trakt 追更',
      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
    ),
    content: const SizedBox(
      width: 360,
      child: Text(
        '会打开浏览器的 Trakt 授权页，登录或注册后点授权即可。已授权的应用可在 Trakt 网站设置 → 已连接应用 里查看和撤销。',
        style: TextStyle(fontSize: 13, color: LcbColors.settingsQuiet),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('知道了'),
      ),
    ],
  ),
);

class _ManageFoldersDialog extends StatefulWidget {
  const _ManageFoldersDialog();

  @override
  State<_ManageFoldersDialog> createState() => _ManageFoldersDialogState();
}

class _ManageFoldersDialogState extends State<_ManageFoldersDialog> {
  @override
  Widget build(BuildContext context) {
    final store = StoreScope.of(context);
    final folders = store.favoriteFolders;

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      title: const Text(
        '管理收藏夹',
        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final folder in folders)
              _FolderRow(
                folder: folder,
                onRename: () => _rename(store, folder),
                onDelete: () => store.deleteFavoriteFolder(folder.id),
              ),
            if (folders.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  '还没有收藏夹',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: LcbColors.settingsQuiet),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text(
            '完成',
            style: TextStyle(color: LcbColors.textSecondary),
          ),
        ),
      ],
    );
  }

  Future<void> _rename(AppStore store, FavoriteFolder folder) async {
    final name = await _promptName(
      context,
      title: '重命名',
      initial: folder.name,
    );
    if (name == null || name.isEmpty) return;
    await store.renameFavoriteFolder(folder.id, name);
  }
}

/// A single folder row: name on the left, rename + delete glyphs on the right.
class _FolderRow extends StatelessWidget {
  const _FolderRow({
    required this.folder,
    required this.onRename,
    required this.onDelete,
  });

  final FavoriteFolder folder;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(
          CupertinoIcons.folder,
          size: 16,
          color: LcbColors.textSecondary,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            folder.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, color: LcbColors.text),
          ),
        ),
        IconButton(
          onPressed: onRename,
          icon: const Icon(
            CupertinoIcons.pencil,
            size: 16,
            color: LcbColors.textSecondary,
          ),
          tooltip: '重命名',
        ),
        IconButton(
          onPressed: onDelete,
          icon: const Icon(
            CupertinoIcons.trash,
            size: 16,
            color: LcbColors.sysRed,
          ),
          tooltip: '删除',
        ),
      ],
    );
  }
}

/// Prompts for a folder name via a small text dialog. Returns null on cancel.
Future<String?> _promptName(
  BuildContext context, {
  required String title,
  String initial = '',
}) async {
  final controller = TextEditingController(text: initial);
  final result = await showRemoteDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      title: Text(
        title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
      ),
      content: TextField(
        controller: controller,
        autofocus: true,
        style: const TextStyle(fontSize: 14, color: LcbColors.text),
        decoration: const InputDecoration(
          hintText: '收藏夹名称',
          isDense: true,
        ),
        onSubmitted: (v) => Navigator.of(ctx).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text(
            '取消',
            style: TextStyle(color: LcbColors.textSecondary),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(controller.text),
          child: const Text(
            '确定',
            style: TextStyle(color: LcbColors.primaryDim),
          ),
        ),
      ],
    ),
  );
  controller.dispose();
  return result;
}
