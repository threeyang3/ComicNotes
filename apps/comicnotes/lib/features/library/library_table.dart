import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';
import 'library_columns.dart';
import 'library_context_menu.dart';

class LibraryTableColumn<T> {
  const LibraryTableColumn({
    required this.column,
    required this.width,
    required this.value,
    this.minTableWidth = 0,
    this.fields,
    this.label,
    this.sortValue,
  });

  final LibraryListColumn column;
  final double width, minTableWidth;
  final String Function(T) value;
  final Map<String, String> Function(T)? fields;
  final String? label;
  final Comparable? Function(T)? sortValue;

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
    this.subtitle,
    this.description,
    required this.facts,
    required this.actions,
  });

  final Widget cover;
  final String title;
  final String? subtitle, description;
  final List<(String, String)> facts;
  final List<Widget> actions;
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
    this.onContextMenu,
    this.batchSelection,
    this.onToggleBatchItem,
    this.titleLabel = '书名',
    this.visibleColumns,
    this.columnStyles = const {},
    this.columnWidths = const {},
    this.onColumnWidthsChanged,
    this.sortResetKey,
  });

  final List<T> items;
  final Object Function(T) itemId;
  final String Function(T) title;
  final List<LibraryTableColumn<T>> columns;
  final Widget Function(BuildContext, T) menu;
  final LibraryTablePreviewData Function(T) preview;
  final ValueChanged<T> onOpen;
  final void Function(BuildContext, T, Offset)? onContextMenu;
  final Set<Object>? batchSelection;
  final ValueChanged<Object>? onToggleBatchItem;
  final String titleLabel;
  final Set<String>? visibleColumns;
  final Map<String, LibraryColumnStyle> columnStyles;
  final Map<String, double> columnWidths;
  final ValueChanged<Map<String, double>>? onColumnWidthsChanged;
  final Object? sortResetKey;

  @override
  State<LibraryTable<T>> createState() => _LibraryTableState<T>();
}

class _LibraryTableState<T> extends State<LibraryTable<T>> {
  final _horizontalScroll = ScrollController();
  late Map<String, double> _columnWidths = Map.of(widget.columnWidths);
  Object? _selectedId;
  LibraryListColumn? _sortColumn;
  bool _ascending = true;
  List<T>? _sortedItems;
  bool _dragChangedWidth = false;

  @override
  void dispose() {
    _horizontalScroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LibraryTable<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    if (_selectedId != null &&
        !widget.items.any((item) => widget.itemId(item) == _selectedId)) {
      _selectedId = null;
    }
  }

  void _select(T item) {
    final id = widget.itemId(item);
    if (id != _selectedId) setState(() => _selectedId = id);
  }

  List<T> _orderedItems(List<LibraryTableColumn<T>> columns) {
    final sort = columns
        .where((column) => column.column == _sortColumn)
        .firstOrNull;
    if (sort == null) return widget.items;
    return _sortedItems ??= _sortItems(sort);
  }

