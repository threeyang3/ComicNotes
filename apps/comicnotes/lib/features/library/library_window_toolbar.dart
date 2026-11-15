import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'adaptive_library_navigation.dart';
import 'library_macos_chrome.dart';

/// Shared window controls, navigation, import and search with iPad touch targets.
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
    this.onSearch,
    this.search,
    this.trailing,
  });
  final bool collapsed;
  final VoidCallback onToggleSidebar, onImport, onImportFolder, onAdd;
  final VoidCallback? onSources;
  final VoidCallback? onSearch;
  final Widget? search, trailing;

  @override
  Size get preferredSize => Size.fromHeight(
    defaultTargetPlatform == TargetPlatform.iOS
        ? 52
        : CNCompactWindowToolbar.height,
  );

  @override
  Widget build(BuildContext context) {
    final touch = Theme.of(context).platform == TargetPlatform.iOS;
    final navigation = AdaptiveLibraryNavigation.maybeOf(context);
    final compact = navigation?.compact == true;
    final native = !touch && CNCompactWindowToolbar.available;
    final mac = usesMacLibraryChrome(context);
    final palette = CNPalette.of(context);
    final buttonWidth = touch ? 44.0 : 27.0;
    final buttonSize = Size(buttonWidth, touch ? 44 : 28);
    final style = mac
        ? macLibraryIconStyle(context, size: buttonSize)
        : IconButton.styleFrom(
            foregroundColor: palette.textSecondary,
            fixedSize: buttonSize,
            minimumSize: buttonSize,
            padding: EdgeInsets.zero,
            visualDensity: touch ? VisualDensity.standard : null,
            tapTargetSize: touch
                ? MaterialTapTargetSize.padded
                : MaterialTapTargetSize.shrinkWrap,
          );
    Widget actionGroup(Widget child) => mac
        ? CNMacControlGroup(padding: EdgeInsets.zero, child: child)
        : DecoratedBox(
            decoration: BoxDecoration(
              color: palette.textPrimary.withValues(
                alpha: palette.dark ? .05 : .04,
              ),
              border: Border.all(
                color: palette.separator.withValues(alpha: .58),
              ),
              borderRadius: CNRadius.control,
            ),
            child: child,
          );
    final toolbar = Padding(
      key: const ValueKey('library-window-toolbar'),
      padding: touch
          ? const EdgeInsets.fromLTRB(8, 4, 8, 0)
          : const EdgeInsets.fromLTRB(18, 8, 18, 0),
      child: SizedBox(
        height: touch ? 48 : 36,
        child: Row(
          children: [
            if (native)
              const SizedBox(
                key: ValueKey('library-native-window-controls-space'),
                width: 65,
              ),
            actionGroup(
              Padding(
                padding: const EdgeInsets.all(2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: ValueKey(
                        compact || collapsed
                            ? 'sidebar-expand'
                            : 'sidebar-collapse',
                      ),
                      tooltip: compact
                          ? '打开导航'
                          : collapsed
                          ? '展开侧栏'
                          : '收起侧栏',
                      style: style,
                      onPressed: compact
                          ? navigation!.controller.toggle
                          : onToggleSidebar,
                      icon: Icon(
                        CupertinoIcons.sidebar_left,
                        size: touch ? 22 : 16,
                      ),
                    ),
                    CNPopupMenuButton<String>(
                      key: const ValueKey('library-import-menu'),
                      tooltip: '导入漫画',
                      style: style,
                      icon: Icon(CupertinoIcons.plus, size: touch ? 22 : 17),
                      position: mac ? PopupMenuPosition.under : null,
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
                        const PopupMenuItem(
                          value: 'local',
                          child: Text('导入本地文件…'),
                        ),
                        const PopupMenuItem(
                          value: 'folder',
                          child: Text('导入本地文件夹…'),
                        ),
                        if (onSources != null)
                          const PopupMenuItem(
                            value: 'cloud',
                            child: Text('从网盘添加…'),
                          ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(
                          value: 'record',
                          child: Text('手动创建条目…'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (onSearch != null || search != null) ...[
              const SizedBox(width: 4),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: LayoutBuilder(
                    builder: (context, bounds) {
                      final fieldWidth = bounds.maxWidth
                          .clamp(0, 320)
                          .toDouble();
                      return AnimatedContainer(
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        width: search == null ? buttonWidth : fieldWidth,
                        height: touch ? 44 : 32,
                        clipBehavior: Clip.hardEdge,
                        decoration: const BoxDecoration(),
                        child: search != null
                            ? OverflowBox(
                                alignment: Alignment.centerLeft,
                                minWidth: fieldWidth,
                                maxWidth: fieldWidth,
                                child: search,
                              )
                            : IconButton(
                                key: const ValueKey('library-search-button'),
                                tooltip: '搜索',
                                onPressed: onSearch,
                                style: style,
                                icon: Icon(
                                  CupertinoIcons.search,
                                  size: touch ? 21 : 16,
                                ),
                              ),
                      );
                    },
                  ),
                ),
              ),
            ],
            ?trailing,
          ],
        ),
      ),
    );
    return touch ? SafeArea(bottom: false, child: toolbar) : toolbar;
  }
}
