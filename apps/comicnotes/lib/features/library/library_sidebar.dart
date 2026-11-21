import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_preferences.dart' show ShelfGlyph;
import 'library_context_menu.dart';
import 'shelf_management.dart' show ShelfGlyphIcon;

class LibrarySidebar extends StatelessWidget {
  const LibrarySidebar({
    super.key,
    required this.width,
    required this.iconsOnly,
    required this.selected,
    required this.onSelected,
    required this.showArtbookSection,
    required this.showLightNovelSection,
    required this.shelvesExpanded,
    required this.onToggleShelves,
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
  final String selected;
  final ValueChanged<String> onSelected;
  final bool showArtbookSection;
  final bool showLightNovelSection;
  final bool shelvesExpanded;
  final VoidCallback onToggleShelves;
  final List<Shelf> shelves;
  final Map<String, ShelfGlyph> shelfIcons;
  final ValueChanged<Shelf> onChangeShelfIcon;
  final VoidCallback onCreateShelf;
  final ValueChanged<Shelf> onDeleteShelf, onRenameShelf;
  final void Function(Shelf, int) onMoveShelf;

  @override
  Widget build(BuildContext context) {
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
                    const SizedBox(height: 8),
                    item(
                      '漫画',
                      CupertinoIcons.book,
                      selected == '全部',
                      () => onSelected('全部'),
                    ),
                    if (showArtbookSection)
                      item(
                        '画集',
                        CupertinoIcons.photo_on_rectangle,
                        selected == '画集',
                        () => onSelected('画集'),
                      ),
                    if (showLightNovelSection)
                      item(
                        '轻小说',
                        CupertinoIcons.book_fill,
                        selected == '轻小说',
                        () => onSelected('轻小说'),
                      ),
                    item(
                      '欲读清单',
                      CupertinoIcons.bookmark,
                      selected == '欲读清单',
                      () => onSelected('欲读清单'),
                    ),
                    const Divider(height: 16, indent: 8, endIndent: 8),
                    item(
                      '文件',
                      CupertinoIcons.folder,
                      selected == '已下载' || selected == '本地导入',
                      () => onSelected('文件'),
                    ),
                    item(
                      '笔记',
                      CupertinoIcons.doc_text,
                      selected == '笔记',
                      () => onSelected('笔记'),
                    ),
                    const Divider(height: 20, indent: 8, endIndent: 8),
                    _shelvesHeading(context),
                    if (shelvesExpanded)
                      for (final shelf in shelves) _shelfItem(context, shelf),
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

  Widget _shelvesHeading(BuildContext context) {
    final palette = CNPalette.of(context);
    final height = CNTheme.usesTouchLayout(context) ? 44.0 : 30.0;
    final active = !shelvesExpanded && selected.startsWith('shelf:');
    final toggle = Semantics(
      expanded: shelvesExpanded,
      selected: active,
      child: TextButton(
        key: const ValueKey('library-shelves-toggle'),
        onPressed: onToggleShelves,
        style: TextButton.styleFrom(
          minimumSize: Size(0, height),
          visualDensity: VisualDensity.standard,
          padding: EdgeInsets.symmetric(horizontal: iconsOnly ? 0 : 6),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
          foregroundColor: active ? palette.textPrimary : palette.textSecondary,
          backgroundColor: active ? palette.selected : null,
        ),
        child: iconsOnly
            ? const Tooltip(
                message: '我的书架',
                child: Icon(CupertinoIcons.square_stack, size: 17),
              )
            : Row(
                spacing: 5,
                children: [
                  Icon(
                    shelvesExpanded
                        ? CupertinoIcons.chevron_down
                        : CupertinoIcons.chevron_right,
                    size: 10,
                  ),
                  const Expanded(
                    child: Text(
                      '我的书架',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
    return Builder(
      builder: (context) {
        Future<void> openMenu([Offset? position]) async {
          final anchor = context.findRenderObject();
          if (anchor is! RenderBox || !anchor.hasSize) return;
          final create = await showLibraryContextMenu<bool>(
            context,
            position ??
                anchor.localToGlobal(anchor.size.bottomLeft(Offset.zero)),
            [
              libraryContextMenuItem(
                value: true,
                icon: CupertinoIcons.plus,
                label: '新建书架',
              ),
            ],
          );
          if (context.mounted && create == true) onCreateShelf();
        }

        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.contextMenu): openMenu,
            const SingleActivator(LogicalKeyboardKey.f10, shift: true):
                openMenu,
          },
          child: GestureDetector(
            onSecondaryTapUp: (details) => openMenu(details.globalPosition),
            onLongPressStart: (details) => openMenu(details.globalPosition),
            child: toggle,
          ),
        );
      },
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
