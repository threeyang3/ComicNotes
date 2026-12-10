import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../settings/app_preferences.dart';
import 'library_columns.dart';
import 'library_context_menu.dart';
import 'library_macos_chrome.dart';
import 'library_table_filters.dart';
import 'library_table_cells.dart';

class LibraryTableColumn<T> {
  const LibraryTableColumn({
    required this.column,
    required this.width,
    required this.value,
    this.minTableWidth = 0,
    this.fields,
    this.label,
    this.sortValue,
    this.buildValue,
  }) : buildCell = null;

  LibraryTableColumn.links(Widget Function(T) cell)
    : column = LibraryListColumn.relatedLinks,
      width = 100,
      minTableWidth = 0,
      value = ((_) => ''),
      fields = null,
      label = null,
      sortValue = null,
      buildValue = null,
      buildCell = cell;

  final LibraryListColumn column;
  final double width, minTableWidth;
  final String Function(T) value;
  final Map<String, String> Function(T)? fields;
  final String? label;
  final Comparable? Function(T)? sortValue;
  final Widget? Function(T)? buildValue;
  final Widget Function(T)? buildCell;

  String formatValue(T item, String? template) {
    final raw = value(item);
    if (template == null) return raw;
    return column.formatValue(
      raw,
      template,
      fields: fields?.call(item) ?? const {},
    );
  }
}

class LibraryTablePreviewData {
  const LibraryTablePreviewData({
    required this.cover,
    required this.title,
    this.originalTitle,
    this.description,
    required this.facts,
    required this.actions,
    this.relatedLinks,
  });

  final Widget cover;
  final String title;
  final String? originalTitle, description;
  final List<(String, String)> facts;
  final List<Widget> actions;
  final Widget? relatedLinks;
}

/// A list with a single cover preview, shared by series and individual books.
class LibraryTable<T> extends StatefulWidget {
  const LibraryTable({
    super.key,
    required this.items,
    required this.itemId,
    required this.title,
    required this.columns,
    required this.menu,
    required this.preview,
    required this.onOpen,
    this.onEditMetadata,
    this.onContextMenu,
    this.batchSelection,
    this.onToggleBatchItem,
    this.titleLabel,
    this.visibleColumns,
    this.columnStyles = const {},
    this.columnWidths = const {},
    this.onColumnWidthsChanged,
    this.sortResetKey,
    this.columnOrder = const [],
    this.filters = const [],
    this.onFilterColumn,
    this.previewWidth = 0,
    this.onPreviewWidthChanged,
  });

  final List<T> items;
  final Object Function(T) itemId;
  final String Function(T) title;
  final List<LibraryTableColumn<T>> columns;
  final Widget Function(BuildContext, T) menu;
  final LibraryTablePreviewData Function(T) preview;
  final ValueChanged<T> onOpen;
  final ValueChanged<T>? onEditMetadata;
  final void Function(BuildContext, T, Offset)? onContextMenu;
  final Set<Object>? batchSelection;
  final ValueChanged<Object>? onToggleBatchItem;
  final String? titleLabel;
  final Set<String>? visibleColumns;
  final Map<String, LibraryColumnStyle> columnStyles;
  final Map<String, double> columnWidths;
  final ValueChanged<Map<String, double>>? onColumnWidthsChanged;
  final Object? sortResetKey;
  final List<String> columnOrder;
  final List<LibraryTableFilter> filters;
  final ValueChanged<LibraryListColumn>? onFilterColumn;
  final double previewWidth;
  final ValueChanged<double>? onPreviewWidthChanged;

  @override
  LibraryTableState<T> createState() => LibraryTableState<T>();
}

class LibraryTableState<T> extends State<LibraryTable<T>> {
  final _horizontalScroll = ScrollController();
  late Map<String, double> _columnWidths = Map.of(widget.columnWidths);
  Object? _selectedId;
  LibraryListColumn? _sortColumn;
  bool _ascending = true;
  List<T>? _sortedItems;
  bool _dragChangedWidth = false;
  late double _previewWidth = widget.previewWidth;
  bool _resizingPreview = false;

