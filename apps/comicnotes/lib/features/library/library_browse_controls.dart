import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';
import 'library_macos_chrome.dart';
import 'library_sort.dart';
import 'library_window_toolbar.dart';
import 'shelf_filter.dart';
import 'publication_status.dart';

export 'library_sort.dart';

String _sortLabel(LibrarySort sort) => switch (sort) {
  LibrarySort.recentRead => tr('最近阅读'),
  LibrarySort.recentAdded => tr('最近添加'),
  LibrarySort.title => tr('书名'),
};

class LibraryBrowseActions extends StatelessWidget {
  const LibraryBrowseActions({
    super.key,
    this.pageTools,
    required this.title,
    required this.count,
    required this.listView,
    required this.sort,
    required this.coverWidth,
    required this.onToggleView,
    required this.onChooseColumns,
    required this.filterCount,
    required this.onFilter,
    required this.singleBooks,
    this.unitAction,
    required this.onBatch,
    required this.selecting,
    required this.onSort,
    required this.onCoverWidth,
    this.onAddToShelf,
    this.onDownloadQueue,
  });
  final LibraryPageToolsBuilder? pageTools;
  final String title;
  final VoidCallback? onDownloadQueue;
  final int count;
  final bool listView;
  final bool singleBooks;
  final Widget? unitAction;
  final VoidCallback? onBatch;
  final bool selecting;
  final LibrarySort sort;
  final double coverWidth;
  final VoidCallback? onToggleView;
  final VoidCallback? onAddToShelf;
  final VoidCallback onChooseColumns;
  final int filterCount;
  final VoidCallback onFilter;
  final ValueChanged<LibrarySort> onSort;
  final ValueChanged<double> onCoverWidth;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = usesDesktopLibraryChrome(context);
    final iconSize = libraryBrowseSymbolSize(context);
    final button = pageTools != null
        ? LibraryPageTools.buttonStyle(context)
        : LibraryWindowToolbar.buttonStyle(context);

    final heading = Row(
      key: const ValueKey('library-heading'),
      spacing: mac ? 8 : 10,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.displaySmall!.copyWith(
              fontSize: mac ? 26 : 28,
              letterSpacing: 0,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Text(
          singleBooks
              ? trf('{count} 本', {'count': count})
              : trf('{count} 个系列', {'count': count}),
          style: TextStyle(fontSize: 12, color: palette.textSecondary),
        ),
      ],
    );
    final viewControls = [
      if (!selecting) ...[
        ?unitAction,
        if (onToggleView != null)
          IconButton(
            key: const ValueKey('library-view-toggle'),
            tooltip: listView ? tr('切换到画廊视图') : tr('切换到列表视图'),
            style: button,
            onPressed: onToggleView,
            icon: CNSystemSymbol(
              listView ? 'square.grid.2x2' : 'list.bullet',
              fallback: listView
                  ? CupertinoIcons.square_grid_2x2
                  : CupertinoIcons.list_bullet,
              size: iconSize,
            ),
          ),
        if (listView)
          IconButton(
            key: const ValueKey('library-table-columns'),
            tooltip: tr('栏目'),
            style: button,
            onPressed: onChooseColumns,
            icon: CNSystemSymbol(
              'rectangle.split.3x1',
              fallback: CupertinoIcons.rectangle_split_3x1,
              size: iconSize,
            ),
          ),
        Semantics(
          value: filterCount > 0
              ? trf('{count} 个筛选条件', {'count': filterCount})
              : null,
          child: IconButton(
            key: const ValueKey('library-table-filters'),
            tooltip: filterCount == 0
                ? tr('筛选')
                : trf('筛选（{count}）', {'count': filterCount}),
            style: mac
                ? LibraryWindowToolbar.buttonStyle(
                    context,
                    active: filterCount > 0,
                  )
                : filterCount == 0
                ? button
                : button.copyWith(
                    backgroundColor: WidgetStatePropertyAll(palette.selected),
                    foregroundColor: WidgetStatePropertyAll(palette.accent),
                  ),
            onPressed: onFilter,
            icon: CNSystemSymbol(
              'line.3.horizontal.decrease',
              fallback: CupertinoIcons.line_horizontal_3_decrease,
              size: iconSize,
            ),
          ),
        ),
      ],
    ];
    final libraryActions = [
      IconButton(
        tooltip: !selecting ? tr('开启多选') : tr('退出多选'),
        style: mac
            ? LibraryWindowToolbar.buttonStyle(context, active: selecting)
            : button,
        onPressed: onBatch,
        isSelected: selecting,
        selectedIcon: CNSystemSymbol(
          'xmark',
          fallback: CupertinoIcons.xmark,
          size: iconSize,
        ),
        icon: CNSystemSymbol(
          'checklist',
          fallback: CupertinoIcons.checkmark_square,
          size: iconSize,
        ),
      ),
      if (!selecting) ...[
        if (onDownloadQueue != null)
          IconButton(
            tooltip: tr('下载队列'),
            style: button,
            onPressed: onDownloadQueue,
            icon: CNSystemSymbol(
              'tray.and.arrow.down',
              fallback: CupertinoIcons.tray_arrow_down,
              size: iconSize,
            ),
          ),
        if (onAddToShelf != null)
          IconButton(
            key: const ValueKey('shelf-add-button'),
            tooltip: tr('添加作品到此书架'),
            style: button,
            onPressed: onAddToShelf,
            icon: CNSystemSymbol(
              'bookmark.fill',
              fallback: CupertinoIcons.bookmark_fill,
              size: iconSize,
            ),
          ),
        CNPopupMenuButton<String>(
          tooltip: tr('书库选项'),
          position: mac ? PopupMenuPosition.under : null,
          style: button,
          icon: CNSystemSymbol(
            listView ? 'arrow.up.arrow.down' : 'slider.horizontal.3',
            fallback: listView
                ? CupertinoIcons.arrow_up_arrow_down
                : CupertinoIcons.slider_horizontal_3,
            size: iconSize,
          ),
          onSelected: (value) {
            if (value.startsWith('sort:')) {
              onSort(LibrarySort.values.byName(value.substring(5)));
            }
            if (value.startsWith('size:')) {
              onCoverWidth(double.parse(value.substring(5)));
            }
          },
          itemBuilder: (_) => [
            for (final value in LibrarySort.values)
              CNCheckedMenuItem(
                value: 'sort:${value.name}',
                checked: value == sort,
                child: Text(_sortLabel(value)),
              ),
            if (!listView) ...[
              const PopupMenuDivider(height: 8),
              for (final (index, size)
                  in AppPreferences.libraryCoverWidths.indexed)
                CNCheckedMenuItem(
                  value: 'size:$size',
                  checked: coverWidth == size,
                  child: Text(libraryCoverSizeLabels[index]),
                ),
            ],
          ],
        ),
      ],
    ];
    final actions = [...viewControls, ...libraryActions];
    if (pageTools case final buildTools?) {
      return LibraryPageHeading(
        heading: heading,
        buildTools: buildTools,
        actions: actions,
      );
    }
    return Row(
      key: const ValueKey('library-browse-controls'),
      mainAxisSize: MainAxisSize.min,
      children: actions,
    );
  }
}

