import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart' show ShelfGlyph;
import 'library_context_menu.dart';
import 'shelf_management.dart' show ShelfGlyphIcon;

class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    super.key,
    required this.width,
    required this.iconsOnly,
    this.onSources,
    this.showLightNovels = false,
    required this.selected,
    required this.onSelected,
    required this.shelves,
    required this.shelfIcons,
    required this.onChangeShelfIcon,
    required this.onCreateShelf,
    required this.onDeleteShelf,
    required this.onRenameShelf,
    required this.onMoveShelf,
  });

  final double width;
  final bool iconsOnly;
  final VoidCallback? onSources;
  final bool showLightNovels;
  final String selected;
  final ValueChanged<String> onSelected;
  final List<Shelf> shelves;
  final Map<String, ShelfGlyph> shelfIcons;
  final ValueChanged<Shelf> onChangeShelfIcon;
  final VoidCallback onCreateShelf;
  final ValueChanged<Shelf> onDeleteShelf, onRenameShelf;
  final void Function(Shelf, int) onMoveShelf;

  @override
  Widget build(BuildContext context) {
    final denseSections =
        !CNTheme.usesTouchLayout(context) &&
        MediaQuery.sizeOf(context).height <= 640;
    Widget item(
      String label,
      IconData icon,
      bool active,
      VoidCallback action,
    ) => CNSidebarItem(
      label: label,
      icon: icon,
      selected: active,
      onTap: action,
      compact: iconsOnly,
    );
    return CNSidebar(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    item(
                      '主页',
                      CupertinoIcons.house,
                      selected == '主页' || selected == '搜索',
                      () => onSelected('主页'),
                    ),
                    CNSidebarSection(
                      title: '书库',
                      compact: iconsOnly,
                      dense: denseSections,
                      children: [
                        item(
                          '媒体库',
                          CupertinoIcons.rectangle_grid_2x2,
                          selected == '媒体库',
                          () => onSelected('媒体库'),
                        ),
                        item(
                          '全部',
                          CupertinoIcons.book,
                          selected == '全部',
                          () => onSelected('全部'),
                        ),
                        if (showLightNovels)
                          item(
                            '轻小说',
                            CupertinoIcons.book_fill,
                            selected == '轻小说',
                            () => onSelected('轻小说'),
                          ),
                        item(
                          '画集',
                          CupertinoIcons.photo_on_rectangle,
                          selected == '画集',
                          () => onSelected('画集'),
                        ),
                        item(
                          '欲读清单',
                          CupertinoIcons.bookmark,
                          selected == '欲读清单',
                          () => onSelected('欲读清单'),
                        ),
                        item(
                          '已下载',
                          CupertinoIcons.cloud_download,
                          selected == '已下载',
                          () => onSelected('已下载'),
                        ),
                        item(
                          '本地导入',
                          CupertinoIcons.folder,
                          selected == '本地导入',
                          () => onSelected('本地导入'),
                        ),
                        item(
                          '题材标签',
                          CupertinoIcons.tag,
                          selected == '题材标签' || selected.startsWith('tag:'),
                          () => onSelected('题材标签'),
                        ),
                      ],
                    ),
                    CNSidebarSection(
                      title: '工作区',
                      compact: iconsOnly,
                      dense: denseSections,
                      children: [
                        item(
                          '阅读统计',
                          CupertinoIcons.chart_bar,
                          selected == '阅读统计',
                          () => onSelected('阅读统计'),
                        ),
                        item(
                          '笔记',
                          CupertinoIcons.doc_text,
                          selected == '笔记',
                          () => onSelected('笔记'),
                        ),
                        if (onSources != null)
                          item(
                            '网盘来源',
                            CupertinoIcons.cloud,
                            selected == '网盘来源',
                            onSources!,
                          ),
                      ],
                    ),
                    CNSidebarSection(
                      title: '我的书架',
                      compact: iconsOnly,
                      dense: denseSections,
                      children: [
                        for (final shelf in shelves) _shelfItem(context, shelf),
                        item('新建书架', CupertinoIcons.plus, false, onCreateShelf),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          item(
            '设置',
            CupertinoIcons.gear,
            selected == '设置',
            () => onSelected('设置'),
          ),
        ],
      ),
    );
  }

  Widget _shelfItem(BuildContext context, Shelf shelf) {
    final section = 'shelf:${shelf.id.value}';
    final active = selected == section;
    List<PopupMenuEntry<_ShelfRailAction>> menuItems() => [
      libraryContextMenuItem(
        value: _ShelfRailAction.rename,
        icon: CupertinoIcons.pencil,
        label: '重命名书架',
      ),
      libraryContextMenuItem(
        value: _ShelfRailAction.changeIcon,
        icon: CupertinoIcons.paintbrush,
        label: '更换书架图标…',
      ),
      libraryContextMenuItem(
        value: _ShelfRailAction.moveUp,
        enabled: shelves.first.id != shelf.id,
        icon: CupertinoIcons.arrow_up,
        label: '上移',
      ),
      libraryContextMenuItem(
        value: _ShelfRailAction.moveDown,
        enabled: shelves.last.id != shelf.id,
        icon: CupertinoIcons.arrow_down,
        label: '下移',
      ),
      const PopupMenuDivider(),
      libraryContextMenuItem(
        value: _ShelfRailAction.delete,
        icon: CupertinoIcons.trash,
        label: '删除书架',
        foregroundColor: Theme.of(context).colorScheme.error,
      ),
    ];
    void run(_ShelfRailAction action) {
      switch (action) {
        case _ShelfRailAction.rename:
          onRenameShelf(shelf);
        case _ShelfRailAction.changeIcon:
          onChangeShelfIcon(shelf);
        case _ShelfRailAction.moveUp:
          onMoveShelf(shelf, -1);
        case _ShelfRailAction.moveDown:
          onMoveShelf(shelf, 1);
        case _ShelfRailAction.delete:
          onDeleteShelf(shelf);
      }
    }

    Future<void> showMenuAt(Offset point) async {
      final action = await showLibraryContextMenu(context, point, menuItems());
      if (context.mounted && action != null) run(action);
    }

    return GestureDetector(
      onSecondaryTapUp: (details) => showMenuAt(details.globalPosition),
      onLongPressStart: (details) => showMenuAt(details.globalPosition),
      child: CNSidebarItem(
        label: shelf.title,
        icon: (shelfIcons[shelf.id.value] ?? ShelfGlyph.list).icon,
        selected: active,
        onTap: () => onSelected(section),
        compact: iconsOnly,
        trailing: active
            ? CNPopupMenuButton<_ShelfRailAction>(
                tooltip: '管理书架',
                icon: const Icon(CupertinoIcons.slider_horizontal_3, size: 14),
                padding: EdgeInsets.zero,
                style: IconButton.styleFrom(
                  fixedSize: const Size.square(28),
                  minimumSize: const Size.square(28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                itemBuilder: (_) => menuItems(),
                onSelected: run,
              )
            : null,
      ),
    );
  }
}

enum _ShelfRailAction { rename, changeIcon, moveUp, moveDown, delete }
