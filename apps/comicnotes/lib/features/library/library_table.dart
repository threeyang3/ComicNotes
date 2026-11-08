import 'dart:math' as math;

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';
import 'library_columns.dart';

class LibraryTableColumn<T> {
  const LibraryTableColumn({
    required this.column,
    required this.width,
    required this.value,
    this.minTableWidth = 0,
    this.fields,
  });

  final LibraryListColumn column;
  final double width, minTableWidth;
  final String Function(T) value;
  final Map<String, String> Function(T)? fields;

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

  @override
  State<LibraryTable<T>> createState() => _LibraryTableState<T>();
}

class _LibraryTableState<T> extends State<LibraryTable<T>> {
  final _horizontalScroll = ScrollController();
  Object? _selectedId;

  @override
  void dispose() {
    _horizontalScroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LibraryTable<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_selectedId != null &&
        !widget.items.any((item) => widget.itemId(item) == _selectedId)) {
      _selectedId = null;
    }
  }

  void _select(T item) {
    final id = widget.itemId(item);
    if (id != _selectedId) setState(() => _selectedId = id);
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
      final titleStyle = styles[LibraryListColumn.title.name];
      final columns = [
        for (final column in widget.columns)
          if (visibleColumns?.contains(column.column.name) ??
              (constraints.maxWidth >= column.minTableWidth))
            column,
      ];
      const leadingInset = 12.0;
      const menuWidth = 36.0;
      const minimumTitleWidth = 136.0;
      final minimumWidth = columns.fold(
        leadingInset + menuWidth + minimumTitleWidth,
        (width, column) => width + column.width,
      );
      final tableWidth = visibleColumns == null
          ? constraints.maxWidth
          : math.max(constraints.maxWidth, minimumWidth);
      final scrollsHorizontally = tableWidth > constraints.maxWidth;
      Widget row(String title, List<String> values, {bool header = false}) {
        Widget cell(String value, {bool primary = false, bool styled = false}) {
          final text = Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: header ? 11 : 13,
              fontWeight: header || primary ? FontWeight.w600 : FontWeight.w400,
              color: primary && !header
                  ? palette.textPrimary
                  : palette.textSecondary,
            ),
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

        return Padding(
          padding: const EdgeInsets.only(left: leadingInset),
          child: Row(
            children: [
              Expanded(
                child: cell(title, primary: true, styled: titleStyle != null),
              ),
              for (final (index, column) in columns.indexed)
                SizedBox(
                  width: column.width,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: cell(
                      values[index],
                      styled: styles.containsKey(column.column.name),
                    ),
                  ),
                ),
            ],
          ),
        );
      }

      final table = Column(
        children: [
          ColoredBox(
            color: palette.sidebar,
            child: SizedBox(
              height: 32,
              child: Row(
                children: [
                  Expanded(
                    child: row(titleStyle?.title ?? widget.titleLabel, [
                      for (final column in columns)
                        styles[column.column.name]?.title ??
                            column.column.label,
                    ], header: true),
                  ),
                  const SizedBox(width: menuWidth),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              primary: false,
              itemExtent: 34,
              itemCount: widget.items.length,
              itemBuilder: (context, index) {
                final item = widget.items[index];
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
                              child: row(
                                LibraryListColumn.title.formatValue(
                                  widget.title(item),
                                  titleStyle?.template,
                                ),
                                [
                                  for (final column in columns)
                                    column.formatValue(
                                      item,
                                      styles[column.column.name]?.template,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 32,
                          child: selecting
                              ? Checkbox(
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