  List<T> _sortItems(LibraryTableColumn<T> column) {
    final sortValue = column.sortValue;
    final template = widget.columnStyles[column.column.name]?.template;
    final keys = [
      for (final (index, item) in widget.items.indexed)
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
    final label =
        widget.columnStyles[id.name]?.title ?? column.label ?? id.label;
    final sorted = _sortColumn == id;
    final direction = _ascending ? '升序' : '降序';
    final increase = _clampWidth(id, width + 16);
    final decrease = _clampWidth(id, width - 16);
    void fit() => _fitColumn(context, column, label, titleWidth);
    Future<void> showColumnMenu(Offset position) async {
      final action =
          await showLibraryContextMenu<_ColumnAction>(context, position, [
            libraryContextMenuItem(
              value: _ColumnAction.fit,
              icon: CupertinoIcons.resize_h,
              label: '适应内容宽度',
            ),
            if (_columnWidths.containsKey(id.name))
              libraryContextMenuItem(
                value: _ColumnAction.reset,
                icon: CupertinoIcons.arrow_counterclockwise,
                label: '恢复默认列宽',
              ),
          ]);
      if (!context.mounted) return;
      switch (action) {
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
              button: true,
              value: sorted ? direction : null,
              hint: sorted ? '切换排序方向' : '按此列排序',
              child: InkWell(
                key: ValueKey('library-column-header-${id.name}'),
                mouseCursor: SystemMouseCursors.click,
                onTap: () => _sortBy(id),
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
                          style: _tableTextStyle(palette, header: true),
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
                          color: palette.textSecondary,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          Semantics(
            label: '$label列宽',
            value: '${width.round()}',
            hint: '双击适应内容宽度',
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
                message: '拖动调整列宽，双击适应内容',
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
    final selected = widget.items
        .where((item) => widget.itemId(item) == _selectedId)
        .firstOrNull;
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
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
                    Expanded(child: _table(context)),
                    if (!selecting) ...[
                      const VerticalDivider(width: 1),
                      SizedBox(
                        width: (constraints.maxWidth * .29)
                            .clamp(160, 252)
                            .toDouble(),
                        child: preview,
                      ),
                    ],
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(child: _table(context)),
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
    );
  }

  Widget _table(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final palette = CNPalette.of(context);
      final visibleColumns = widget.visibleColumns;
      final styles = widget.columnStyles;
      const leadingInset = 12.0;
      const menuWidth = 36.0;
      const minimumTitleWidth = 136.0;
      final titleName = LibraryListColumn.title.name;
      final columns = [
        LibraryTableColumn<T>(
          column: LibraryListColumn.title,
          label: widget.titleLabel,
          width: minimumTitleWidth,
          value: widget.title,
        ),
        for (final column in widget.columns)
          if (visibleColumns?.contains(column.column.name) ??
              (column.column.showAutomatically &&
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
          .fold(leadingInset + menuWidth, (sum, width) => sum + width);
      final hasManualWidth = columns.any(
        (column) => _columnWidths.containsKey(column.column.name),
      );
      final minimumWidth =
          fixedWidth +
          (visibleColumns == null && !hasManualWidth ? 0.0 : widths.first);
      final tableWidth = math.max(constraints.maxWidth, minimumWidth);
      if (!_columnWidths.containsKey(titleName)) {
        widths[0] = tableWidth - fixedWidth;
      }
      final scrollsHorizontally = tableWidth > constraints.maxWidth;
      final items = _orderedItems(columns);
      final itemIndices = {
        for (final (index, item) in items.indexed) widget.itemId(item): index,
      };
      Widget row(T item) => Padding(
        padding: const EdgeInsets.only(left: leadingInset),
        child: Row(
          children: [
            for (final (index, column) in columns.indexed)
              SizedBox(
                width: widths[index],
                child: Padding(
                  padding: EdgeInsets.only(left: index == 0 ? 0 : 8, right: 8),
                  child: _bodyCell(
                    column.formatValue(
                      item,
                      styles[column.column.name]?.template,
                    ),
                    palette,
                    primary: index == 0,
                    styled: styles.containsKey(column.column.name),
                  ),
                ),
              ),
          ],
        ),
      );

      final table = Column(
        children: [
          Material(
            color: palette.sidebar,
            child: SizedBox(
              height: 32,
              child: Padding(
                padding: const EdgeInsets.only(left: leadingInset),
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
            child: ListView.builder(
              primary: false,
              itemExtent: 34,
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

                return Semantics(
                  key: ValueKey(id),
                  selected: selected,
                  child: Material(
                    color: selected
                        ? palette.accent.withValues(
                            alpha: palette.dark ? .22 : .13,
                          )
                        : index.isOdd
                        ? palette.sidebar.withValues(alpha: .55)
                        : Colors.transparent,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: GestureDetector(
                            onLongPressStart:
                                selecting || widget.onContextMenu == null
                                ? null
                                : (details) =>
                                      showMenuAt(details.globalPosition),
                            child: InkWell(
                              onTapDown: selecting
                                  ? null
                                  : (_) => _select(item),
                              onTap: selecting
                                  ? () => widget.onToggleBatchItem?.call(id)
                                  : () => _select(item),
                              onDoubleTap: selecting
                                  ? null
                                  : () => widget.onOpen(item),
                              onSecondaryTapDown:
                                  selecting || widget.onContextMenu == null
                                  ? null
                                  : (details) =>
                                        showMenuAt(details.globalPosition),
                              child: row(item),
                            ),
                          ),
                        ),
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
                  ),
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

enum _ColumnAction { fit, reset }

double _minimumWidth(LibraryListColumn column) =>
    column == LibraryListColumn.title ? 88 : 48;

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

Widget _bodyCell(
  String value,
  CNPalette palette, {
  required bool primary,
  required bool styled,
}) {
  final text = Text(
    value,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: _tableTextStyle(palette, primary: primary),
  );
  return styled && value.isNotEmpty
      ? Tooltip(
          message: value,
          triggerMode: TooltipTriggerMode.manual,
          excludeFromSemantics: true,
          child: text,
        )
      : text;
}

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
            '选择一行查看封面',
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
        Text(
          preview.title,
          style: Theme.of(
            context,
          ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
        ),
        if (preview.subtitle case final subtitle?)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              subtitle,
              style: TextStyle(fontSize: 12, color: palette.textSecondary),
            ),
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
                  child: Text(value, style: const TextStyle(fontSize: 12)),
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
