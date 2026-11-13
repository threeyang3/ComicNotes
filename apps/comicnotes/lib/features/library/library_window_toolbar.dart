import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'adaptive_library_navigation.dart';

/// Shared controls, with larger touch targets and safe-area handling on iPad.
class LibraryWindowToolbar extends StatelessWidget implements PreferredSizeWidget {
  const LibraryWindowToolbar({super.key, required this.collapsed,
    required this.onToggleSidebar, required this.onImport, required this.onImportFolder,
    required this.onAdd, required this.onSources, this.search});
  final bool collapsed;
  final VoidCallback onToggleSidebar, onImport, onImportFolder, onAdd;
  final VoidCallback? onSources;
  final Widget? search;

  @override
  Size get preferredSize => Size.fromHeight(defaultTargetPlatform == TargetPlatform.iOS
      ? 52 : CNCompactWindowToolbar.height);

  @override
  Widget build(BuildContext context) {
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    final navigation = AdaptiveLibraryNavigation.maybeOf(context);
    final compact = navigation?.compact == true;
    final native = !touch && CNCompactWindowToolbar.available;
    final style = touch
        ? IconButton.styleFrom(minimumSize: const Size.square(44),
            padding: const EdgeInsets.all(10), tapTargetSize: MaterialTapTargetSize.padded)
        : CNCompactWindowToolbar.buttonStyle(context);
    final toolbar = Padding(
      key: const ValueKey('library-window-toolbar'),
      padding: EdgeInsets.fromLTRB(touch ? 8 : 18, touch ? 4 : 8, touch ? 8 : 18, 0),
      child: SizedBox(height: touch ? 44 : 36,
        child: Row(children: [
          if (native) const SizedBox(key: ValueKey('library-native-window-controls-space'), width: 65),
          IconButton(
            key: ValueKey(compact || collapsed ? 'sidebar-expand' : 'sidebar-collapse'),
            tooltip: compact ? '打开导航' : collapsed ? '展开侧栏' : '收起侧栏',
            style: style,
            onPressed: compact ? navigation!.controller.toggle : onToggleSidebar,
            icon: Icon(CupertinoIcons.sidebar_left, size: touch ? 22 : 17),
          ),
          const SizedBox(width: 6),
          CNPopupMenuButton<String>(
            key: const ValueKey('library-import-menu'), tooltip: '导入漫画', style: style,
            icon: Icon(CupertinoIcons.plus, size: touch ? 22 : 18),
            onSelected: (value) {
              switch (value) {
                case 'local': onImport();
                case 'folder': onImportFolder();
                case 'record': onAdd();
                case 'cloud': onSources?.call();
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'local', child: Text('导入本地文件…')),
              const PopupMenuItem(value: 'folder', child: Text('导入本地文件夹…')),
              if (onSources != null) const PopupMenuItem(value: 'cloud', child: Text('从网盘添加…')),
              const PopupMenuDivider(),
              const PopupMenuItem(value: 'record', child: Text('手动创建条目…')),
            ],
          ),
          if (search != null) ...[
            const SizedBox(width: 12),
            Expanded(child: Align(alignment: Alignment.centerRight,
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 320),
                child: SizedBox(height: touch ? 40 : 32, child: search)))),
          ],
        ]),
      ),
    );
    return touch ? SafeArea(bottom: false, child: toolbar) : toolbar;
  }
}
