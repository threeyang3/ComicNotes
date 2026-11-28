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
    this.windowsWorkspace = false,
    this.showSources = false,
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
  final bool windowsWorkspace, showSources;

  TextStyle _windowsLabelStyle(BuildContext context) =>
      CNTheme.withWindowsWorkspaceFont(
        Theme.of(context).textTheme.bodyMedium!.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w400,
        ),
      );

  Widget _item(
    BuildContext context,
    String label,
    String symbol,
    IconData icon,
    bool active,
    VoidCallback action,
  ) {
    final palette = CNPalette.of(context);
    return CNSidebarItem(
      label: label,
      icon: icon,
      symbol: symbol,
      selected: active,
      onTap: action,
      compact: iconsOnly,
      labelStyle: windowsWorkspace ? _windowsLabelStyle(context) : null,
      selectionColor: windowsWorkspace && !MediaQuery.highContrastOf(context)
          ? Color.lerp(palette.sidebar, palette.selected, .65)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeShelf = shelves
        .where((shelf) => selected == 'shelf:${shelf.id.value}')
        .firstOrNull;
    Widget item(
      String label,
      String symbol,
      IconData icon,
      bool active,
      VoidCallback action,
    ) => _item(context, label, symbol, icon, active, action);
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
                      'house',
                      CupertinoIcons.house,
                      selected == '主页' || selected == '搜索',
                      () => onSelected('主页'),
                    ),
                    const SizedBox(height: 8),
                    if (windowsWorkspace)
                      item(
                        '媒体库',
                        'books.vertical',
                        CupertinoIcons.rectangle_stack,
                        selected == '媒体库',
                        () => onSelected('媒体库'),
                      ),
                    item(
                      '漫画',
                      'book',
                      CupertinoIcons.book,
                      selected == '全部',
                      () => onSelected('全部'),
                    ),
                    if (showArtbookSection)
                      item(
                        '画集',
                        'photo.on.rectangle',
                        CupertinoIcons.photo_on_rectangle,
                        selected == '画集',
                        () => onSelected('画集'),
                      ),
                    if (showLightNovelSection)
                      item(
                        '轻小说',
                        'text.book.closed',
                        CupertinoIcons.book,
                        selected == '轻小说',
                        () => onSelected('轻小说'),
                      ),
                    if (windowsWorkspace)
                      item(
                        '题材标签',
                        'tag',
                        CupertinoIcons.tag,
                        selected == '题材标签' || selected.startsWith('tag:'),
                        () => onSelected('题材标签'),
                      ),
                    item(
                      '欲读清单',
                      'bookmark',
                      CupertinoIcons.bookmark,
                      selected == '欲读清单',
                      () => onSelected('欲读清单'),
                    ),
                    const Divider(height: 16, indent: 8, endIndent: 8),
                    item(
                      '文件',
                      'folder',
                      CupertinoIcons.folder,
                      selected == '已下载' || selected == '本地导入',
                      () => onSelected('文件'),
                    ),
                    item(
                      '笔记',
                      'note.text',
                      CupertinoIcons.doc_text,
                      selected == '笔记',
                      () => onSelected('笔记'),
                    ),
                    const Divider(height: 20, indent: 8, endIndent: 8),
                    _shelvesHeading(context, activeShelf),
                    if (shelvesExpanded)
                      for (final shelf in shelves) _shelfItem(context, shelf),
                  ],
                ),
              ),
            ),
          ),
          if (windowsWorkspace) ...[
            item(
              '阅读统计',
              'chart.bar.xaxis',
              CupertinoIcons.chart_bar,
              selected == '阅读统计',
              () => onSelected('阅读统计'),
            ),
            if (showSources)
              item(
                '网盘来源',
                'icloud',
                CupertinoIcons.cloud,
                selected == '网盘来源',
                () => onSelected('网盘来源'),
              ),
          ],
          item(
            '设置',
            'gearshape',
            CupertinoIcons.gear,
            selected == '设置',
            () => onSelected('设置'),
          ),
        ],
      ),
    );
  }

  Widget _shelvesHeading(BuildContext context, Shelf? activeShelf) {
    final palette = CNPalette.of(context);
    final touch = CNTheme.usesTouchLayout(context);
    final height = touch ? 44.0 : 30.0;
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
                child: CNSystemSymbol(
                  'square.stack',
                  fallback: CupertinoIcons.square_stack,
                  size: 20,
                ),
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
                  Expanded(
                    child: Text(
                      '我的书架',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: windowsWorkspace
                          ? _windowsLabelStyle(context).copyWith(
                              color: active
                                  ? palette.textPrimary
                                  : palette.textSecondary,
                            )
                          : const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                    ),
                  ),
                ],
              ),
      ),
    );
    final heading = Builder(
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
    final menuSize = Size.square(touch ? 44 : 28);
    final createButton = IconButton(
      key: const ValueKey('library-shelves-create'),
      tooltip: '新建书架',
      onPressed: onCreateShelf,
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        fixedSize: menuSize,
        minimumSize: menuSize,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: palette.textSecondary,
      ),
      icon: const CNSystemSymbol(
        'plus',
        fallback: CupertinoIcons.plus,
        size: 14,
      ),
    );
    if (activeShelf == null) {
      if (iconsOnly) return heading;
      return Row(
        children: [
          Expanded(child: heading),
          createButton,
        ],
      );
    }

    final manage = CNPopupMenuButton<_ShelfRailAction>(
      tooltip: '管理书架',
      icon: const CNSystemSymbol(
        'ellipsis',
        fallback: CupertinoIcons.ellipsis,
        size: 18,
      ),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        fixedSize: menuSize,
        minimumSize: menuSize,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: palette.textSecondary,
      ),
      itemBuilder: (context) => [
        PopupMenuItem<_ShelfRailAction>(
          enabled: false,
          height: 28,
          child: Text(
            activeShelf.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ..._shelfMenuItems(context, activeShelf),
      ],
      onSelected: (action) => _runShelfAction(activeShelf, action),
    );
    if (iconsOnly) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          heading,
          Center(child: manage),
          const SizedBox(height: 3),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: heading),
        createButton,
        manage,
      ],
    );
  }

  List<PopupMenuEntry<_ShelfRailAction>> _shelfMenuItems(
    BuildContext context,
    Shelf shelf,
  ) => [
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

  void _runShelfAction(Shelf shelf, _ShelfRailAction action) {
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

  Widget _shelfItem(BuildContext context, Shelf shelf) {
    final section = 'shelf:${shelf.id.value}';
    final glyph = shelfIcons[shelf.id.value] ?? ShelfGlyph.list;
    Future<void> showMenuAt(Offset point) async {
      final action = await showLibraryContextMenu(
        context,
        point,
        _shelfMenuItems(context, shelf),
      );
      if (context.mounted && action != null) _runShelfAction(shelf, action);
    }

    return GestureDetector(
      onSecondaryTapUp: (details) => showMenuAt(details.globalPosition),
      onLongPressStart: (details) => showMenuAt(details.globalPosition),
      child: _item(
        context,
        shelf.title,
        glyph.symbol,
        glyph.icon,
        selected == section,
        () => onSelected(section),
      ),
    );
  }
}

enum _ShelfRailAction { rename, changeIcon, moveUp, moveDown, delete }