class LibraryEmptyState extends StatelessWidget {
  const LibraryEmptyState({
    super.key,
    this.filtered = false,
    this.wantToRead = false,
    this.readingFilter = LibraryReadingFilter.all,
    this.publicationFilter = LibraryPublicationFilter.all,
    this.authorFiltered = false,
    this.storageScope,
    this.onAll,
    this.onAddToShelf,
  });

  final bool filtered, wantToRead, authorFiltered;
  final LibraryReadingFilter readingFilter;
  final LibraryPublicationFilter publicationFilter;
  final String? storageScope;
  final VoidCallback? onAll;
  final VoidCallback? onAddToShelf;

  @override
  Widget build(BuildContext context) => CNEmptyState(
    icon: Icon(
      CupertinoIcons.book,
      size: 38,
      color: CNPalette.of(context).accent,
    ),
    title: authorFiltered
        ? tr('没有符合作者条件的漫画')
        : publicationFilter != LibraryPublicationFilter.all
        ? tr('没有符合连载状态的漫画')
        : wantToRead
        ? tr('挑选下一部想读的作品')
        : readingFilter != LibraryReadingFilter.all
        ? trf('没有{status}的漫画', {'status': readingFilter.label})
        : switch (storageScope) {
            '已下载' => tr('还没有已下载的漫画'), // l10n-ignore
            '本地导入' => tr('还没有本地导入的漫画'), // l10n-ignore
            _ => filtered ? tr('这个书架还没有漫画') : tr('把喜欢的漫画放进书库'),
          },
    description: authorFiltered
        ? tr('可以清除作者筛选，或调整阅读状态、连载状态与当前书架。')
        : publicationFilter != LibraryPublicationFilter.all
        ? tr('可以切换连载状态筛选，或查看全部漫画。')
        : wantToRead
        ? tr('在作品菜单中选择“加入欲读清单”，慢慢安排接下来的阅读。清单由你手动整理。')
        : readingFilter != LibraryReadingFilter.all
        ? tr('可以切换阅读状态，或到全部漫画中浏览。')
        : switch (storageScope) {
            '已下载' => tr('在卷册详情下载到此设备后，会显示在这里。完整下载可在退出网盘账号后阅读。'), // l10n-ignore
            '本地导入' => tr(
              '从本地导入漫画即可在这里查看。删除本地文件后，书库记录、笔记和进度仍会保留。',
            ), // l10n-ignore
            _ =>
              filtered
                  ? tr('书架只展示符合条件或手动加入的漫画，全部漫画仍在书库中。')
                  : CNTheme.usesTouchLayout(context)
                  ? tr('从顶部工具栏的「导入漫画」开始。')
                  : tr('从左上角的「导入漫画」开始。'),
          },
    primaryAction: onAddToShelf != null
        ? FilledButton.icon(
            onPressed: onAddToShelf,
            icon: const Icon(CupertinoIcons.plus),
            label: Text(tr('添加作品到此书架')),
          )
        : authorFiltered ||
              publicationFilter != LibraryPublicationFilter.all ||
              wantToRead ||
              readingFilter != LibraryReadingFilter.all ||
              storageScope ==
                  '已下载' // l10n-ignore
        ? FilledButton(onPressed: onAll, child: Text(tr('查看全部漫画')))
        : null,
  );
}
