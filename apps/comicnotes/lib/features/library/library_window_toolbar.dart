import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

/// One permanent row for native window controls, sidebar and import.
/// Native traffic lights are real AppKit buttons, never painted duplicates.
class LibraryWindowToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  const LibraryWindowToolbar({
    super.key,
    required this.collapsed,
    required this.onToggleSidebar,
    required this.onImport,
    required this.onImportFolder,
    required this.onAdd,
    required this.onSources,
  });
  final bool collapsed;
  final VoidCallback onToggleSidebar, onImport, onImportFolder, onAdd;
  final VoidCallback? onSources;

  @override
  Size get preferredSize =>
      const Size.fromHeight(CNCompactWindowToolbar.height);

  @override
  Widget build(BuildContext context) {
    final native = CNCompactWindowToolbar.available;
    final style = CNCompactWindowToolbar.buttonStyle(context);
    return Padding(
      key: const ValueKey('library-window-toolbar'),
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            if (native)
              const SizedBox(
                key: ValueKey('library-native-window-controls-space'),
                width: 65,
              ),
            IconButton(
              key: ValueKey(collapsed ? 'sidebar-expand' : 'sidebar-collapse'),
              tooltip: collapsed ? '展开侧栏' : '收起侧栏',
              style: style,
              onPressed: onToggleSidebar,
              icon: const Icon(CupertinoIcons.sidebar_left, size: 17),
            ),
            const SizedBox(width: 6),
            CNPopupMenuButton<String>(
              key: const ValueKey('library-import-menu'),
              tooltip: '导入漫画',
              style: style,
              icon: const Icon(CupertinoIcons.plus, size: 18),
              onSelected: (value) {
                switch (value) {
                  case 'local':
                    onImport();
                  case 'folder':
                    onImportFolder();
                  case 'record':
                    onAdd();
                  case 'cloud':
                    onSources?.call();
                }
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'local', child: Text('导入本地文件…')),
                const PopupMenuItem(value: 'folder', child: Text('导入本地文件夹…')),
                if (onSources != null)
                  const PopupMenuItem(value: 'cloud', child: Text('从网盘添加…')),
                const PopupMenuDivider(),
                const PopupMenuItem(value: 'record', child: Text('手动创建条目…')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