  LibraryTableColumn<T> get _titleColumn => LibraryTableColumn<T>(
    column: LibraryListColumn.title,
    label: widget.titleLabel ?? tr('书名'),
    width: 136,
    value: widget.title,
  );

  Iterable<LibraryTableColumn<T>> get _allColumns => [
    _titleColumn,
    ...widget.columns,
  ];

  String _label(LibraryTableColumn<T> column) =>
      widget.columnStyles[column.column.name]?.title ??
      column.label ??
      column.column.label;

  List<LibraryFilterColumn> filterColumns() => [
    for (final column in _allColumns)
      if (column.buildCell == null)
        (
          column: column.column,
          label: _label(column),
          values: {
            for (final item in widget.items) ?_sortableText(column.value(item)),
          }.toList()..sort(_compareText),
        ),
  ];

  List<T>? _cachedFilteredItems;

  List<T> _filteredItems() {
    if (_cachedFilteredItems case final cached?) return cached;
    if (widget.filters.isEmpty) return _cachedFilteredItems = widget.items;
    final columns = {for (final column in _allColumns) column.column: column};
    return _cachedFilteredItems = widget.items
        .where(
          (item) => widget.filters.every((filter) {
            final column = columns[filter.column];
            if (column == null) return true;
            final sortValue = column.sortValue?.call(item);
            final number = sortValue is! num
                ? null
                : filter.column == LibraryListColumn.progress
                ? (sortValue * 100).round()
                : sortValue;
            return filter.matches(column.value(item), number);
          }),
        )
        .toList();
  }

  @override
  void dispose() {
    _horizontalScroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LibraryTable<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    _cachedFilteredItems = null;
    _sortedItems = null;
    if (oldWidget.sortResetKey != widget.sortResetKey ||
        (_sortColumn != null &&
            _sortColumn != LibraryListColumn.title &&
            widget.visibleColumns?.contains(_sortColumn!.name) == false)) {
      _sortColumn = null;
    }
    if (!mapEquals(oldWidget.columnWidths, widget.columnWidths)) {
      _columnWidths = Map.of(widget.columnWidths);
    }
    if (oldWidget.previewWidth != widget.previewWidth && !_resizingPreview) {
      _previewWidth = widget.previewWidth;
    }
    if (_selectedId != null &&
        !widget.items.any((item) => widget.itemId(item) == _selectedId)) {
      _selectedId = null;
    }
  }

  void _select(T item) {
    final id = widget.itemId(item);
    if (id != _selectedId) setState(() => _selectedId = id);
  }

  List<T> _orderedItems(List<LibraryTableColumn<T>> columns, List<T> items) {
    final sort = columns
        .where((column) => column.column == _sortColumn)
        .firstOrNull;
    if (sort == null) return items;
    return _sortedItems ??= _sortItems(sort, items);
  }

  List<T> _sortItems(LibraryTableColumn<T> column, List<T> items) {
    final sortValue = column.sortValue;
    final template = widget.columnStyles[column.column.name]?.template;
    final keys = [
      for (final (index, item) in items.indexed)
        (
          index: index,
          item: item,
          value: sortValue == null
              ? _sortableText(column.formatValue(item, template))
              : sortValue(item),
        ),
    ];
    keys.sort((a, b) {
      final left = a.value;
      final right = b.value;
      if (left == null || right == null) {
        if (left != null) return -1;
        if (right != null) return 1;
        return a.index.compareTo(b.index);
      }
      final order = _compareColumnValues(left, right);
      return order == 0
          ? a.index.compareTo(b.index)
          : (_ascending ? order : -order);
    });
    return [for (final row in keys) row.item];
  }

  void _sortBy(LibraryListColumn column) => setState(() {
    _ascending = column != _sortColumn || !_ascending;
    _sortColumn = column;
    _sortedItems = null;
  });

  void _saveColumnWidths() =>
      widget.onColumnWidthsChanged?.call(Map.unmodifiable(_columnWidths));

