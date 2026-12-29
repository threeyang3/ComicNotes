import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';
import 'library_columns.dart';

typedef LibraryColumnSettings = ({
  Set<String>? columns,
  Map<String, LibraryColumnStyle> styles,
  List<String> order,
});

Future<LibraryColumnSettings?> showLibraryColumnSettings(
  BuildContext context, {
  required bool singleBooks,
  required Set<String>? initialColumns,
  required Map<String, LibraryColumnStyle> initialStyles,
  required List<String> initialOrder,
  bool showPublicationStatus = true,
}) {
  final allColumns = singleBooks
      ? LibraryListColumn.singleBook
      : LibraryListColumn.series;
  final defaults = [
    for (final column in allColumns)
      if (showPublicationStatus ||
          column != LibraryListColumn.publicationStatus)
        column,
  ];
  final initialSlots = LibraryListColumn.ordered(allColumns, initialOrder);
  final columns = initialSlots.where(defaults.contains).toList();
  String columnLabel(LibraryListColumn column) =>
      singleBooks ? column.label : column.seriesLabel;
  final titleLabel = singleBooks ? tr('书名') : tr('作品');
  final selected =
      initialColumns?.toSet() ??
      {
        for (final column in allColumns)
          if (column.showAutomatically) column.name,
      };
  final styles = Map<String, LibraryColumnStyle>.of(initialStyles);
  var automatic = initialColumns == null;
  return showDialog<LibraryColumnSettings>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        Widget styleButton(LibraryListColumn column, String label) =>
            IconButton(
              key: ValueKey('library-column-style-${column.name}'),
              tooltip: trf('自定义{label}', {'label': label}),
              icon: const Icon(CupertinoIcons.pencil, size: 15),
              style: CNCompactWindowToolbar.buttonStyle(context),
              onPressed: () async {
                final style = await showDialog<LibraryColumnStyle>(
                  context: context,
                  builder: (_) => _ColumnStyleDialog(
                    column: column,
                    label: label,
                    initial: styles[column.name],
                  ),
                );
                if (!context.mounted || style == null) return;
                refresh(() {
                  if (style.title == null && style.template == null) {
                    styles.remove(column.name);
                  } else {
                    styles[column.name] = style;
                  }
                });
              },
            );

        void apply({required bool auto}) {
          // Preserve the slot of the comic column while editing artbook columns.
          var index = 0;
          Navigator.pop(context, (
            columns: auto ? null : selected,
            styles: styles,
            order: [
              for (final slot in initialSlots)
                defaults.contains(slot) ? columns[index++].name : slot.name,
            ],
          ));
        }

        final palette = CNPalette.of(context);
        final enabled = automatic
            ? defaults.where((column) => column.showAutomatically).length
            : defaults.where((column) => selected.contains(column.name)).length;
        void useManualColumns() {
          if (!automatic) return;
          selected
            ..clear()
            ..addAll(
              allColumns
                  .where((column) => column.showAutomatically)
                  .map((column) => column.name),
            );
          automatic = false;
        }

        void changeMode(bool value) {
          if (value == automatic) return;
          refresh(() {
            if (value) {
              automatic = true;
            } else {
              useManualColumns();
            }
          });
        }

        void toggle(LibraryListColumn column, bool checked) => refresh(() {
          useManualColumns();
          if (checked) {
            selected.add(column.name);
          } else {
            selected.remove(column.name);
          }
        });

        final caption = TextStyle(fontSize: 11, color: palette.textSecondary);
        Widget fieldName(LibraryListColumn column, String label) => Text(
          styles[column.name]?.title ?? label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        );
        return CNDialog(
          maxWidth: 390,
          title: Text(singleBooks ? tr('单本栏目') : tr('系列栏目')),
          content: SizedBox(
            width: 346,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('显示方式'),
                        style: caption.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    CupertinoSlidingSegmentedControl<bool>(
                      groupValue: automatic,
                      children: {
                        true: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          child: Text(
                            tr('自动适配'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                        false: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          child: Text(
                            tr('自定义'),
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      },
                      onValueChanged: (value) {
                        if (value != null) changeMode(value);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 5),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(tr('拖动调整顺序'), style: caption),
                      Text(
                        automatic
                            ? tr('随窗口宽度调整')
                            : trf('显示 {enabled} / {total} 列', {
                                'enabled': enabled + 1,
                                'total': defaults.length + 1,
                              }),
                        style: caption,
                      ),
                    ],
                  ),
                ),
                Material(
                  color: palette.surfaceElevated,
                  shape: RoundedRectangleBorder(
                    borderRadius: CNRadius.surface,
                    side: BorderSide(color: palette.separator),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      SizedBox(
                        height: 36,
                        child: Row(
                          children: [
                            SizedBox(
                              width: 32,
                              child: Icon(
                                CupertinoIcons.lock,
                                size: 13,
                                color: palette.textTertiary,
                              ),
                            ),
                            const SizedBox(width: 28),
                            Expanded(
                              child: fieldName(
                                LibraryListColumn.title,
                                titleLabel,
                              ),
                            ),
                            Text(tr('始终显示'), style: caption),
                            const SizedBox(width: 4),
                            styleButton(LibraryListColumn.title, titleLabel),
                          ],
                        ),
                      ),
                      Divider(
                        height: 1,
                        thickness: 1,
                        color: palette.separator,
                      ),
                      SizedBox(
                        height: columns.length * 34,
                        child: ReorderableListView(
                          primary: false,
                          buildDefaultDragHandles: false,
                          itemExtent: 34,
                          onReorderItem: (oldIndex, newIndex) => refresh(() {
                            columns.insert(
                              newIndex,
                              columns.removeAt(oldIndex),
                            );
                          }),
                          children: [
                            for (final (index, column) in columns.indexed)
                              ColoredBox(
                                key: ValueKey(
                                  'library-column-option-${column.name}',
                                ),
                                color: index.isOdd
                                    ? palette.sidebar.withValues(alpha: .35)
                                    : Colors.transparent,
                                child: Row(
                                  children: [
                                    ReorderableDragStartListener(
                                      key: ValueKey(
                                        'library-column-reorder-${column.name}',
                                      ),
                                      index: index,
                                      // The dragged row is rebuilt in an Overlay.
                                      // Flutter tooltips in a reparented row can
                                      // mutate that Overlay during layout.
                                      child: Semantics(
                                        label: trf('拖动调整{label}的位置', {
                                          'label': columnLabel(column),
                                        }),
                                        child: MouseRegion(
                                          cursor: SystemMouseCursors.grab,
                                          child: SizedBox(
                                            width: 32,
                                            height: 34,
                                            child: Icon(
                                              CupertinoIcons.line_horizontal_3,
                                              size: 15,
                                              color: palette.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: MergeSemantics(
                                        child: InkWell(
                                          key: ValueKey(
                                            'library-column-visible-${column.name}',
                                          ),
                                          onTap: () => toggle(
                                            column,
                                            !(automatic
                                                ? column.showAutomatically
                                                : selected.contains(
                                                    column.name,
                                                  )),
                                          ),
                                          child: Row(
                                            children: [
                                              SizedBox(
                                                width: 28,
                                                height: 34,
                                                child: Checkbox.adaptive(
                                                  value: automatic
                                                      ? column.showAutomatically
                                                      : selected.contains(
                                                          column.name,
                                                        ),
                                                  onChanged: (value) => toggle(
                                                    column,
                                                    value == true,
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  materialTapTargetSize:
                                                      MaterialTapTargetSize
                                                          .shrinkWrap,
                                                ),
                                              ),
                                              Expanded(
                                                child: fieldName(
                                                  column,
                                                  columnLabel(column),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (column ==
                                        LibraryListColumn.relatedLinks)
                                      const SizedBox(width: 30)
                                    else
                                      styleButton(column, columnLabel(column)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            if (initialColumns != null)
              TextButton(
                onPressed: () => apply(auto: true),
                child: Text(tr('恢复自动')),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('取消')),
            ),
            FilledButton(
              onPressed: () => apply(auto: automatic),
              child: Text(tr('应用')),
            ),
          ],
        );
      },
    ),
  );
}

class _ColumnStyleDialog extends StatefulWidget {
  const _ColumnStyleDialog({
    required this.column,
    required this.label,
    this.initial,
  });

  final LibraryListColumn column;
  final String label;
  final LibraryColumnStyle? initial;

  @override
  State<_ColumnStyleDialog> createState() => _ColumnStyleDialogState();
}

class _ColumnStyleDialogState extends State<_ColumnStyleDialog> {
  late final _title = TextEditingController(text: widget.initial?.title);
  late final _template = TextEditingController(text: widget.initial?.template);

  void _save() {
    final title = _title.text.trim();
    final template = _template.text.trim();
    Navigator.pop<LibraryColumnStyle>(context, (
      title: title.isEmpty ? null : title,
      template: template.isEmpty ? null : template,
    ));
  }

  @override
  void dispose() {
    _title.dispose();
    _template.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final column = widget.column;
    final title = _title.text.trim();
    final template = _template.text.trim();
    final preview = column.formatValue(
      column.sampleValue,
      template,
      fields: column.sampleFields,
    );
    return CNDialog(
      maxWidth: 420,
      title: Text(trf('自定义{label}', {'label': widget.label})),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _title,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: tr('栏目名称'),
                hintText: widget.label,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _template,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: tr('内容格式'),
                hintText: '{值}', // l10n-ignore
              ),
            ),
            const SizedBox(height: 6),
            Text(
              trf('可用占位符 {tokens}。留空使用默认格式。', {
                'tokens': column.tokens.join('、'),
              }),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: CNPalette.of(context).sidebar,
                borderRadius: CNRadius.surface,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? widget.label : title,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(preview),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop<LibraryColumnStyle>(context, (
            title: null,
            template: null,
          )),
          child: Text(tr('恢复默认')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('确定'))),
      ],
    );
  }
}
