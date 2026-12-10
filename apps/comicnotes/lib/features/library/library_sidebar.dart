import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_preferences.dart' show ShelfGlyph;
import 'library_context_menu.dart';
import 'shelf_management.dart'
    show LibraryShelfAction, ShelfGlyphIcon, libraryShelfActionItems;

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
                      tr('主页'),
                      'house',
                      CupertinoIcons.house,
                      selected == '主页' || selected == '搜索', // l10n-ignore
                      () => onSelected('主页'), // l10n-ignore
                    ),
                    const SizedBox(height: 8),
                    if (windowsWorkspace)
                      item(
                        tr('媒体库'),
                        'books.vertical',
                        CupertinoIcons.rectangle_stack,
                        selected == '媒体库', // l10n-ignore
                        () => onSelected('媒体库'), // l10n-ignore
                      ),
                    item(
                      tr('漫画'),
                      'book',
                      CupertinoIcons.book,
                      selected == '全部', // l10n-ignore
                      () => onSelected('全部'), // l10n-ignore
                    ),
                    item(
                      tr('在线漫画'),
                      'globe',
                      CupertinoIcons.globe,
                      false,
                      () => onSelected('在线漫画'), // l10n-ignore
                    ),
                    item(
                      tr('在线收藏'),
                      'star',
                      CupertinoIcons.star,
                      false,
                      () => onSelected('在线收藏'), // l10n-ignore
                    ),
                    if (showArtbookSection)
                      item(
                        tr('画集'),
                        'photo.on.rectangle',
                        CupertinoIcons.photo_on_rectangle,
                        selected == '画集', // l10n-ignore
                        () => onSelected('画集'), // l10n-ignore
                      ),
                    if (showLightNovelSection)
                      item(
                        tr('轻小说'),
                        'text.book.closed',
                        CupertinoIcons.book,
                        selected == '轻小说', // l10n-ignore
                        () => onSelected('轻小说'), // l10n-ignore
                      ),
                    if (windowsWorkspace)
                      item(
                        tr('题材标签'),
                        'tag',
                        CupertinoIcons.tag,
                        selected == '题材标签' ||
                            selected.startsWith('tag:'), // l10n-ignore
                        () => onSelected('题材标签'), // l10n-ignore
                      ),
                    item(
                      tr('欲读清单'),
                      'bookmark',
                      CupertinoIcons.bookmark,
                      selected == '欲读清单', // l10n-ignore
                      () => onSelected('欲读清单'), // l10n-ignore
                    ),
                    const Divider(height: 16, indent: 8, endIndent: 8),
                    item(
                      tr('文件'),
                      'folder',
                      CupertinoIcons.folder,
                      selected == '已下载' || selected == '本地导入', // l10n-ignore
                      () => onSelected('文件'), // l10n-ignore
                    ),
                    item(
                      tr('笔记'),
                      'note.text',
                      CupertinoIcons.doc_text,
                      selected == '笔记', // l10n-ignore
                      () => onSelected('笔记'), // l10n-ignore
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
              tr('阅读统计'),
              'chart.bar.xaxis',
              CupertinoIcons.chart_bar,
              selected == '阅读统计', // l10n-ignore
              () => onSelected('阅读统计'), // l10n-ignore
            ),
            if (showSources)
              item(
                tr('网盘来源'),
                'icloud',
                CupertinoIcons.cloud,
                selected == '网盘来源', // l10n-ignore
                () => onSelected('网盘来源'), // l10n-ignore
              ),
          ],
          item(
            tr('设置'),
            'gearshape',
            CupertinoIcons.gear,
            selected == '设置', // l10n-ignore
            () => onSelected('设置'), // l10n-ignore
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
            ? Tooltip(
                message: tr('我的书架'),
                child: const CNSystemSymbol(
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
                      tr('我的书架'),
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
                label: tr('新建书架'),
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
      tooltip: tr('新建书架'),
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

    final manage = CNPopupMenuButton<LibraryShelfAction>(
      tooltip: tr('管理书架'),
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
        PopupMenuItem<LibraryShelfAction>(
          enabled: false,
          height: 28,
          child: Text(
            activeShelf.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...libraryShelfActionItems(context, shelves, activeShelf),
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

  void _runShelfAction(Shelf shelf, LibraryShelfAction action) {
    switch (action) {
      case LibraryShelfAction.rename:
        onRenameShelf(shelf);
      case LibraryShelfAction.changeIcon:
        onChangeShelfIcon(shelf);
      case LibraryShelfAction.moveUp:
        onMoveShelf(shelf, -1);
      case LibraryShelfAction.moveDown:
        onMoveShelf(shelf, 1);
      case LibraryShelfAction.delete:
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
        libraryShelfActionItems(context, shelves, shelf),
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