  void _setColumnWidth(
    LibraryListColumn column,
    double width,
    double titleWidth, {
    bool save = true,
  }) {
    setState(() {
      // Preserve the title's current width when another column is resized.
      // Otherwise the flexible title would absorb the movement of the divider.
      if (column != LibraryListColumn.title) {
        _columnWidths.putIfAbsent(
          LibraryListColumn.title.name,
          () => _clampWidth(LibraryListColumn.title, titleWidth),
        );
      }
      _columnWidths[column.name] = _clampWidth(column, width);
    });
    if (save) _saveColumnWidths();
  }

  void _fitColumn(
    BuildContext context,
    LibraryTableColumn<T> column,
    String label,
    double titleWidth,
  ) {
    if (column.buildCell != null) {
      _setColumnWidth(column.column, column.width, titleWidth);
      return;
    }
    final palette = CNPalette.of(context);
    final isTitle = column.column == LibraryListColumn.title;
    final template = widget.columnStyles[column.column.name]?.template;
    final inheritedStyle = DefaultTextStyle.of(context).style;
    final painter = TextPainter(
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );

    double measure(String value, {bool header = false}) {
      painter.text = TextSpan(
        text: value,
        style: inheritedStyle.merge(
          _tableTextStyle(palette, header: header, primary: isTitle),
        ),
      );
      painter.layout();
      return painter.width;
    }

    // Reserve space for the sort indicator even before the header is sorted.
    var width = measure(label, header: true) + 14;
    for (final value in {
      for (final item in widget.items) column.formatValue(item, template),
    }) {
      width = math.max(width, measure(value));
    }
    painter.dispose();
    _setColumnWidth(
      column.column,
      width.ceilToDouble() + (isTitle ? 14 : 22),
      titleWidth,
    );
  }

