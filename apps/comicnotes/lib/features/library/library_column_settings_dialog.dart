import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/app_preferences.dart';
import 'library_columns.dart';

Future<({Set<String>? columns, Map<String, LibraryColumnStyle> styles})?>
showLibraryColumnSettings(
  BuildContext context, {
  required bool singleBooks,
  required Set<String>? initialColumns,
  required Map<String, LibraryColumnStyle> initialStyles,
}) {
  final columns = singleBooks
      ? LibraryListColumn.singleBook
      : LibraryListColumn.series;
  String columnLabel(LibraryListColumn column) =>
      singleBooks ? column.label : column.seriesLabel;
  final titleLabel = singleBooks ? '书名' : '作品';
  final selected =
      initialColumns?.toSet() ??
      {
        for (final column in columns)
          if (column.showAutomatically) column.name,
      };
  final styles = Map<String, LibraryColumnStyle>.of(initialStyles);
  var automatic = initialColumns == null;
  return showDialog<
    ({Set<String>? columns, Map<String, LibraryColumnStyle> styles})
  >(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) {
        Widget styleButton(LibraryListColumn column, String label) =>
            IconButton(
              tooltip: '自定义$label',
              icon: const Icon(Icons.edit_outlined, size: 17),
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

        void apply({required bool auto}) => Navigator.pop(context, (
          columns: auto ? null : selected,
          styles: styles,
        ));

        return CNDialog(
          maxWidth: 420,
          title: Text(singleBooks ? '单本栏目' : '系列栏目'),
          content: SizedBox(
            width: 360,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CNSwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('按窗口宽度自动调整'),
                  value: automatic,
                  onChanged: (value) => refresh(() => automatic = value),
                ),
                const Divider(height: 12),
                ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.only(left: 12),
                  title: Text(
                    styles[LibraryListColumn.title.name]?.title ?? titleLabel,
                  ),
                  subtitle: const Text('始终显示'),
                  trailing: styleButton(LibraryListColumn.title, titleLabel),
                ),
                for (final column in columns)
                  Row(
                    children: [
                      Expanded(
                        child: CNCheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            styles[column.name]?.title ?? columnLabel(column),
                          ),
                          subtitle: styles[column.name]?.title == null
                              ? null
                              : Text(columnLabel(column)),
                          value: selected.contains(column.name),
                          onChanged: (checked) => refresh(() {
                            automatic = false;
                            if (checked == true) {
                              selected.add(column.name);
                            } else {
                              selected.remove(column.name);
                            }
                          }),
                        ),
                      ),
                      styleButton(column, columnLabel(column)),
                    ],
                  ),
              ],
            ),
          ),
          actions: [
            if (initialColumns != null)
              TextButton(
                onPressed: () => apply(auto: true),
                child: const Text('恢复自动'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => apply(auto: automatic),
              child: const Text('应用'),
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
      title: Text('自定义${widget.label}'),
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
                labelText: '栏目名称',
                hintText: widget.label,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _template,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: '内容格式',
                hintText: '{值}',
              ),
            ),
            const SizedBox(height: 6),
            Text('可用占位符 ${column.tokens.join('、')}。留空使用默认格式。'),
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
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('确定')),
      ],
    );
  }
}