  Widget _headerCell(
    BuildContext context,
    LibraryTableColumn<T> column,
    double width,
    double titleWidth,
  ) {
    final id = column.column;
    final isTitle = id == LibraryListColumn.title;
    final palette = CNPalette.of(context);
    final mac = usesDesktopLibraryChrome(context);
    final label = _label(column);
    final sortable = column.buildCell == null;
    final sorted = _sortColumn == id;
    final direction = _ascending ? tr('升序') : tr('降序');
    final increase = _clampWidth(id, width + 16);
    final decrease = _clampWidth(id, width - 16);
    void fit() => _fitColumn(context, column, label, titleWidth);
    Future<void> showColumnMenu(Offset position) async {
      final action =
          await showLibraryContextMenu<_ColumnAction>(context, position, [
            if (sortable &&
                widget.onFilterColumn != null &&
                widget.batchSelection == null)
              libraryContextMenuItem(
                value: _ColumnAction.filter,
                icon: CupertinoIcons.line_horizontal_3_decrease,
                label: tr('筛选此列…'),
              ),
            libraryContextMenuItem(
              value: _ColumnAction.fit,
              icon: CupertinoIcons.resize_h,
              label: sortable ? tr('适应内容宽度') : tr('恢复默认宽度'),
            ),
            if (sortable && _columnWidths.containsKey(id.name))
              libraryContextMenuItem(
                value: _ColumnAction.reset,
                icon: CupertinoIcons.arrow_counterclockwise,
                label: tr('恢复默认列宽'),
              ),
          ]);
      if (!context.mounted) return;
      switch (action) {
        case _ColumnAction.filter:
          if (widget.batchSelection == null) widget.onFilterColumn?.call(id);
        case _ColumnAction.fit:
          fit();
        case _ColumnAction.reset:
          setState(() => _columnWidths.remove(id.name));
          _saveColumnWidths();
        case null:
          break;
      }
    }

    void finishDrag() {
      if (_dragChangedWidth) _saveColumnWidths();
      _dragChangedWidth = false;
    }

    return SizedBox(
      width: width,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Semantics(
              header: true,
              button: sortable,
              value: sorted ? direction : null,
              hint: !sortable
                  ? null
                  : sorted
                  ? tr('切换排序方向')
                  : tr('按此列排序'),
              child: InkWell(
                key: ValueKey('library-column-header-${id.name}'),
                canRequestFocus: !mac || sortable,
                splashFactory: mac ? NoSplash.splashFactory : null,
                focusColor: mac ? palette.accent.withValues(alpha: .24) : null,
                mouseCursor: sortable
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                onTap: sortable ? () => _sortBy(id) : null,
                onSecondaryTapDown: (details) =>
                    showColumnMenu(details.globalPosition),
                child: Padding(
                  padding: EdgeInsets.only(left: isTitle ? 0 : 8),
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _tableTextStyle(palette, header: true)
                              .copyWith(
                                color: mac && sorted
                                    ? palette.textPrimary
                                    : null,
                              ),
                        ),
                      ),
                      if (sorted) ...[
                        const SizedBox(width: 4),
                        Icon(
                          _ascending
                              ? CupertinoIcons.chevron_up
                              : CupertinoIcons.chevron_down,
                          key: const ValueKey('library-column-sort-direction'),
                          size: 10,
                          color: mac ? palette.accent : palette.textSecondary,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          Semantics(
            label: trf('{label}列宽', {'label': label}),
            value: '${width.round()}',
            hint: sortable ? tr('双击适应内容宽度') : tr('双击恢复默认宽度'),
            onTap: fit,
            increasedValue: increase > width ? '${increase.round()}' : null,
            decreasedValue: decrease < width ? '${decrease.round()}' : null,
            onIncrease: increase > width
                ? () => _setColumnWidth(id, increase, titleWidth)
                : null,
            onDecrease: decrease < width
                ? () => _setColumnWidth(id, decrease, titleWidth)
                : null,
            child: ExcludeSemantics(
              child: Tooltip(
                message: sortable ? tr('拖动调整列宽，双击适应内容') : tr('拖动调整列宽，双击恢复默认'),
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  child: GestureDetector(
                    key: ValueKey('library-column-resize-${id.name}'),
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: fit,
                    onSecondaryTapDown: (details) =>
                        showColumnMenu(details.globalPosition),
                    onHorizontalDragStart: (_) => _dragChangedWidth = false,
                    onHorizontalDragUpdate: (details) {
                      _dragChangedWidth = true;
                      _setColumnWidth(
                        id,
                        (_columnWidths[id.name] ?? width) + details.delta.dx,
                        titleWidth,
                        save: false,
                      );
                    },
                    onHorizontalDragEnd: (_) => finishDrag(),
                    onHorizontalDragCancel: finishDrag,
                    child: SizedBox(
                      width: math.min(width, 8.0),
                      height: double.infinity,
                      child: Center(
                        child: SizedBox(
                          width: 1,
                          height: 15,
                          child: ColoredBox(color: palette.separator),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredItems();
    final selected = items
        .where((item) => widget.itemId(item) == _selectedId)
        .firstOrNull;
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.batchSelection case final selection?)
            _selectAll(context, items, selection),
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: palette.separator),
                borderRadius: CNRadius.surface,
              ),
              child: ClipRRect(
                borderRadius: CNRadius.surface,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final wide = constraints.maxWidth >= 465;
                    final selecting = widget.batchSelection != null;
                    final preview = _LibraryPreview(
                      data: selecting || selected == null
                          ? null
                          : widget.preview(selected),
                      compact: !wide,
                    );
                    if (wide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _table(context, items)),
                          if (!selecting)
                            ..._widePreview(
                              constraints.maxWidth,
                              preview,
                              palette,
                            ),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Expanded(child: _table(context, items)),
                        if (!selecting && selected != null) ...[
                          const Divider(height: 1),
                          SizedBox(
                            height: (constraints.maxHeight * .45)
                                .clamp(0, 152)
                                .toDouble(),
                            child: preview,
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _selectAll(
    BuildContext context,
    List<T> items,
    Set<Object> selection,
  ) {
    final ids = items.map(widget.itemId).toList();
    final allSelected = ids.isNotEmpty && ids.every(selection.contains);
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton(
        onPressed: ids.isEmpty || widget.onToggleBatchItem == null
            ? null
            : () {
                for (final id in ids) {
                  if (selection.contains(id) == allSelected) {
                    widget.onToggleBatchItem!(id);
                  }
                }
              },
        child: Text(allSelected ? tr('取消全选') : tr('全选')),
      ),
    );
  }

  List<Widget> _widePreview(
    double available,
    Widget preview,
    CNPalette palette,
  ) {
    const minimum = 160.0;
    final maximum = math.min(400.0, available - 245);
    final defaultWidth = (available * .29).clamp(minimum, 252.0);
    final width = (_previewWidth == 0 ? defaultWidth : _previewWidth).clamp(
      minimum,
      maximum,
    );
    void change(double value, {bool save = true}) {
      setState(
        () => _previewWidth = value == 0 ? 0 : value.clamp(minimum, maximum),
      );
      if (save) widget.onPreviewWidthChanged?.call(_previewWidth);
    }

    void finishDrag() {
      if (!_resizingPreview) return;
      _resizingPreview = false;
      widget.onPreviewWidthChanged?.call(_previewWidth);
    }

    return [
      Semantics(
        label: tr('详情栏宽度'),
        value: '${width.round()}',
        increasedValue: width < maximum
            ? '${(width + 20).clamp(minimum, maximum).round()}'
            : null,
        decreasedValue: width > minimum
            ? '${(width - 20).clamp(minimum, maximum).round()}'
            : null,
        hint: tr('双击恢复默认宽度'),
        onIncrease: width < maximum ? () => change(width + 20) : null,
        onDecrease: width > minimum ? () => change(width - 20) : null,
        onTap: () => change(0),
        child: Tooltip(
          message: tr('拖动调整详情栏宽度，双击恢复'),
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            child: GestureDetector(
              key: const ValueKey('library-preview-resize'),
              behavior: HitTestBehavior.opaque,
              onDoubleTap: () => change(0),
              onHorizontalDragStart: (_) {
                _resizingPreview = true;
                _previewWidth = width;
              },
              onHorizontalDragUpdate: (event) =>
                  change(_previewWidth - event.delta.dx, save: false),
              onHorizontalDragEnd: (_) => finishDrag(),
              onHorizontalDragCancel: finishDrag,
              child: SizedBox(
                width: 8,
                child: Center(
                  child: ColoredBox(
                    color: palette.separator,
                    child: const SizedBox(width: 1, height: double.infinity),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      SizedBox(
        key: const ValueKey('library-table-preview'),
        width: width,
        child: preview,
      ),
    ];
  }

  Widget _table(BuildContext context, List<T> filtered) => LayoutBuilder(
    builder: (context, constraints) {
      final palette = CNPalette.of(context);
      final mac = usesDesktopLibraryChrome(context);
      final visibleColumns = widget.visibleColumns;
      final styles = widget.columnStyles;
      const leadingInset = 12.0;
      const menuWidth = 36.0;
      final onEditMetadata = widget.onEditMetadata;
      final touch = CNTheme.usesTouchLayout(context);
      final rowHeight = touch && onEditMetadata != null ? 44.0 : 34.0;
      final editWidth = onEditMetadata == null || widget.batchSelection != null
          ? 0.0
          : touch
          ? 44.0
          : 30.0;
      final editStyle = IconButton.styleFrom(
        foregroundColor: palette.textSecondary,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        padding: EdgeInsets.zero,
      );
      final titleName = LibraryListColumn.title.name;
      final byId = {for (final column in widget.columns) column.column: column};
      final columns = [
        _titleColumn,
        for (final id in LibraryListColumn.ordered(
          byId.keys,
          widget.columnOrder,
        ))
          if (byId[id] case final column?
              when visibleColumns?.contains(id.name) ??
                  (id.showAutomatically &&
                      constraints.maxWidth >= column.minTableWidth))
            column,
      ];
      final widths = [
        for (final column in columns)
          if (_columnWidths[column.column.name] case final width?
              when width.isFinite)
            _clampWidth(column.column, width)
          else
            column.width,
      ];
      final fixedWidth = widths
          .skip(1)
          .fold(
            leadingInset + menuWidth + editWidth,
            (sum, width) => sum + width,
          );
      final hasManualWidth = columns.any(
        (column) => _columnWidths.containsKey(column.column.name),
      );
      final minimumWidth =
          fixedWidth +
          (visibleColumns == null && !hasManualWidth ? 110.0 : widths.first);
      final tableWidth = math.max(constraints.maxWidth, minimumWidth);
      if (!_columnWidths.containsKey(titleName)) {
        widths[0] = tableWidth - fixedWidth;
      }
      final scrollsHorizontally = tableWidth > constraints.maxWidth;
      final items = _orderedItems(columns, filtered);
      final itemIndices = {
        for (final (index, item) in items.indexed) widget.itemId(item): index,
      };
      Widget cell(T item, int index, {required bool selecting}) {
        final column = columns[index];
        final template = styles[column.column.name]?.template;
        return SizedBox(
          width: widths[index],
          child: Padding(
            padding: EdgeInsets.only(left: index == 0 ? 0 : 8, right: 8),
            child: selecting && column.buildCell != null
                ? const SizedBox.shrink()
                : column.buildCell?.call(item) ??
                      Align(
                        alignment: Alignment.centerLeft,
                        child:
                            (template == null
                                ? column.buildValue?.call(item)
                                : null) ??
                            libraryTableCell(
                              column.column,
                              column.formatValue(item, template),
                              palette,
                              textStyle: _tableTextStyle(
                                palette,
                                primary: index == 0,
                              ),
                              customTemplate: template != null,
                            ),
                      ),
          ),
        );
      }

      final linksIndex = columns.indexWhere(
        (column) => column.buildCell != null,
      );

      final rowBackground = mac ? palette.canvas : palette.surfaceElevated;
      final evenRow = rowBackground;
      final oddRow = Color.lerp(
        rowBackground,
        palette.sidebar,
        mac ? .48 : .30,
      );
      final selectionTint = palette.accent.withValues(
        alpha: mac ? (palette.dark ? .30 : .18) : (palette.dark ? .22 : .13),
      );
      final selectedRow = mac
          ? Color.alphaBlend(selectionTint, rowBackground)
          : selectionTint;

      final table = Column(
        children: [
          Material(
            color: mac
                ? palette.sidebar
                : Color.lerp(palette.surfaceElevated, palette.sidebar, .68),
            child: SizedBox(
              height: 32,
              child: Padding(
                padding: EdgeInsets.only(left: leadingInset + editWidth),
                child: Row(
                  children: [
                    for (final (index, column) in columns.indexed)
                      _headerCell(context, column, widths[index], widths.first),
                  ],
                ),
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: items.isEmpty && widget.filters.isNotEmpty
                ? Center(child: Text(tr('没有符合筛选条件的漫画')))
                : ListView.builder(
                    primary: false,
                    itemExtent: rowHeight,
                    itemCount: items.length,
                    findChildIndexCallback: (key) =>
                        key is ValueKey ? itemIndices[key.value] : null,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final id = widget.itemId(item);
                      final batchSelected = widget.batchSelection?.contains(id);
                      final selecting = batchSelected != null;
                      final selected = batchSelected ?? id == _selectedId;
                      void showMenuAt(Offset point) {
                        _select(item);
                        widget.onContextMenu?.call(context, item, point);
                      }

                      void editMetadata() {
                        _select(item);
                        onEditMetadata?.call(item);
                      }

                      Widget rowArea(
                        Widget child,
                        FocusNode? rowFocus, {
                        bool primary = true,
                      }) {
                        final area = GestureDetector(
                          onLongPressStart:
                              selecting || widget.onContextMenu == null
                              ? null
                              : (details) => showMenuAt(details.globalPosition),
                          child: InkWell(
                            canRequestFocus: !mac || primary,
                            focusNode: primary ? rowFocus : null,
                            splashFactory: mac ? NoSplash.splashFactory : null,
                            hoverColor: mac
                                ? palette.textPrimary.withValues(alpha: .05)
                                : null,
                            focusColor: mac
                                ? palette.accent.withValues(alpha: .24)
                                : null,
                            onTapDown: selecting ? null : (_) => _select(item),
                            onTap: selecting
                                ? () => widget.onToggleBatchItem?.call(id)
                                : () {
                                    rowFocus?.requestFocus();
                                    _select(item);
                                  },
                            onDoubleTap: selecting
                                ? null
                                : () => widget.onOpen(item),
                            onSecondaryTapDown:
                                selecting || widget.onContextMenu == null
                                ? null
                                : (details) =>
                                      showMenuAt(details.globalPosition),
                            child: child,
                          ),
                        );
                        if (!mac || !primary || selecting) return area;
                        return CallbackShortcuts(
                          bindings: {
                            const SingleActivator(
                              LogicalKeyboardKey.enter,
                            ): () =>
                                widget.onOpen(item),
                            if (onEditMetadata != null)
                              const SingleActivator(LogicalKeyboardKey.f2):
                                  editMetadata,
                          },
                          child: area,
                        );
                      }

                      Widget cells(int start, int end) => Row(
                        children: [
                          if (start == 0) const SizedBox(width: leadingInset),
                          for (var index = start; index < end; index++)
                            cell(item, index, selecting: selecting),
                        ],
                      );

                      Widget content(FocusNode? rowFocus) => Material(
                        color: selected
                            ? selectedRow
                            : index.isOdd
                            ? oddRow
                            : evenRow,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (editWidth > 0)
                              SizedBox(
                                width: editWidth,
                                child: IconButton(
                                  tooltip: tr('编辑元数据'),
                                  onPressed: editMetadata,
                                  icon: Icon(
                                    CupertinoIcons.pencil,
                                    size: touch ? 18 : 15,
                                  ),
                                  style: editStyle,
                                ),
                              ),
                            if (linksIndex < 0 || selecting)
                              Expanded(
                                child: rowArea(
                                  cells(0, columns.length),
                                  rowFocus,
                                ),
                              )
                            else ...[
                              rowArea(cells(0, linksIndex), rowFocus),
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onLongPressStart: widget.onContextMenu == null
                                    ? null
                                    : (details) =>
                                          showMenuAt(details.globalPosition),
                                onSecondaryTapDown: widget.onContextMenu == null
                                    ? null
                                    : (details) =>
                                          showMenuAt(details.globalPosition),
                                child: cell(item, linksIndex, selecting: false),
                              ),
                              Expanded(
                                child: rowArea(
                                  cells(linksIndex + 1, columns.length),
                                  rowFocus,
                                  primary: false,
                                ),
                              ),
                            ],
                            SizedBox(
                              width: 32,
                              child: selecting
                                  ? Checkbox.adaptive(
                                      value: batchSelected,
                                      onChanged: (_) =>
                                          widget.onToggleBatchItem?.call(id),
                                    )
                                  : widget.menu(context, item),
                            ),
                            const SizedBox(width: 4),
                          ],
                        ),
                      );

                      return Semantics(
                        key: ValueKey(id),
                        selected: selected,
                        child: mac && !selecting && onEditMetadata != null
                            ? _LibraryTableRowFocus(content)
                            : content(null),
                      );
                    },
                  ),
          ),
        ],
      );
      return Scrollbar(
        controller: _horizontalScroll,
        thumbVisibility: scrollsHorizontally,
        scrollbarOrientation: ScrollbarOrientation.bottom,
        notificationPredicate: (notification) =>
            notification.depth == 0 &&
            notification.metrics.axis == Axis.horizontal,
        child: SingleChildScrollView(
          controller: _horizontalScroll,
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.only(bottom: scrollsHorizontally ? 10 : 0),
          child: SizedBox(width: tableWidth, child: table),
        ),
      );
    },
  );
}

class _LibraryTableRowFocus extends StatefulWidget {
  const _LibraryTableRowFocus(this.builder);

  final Widget Function(FocusNode) builder;

  @override
  State<_LibraryTableRowFocus> createState() => _LibraryTableRowFocusState();
}

class _LibraryTableRowFocusState extends State<_LibraryTableRowFocus> {
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_focusNode);
}

enum _ColumnAction { filter, fit, reset }

double _minimumWidth(LibraryListColumn column) => switch (column) {
  LibraryListColumn.title => 88,
  LibraryListColumn.relatedLinks => 62,
  _ => 48,
};

double _clampWidth(LibraryListColumn column, double width) =>
    width.clamp(_minimumWidth(column), 900.0).toDouble();

String? _sortableText(String value) {
  final trimmed = value.trim();
  return trimmed.isEmpty || trimmed == '—' ? null : trimmed;
}

int _compareColumnValues(Comparable left, Comparable right) {
  if (left is String || right is String) {
    return _compareText(left.toString(), right.toString());
  }
  return left.compareTo(right);
}

final _textParts = RegExp(r'\d+|\D+');

int _compareText(String left, String right) {
  final a = _textParts.allMatches(left.toLowerCase()).iterator;
  final b = _textParts.allMatches(right.toLowerCase()).iterator;
  while (a.moveNext()) {
    if (!b.moveNext()) return 1;
    final first = a.current[0]!;
    final second = b.current[0]!;
    final firstNumber = int.tryParse(first);
    final secondNumber = int.tryParse(second);
    final order = firstNumber != null && secondNumber != null
        ? firstNumber.compareTo(secondNumber)
        : first.compareTo(second);
    if (order != 0) return order;
  }
  return b.moveNext() ? -1 : 0;
}

TextStyle _tableTextStyle(
  CNPalette palette, {
  bool header = false,
  bool primary = false,
}) => TextStyle(
  fontSize: header ? 11 : 13,
  fontWeight: header || primary ? FontWeight.w600 : FontWeight.w400,
  color: primary && !header ? palette.textPrimary : palette.textSecondary,
);

class _LibraryPreview extends StatelessWidget {
  const _LibraryPreview({required this.data, required this.compact});

  final LibraryTablePreviewData? data;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final preview = data;
    if (preview == null) {
      return ColoredBox(
        color: palette.sidebar.withValues(alpha: .55),
        child: Center(
          child: Text(
            tr('选择一行查看封面'),
            style: TextStyle(fontSize: 12, color: palette.textSecondary),
          ),
        ),
      );
    }
    final cover = ClipRRect(
      borderRadius: CNRadius.card,
      child: AspectRatio(
        aspectRatio: CNLayout.posterAspectRatio,
        child: preview.cover,
      ),
    );
    final metadata = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        OverflowBar(
          spacing: 8,
          overflowSpacing: 3,
          overflowAlignment: OverflowBarAlignment.center,
          children: [
            Text(
              preview.title,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (preview.originalTitle case final original?)
              Text(
                original,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: palette.textSecondary),
              ),
          ],
        ),
        if (preview.relatedLinks case final links?)
          Padding(
            padding: const EdgeInsets.only(top: 5, bottom: 3),
            child: links,
          ),
        const SizedBox(height: 8),
        for (final (label, value) in preview.facts)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 48,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.textSecondary,
                    ),
                  ),
                ),
                Expanded(
                  child: libraryTableCell(
                    LibraryListColumn.values
                            .where(
                              (column) =>
                                  column.label == label ||
                                  column.seriesLabel == label,
                            )
                            .firstOrNull ??
                        LibraryListColumn.title,
                    value,
                    palette,
                    textStyle: CNTheme.withSystemFont(
                      const TextStyle(fontSize: 12),
                    ),
                    wrapText: true,
                  ),
                ),
              ],
            ),
          ),
        if (preview.description case final description?) ...[
          const SizedBox(height: 4),
          Text(
            description,
            maxLines: 6,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.4,
              color: palette.textSecondary,
            ),
          ),
        ],
        Wrap(spacing: 4, children: preview.actions),
      ],
    );
    return ColoredBox(
      color: palette.sidebar.withValues(alpha: .55),
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(12),
        child: compact
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 64, child: cover),
                  const SizedBox(width: 12),
                  Expanded(child: metadata),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 182),
                      child: cover,
                    ),
                  ),
                  const SizedBox(height: 12),
                  metadata,
                ],
              ),
      ),
    );
  }
}
