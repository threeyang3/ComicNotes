import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'author_filter.dart';
import 'author_filter_button.dart';
import 'library_columns.dart';
import 'publication_status.dart';
import 'shelf_filter.dart';

enum _FilterOperator {
  contains('包含'),
  equals('等于'),
  atLeast('大于或等于'),
  atMost('小于或等于'),
  empty('为空'),
  present('不为空');

  const _FilterOperator(this._label);
  final String _label;
  String get label => tr(_label);

  bool get needsValue => this != empty && this != present;
}

class LibraryTableFilter {
  const LibraryTableFilter._(this.column, this._operator, [this._value = '']);

  final LibraryListColumn column;
  final _FilterOperator _operator;
  final String _value;

  bool matches(String raw, num? number) {
    final text = japaneseSearchKey(raw.trim());
    final query = japaneseSearchKey(_value.trim());
    final empty = text.isEmpty || text == '—';
    return switch (_operator) {
      _FilterOperator.contains => !empty && text.contains(query),
      _FilterOperator.equals => !empty && text == query,
      _FilterOperator.atLeast =>
        !empty && number != null && number >= double.parse(query),
      _FilterOperator.atMost =>
        !empty && number != null && number <= double.parse(query),
      _FilterOperator.empty => empty,
      _FilterOperator.present => !empty,
    };
  }

  bool get _valid =>
      !_operator.needsValue ||
      (_operator == _FilterOperator.atLeast ||
              _operator == _FilterOperator.atMost
          ? double.tryParse(_value.trim())?.isFinite == true
          : _value.trim().isNotEmpty);
}

typedef LibraryFilterColumn = ({
  LibraryListColumn column,
  String label,
  List<String> values,
});

typedef LibraryQuickFilters = ({
  LibraryReadingFilter reading,
  LibraryPublicationFilter publication,
  LibraryAuthorFilter author,
});

const emptyLibraryQuickFilters = (
  reading: LibraryReadingFilter.all,
  publication: LibraryPublicationFilter.all,
  author: LibraryAuthorFilter.all(),
);

int libraryQuickFilterCount(LibraryQuickFilters filters) =>
    (filters.reading == LibraryReadingFilter.all ? 0 : 1) +
    (filters.publication == LibraryPublicationFilter.all ? 0 : 1) +
    (filters.author.isAll ? 0 : 1);

typedef LibraryFilterSelection = ({
  LibraryQuickFilters quick,
  List<LibraryTableFilter> fields,
});

Future<LibraryFilterSelection?> showLibraryFilters(
  BuildContext context, {
  required LibraryQuickFilters initialQuick,
  required List<LibraryAuthorOption> authors,
  required List<LibraryFilterColumn> columns,
  required List<LibraryTableFilter> filters,
  LibraryListColumn? initialColumn,
  bool showPublicationStatus = true,
}) {
  if (!showPublicationStatus) {
    initialQuick = (
      reading: initialQuick.reading,
      publication: LibraryPublicationFilter.all,
      author: initialQuick.author,
    );
    columns = [
      for (final field in columns)
        if (field.column != LibraryListColumn.publicationStatus) field,
    ];
    filters = [
      for (final filter in filters)
        if (filter.column != LibraryListColumn.publicationStatus) filter,
    ];
  }
  var quick = initialQuick;
  LibraryTableFilter draft(LibraryListColumn column) => LibraryTableFilter._(
    column,
    _usesOptions(column) ? _FilterOperator.equals : _FilterOperator.contains,
  );

  var nextId = 0;
  final conditions = [
    ...filters,
    if (initialColumn != null &&
        columns.any((field) => field.column == initialColumn) &&
        !filters.any((filter) => filter.column == initialColumn))
      draft(initialColumn),
  ];
  final ids = [for (final _ in conditions) nextId++];
  return showDialog<LibraryFilterSelection>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => CNDialog(
        title: Text(tr('筛选')),
        maxWidth: 540,
        content: SizedBox(
          width: 490,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _QuickFilterPresets(
                filters: quick,
                authors: authors,
                showPublicationStatus: showPublicationStatus,
                onChanged: (value) => refresh(() => quick = value),
              ),
              if (columns.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Divider(height: 1),
                ),
                Text(
                  tr('字段条件'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
              ],
              if (conditions.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(tr('同时满足以下条件')),
                ),
              for (final (index, filter) in conditions.indexed)
                Padding(
                  key: ValueKey(ids[index]),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _FilterRow(
                    filter: filter,
                    columns: columns,
                    onField: (column) =>
                        refresh(() => conditions[index] = draft(column)),
                    onOperator: (operator) => refresh(() {
                      conditions[index] = LibraryTableFilter._(
                        filter.column,
                        operator,
                      );
                    }),
                    onValue: (value) => refresh(() {
                      conditions[index] = LibraryTableFilter._(
                        filter.column,
                        filter._operator,
                        value,
                      );
                    }),
                    onRemove: () => refresh(() {
                      conditions.removeAt(index);
                      ids.removeAt(index);
                    }),
                  ),
                ),
              if (columns.isNotEmpty)
                TextButton.icon(
                  onPressed: () => refresh(() {
                    conditions.add(draft(columns.first.column));
                    ids.add(nextId++);
                  }),
                  icon: const Icon(CupertinoIcons.plus, size: 14),
                  label: Text(tr('添加条件')),
                ),
            ],
          ),
        ),
        actions: [
          if (filters.isNotEmpty || libraryQuickFilterCount(initialQuick) > 0)
            TextButton(
              onPressed: () => Navigator.pop(context, (
                quick: emptyLibraryQuickFilters,
                fields: const <LibraryTableFilter>[],
              )),
              child: Text(tr('清除筛选')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: conditions.every((filter) => filter._valid)
                ? () =>
                      Navigator.pop(context, (quick: quick, fields: conditions))
                : null,
            child: Text(tr('应用筛选')),
          ),
        ],
      ),
    ),
  );
}

class _QuickFilterPresets extends StatelessWidget {
  const _QuickFilterPresets({
    required this.filters,
    required this.authors,
    required this.showPublicationStatus,
    required this.onChanged,
  });

  final LibraryQuickFilters filters;
  final List<LibraryAuthorOption> authors;
  final bool showPublicationStatus;
  final ValueChanged<LibraryQuickFilters> onChanged;

  @override
  Widget build(BuildContext context) {
    final commonAuthors = [...authors]
      ..sort((a, b) {
        final count = b.seriesCount.compareTo(a.seriesCount);
        return count == 0 ? a.key.compareTo(b.key) : count;
      });
    final presets = {
      for (final option
          in commonAuthors.where((author) => author.key.isNotEmpty).take(4))
        option.key: option.label,
      for (final option in authors)
        if (filters.author.keys.contains(option.key)) option.key: option.label,
      for (final key in filters.author.keys)
        if (!authors.any((author) => author.key == key))
          key: key.isEmpty ? tr('未填写作者') : key,
    };

    void setAuthor(LibraryAuthorFilter author) => onChanged((
      reading: filters.reading,
      publication: filters.publication,
      author: author,
    ));

    Widget row(String label, List<Widget> items) => Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: SizedBox(
              width: 62,
              child: Text(label, style: const TextStyle(fontSize: 12)),
            ),
          ),
          Expanded(child: Wrap(spacing: 6, runSpacing: 4, children: items)),
        ],
      ),
    );
    return Column(
      children: [
        row(tr('阅读状态'), [
          for (final value in LibraryReadingFilter.values)
            _PresetChip(
              key: ValueKey('reading-preset-${value.name}'),
              label: value.label,
              selected: filters.reading == value,
              onPressed: () => onChanged((
                reading: value,
                publication: filters.publication,
                author: filters.author,
              )),
            ),
        ]),
        if (showPublicationStatus)
          row(tr('连载状态'), [
            for (final value in LibraryPublicationFilter.values)
              _PresetChip(
                key: ValueKey('publication-preset-${value.name}'),
                label: value.label,
                selected: filters.publication == value,
                onPressed: () => onChanged((
                  reading: filters.reading,
                  publication: value,
                  author: filters.author,
                )),
              ),
          ]),
        row(tr('作者'), [
          _PresetChip(
            key: const ValueKey('author-preset-all'),
            label: tr('全部作者'),
            selected: filters.author.isAll,
            onPressed: () => setAuthor(const LibraryAuthorFilter.all()),
          ),
          for (final option in presets.entries)
            _PresetChip(
              key: ValueKey('author-preset-${option.key}'),
              label: option.value,
              selected: filters.author.keys.contains(option.key),
              onPressed: () {
                final keys = {...filters.author.keys};
                if (!keys.add(option.key)) keys.remove(option.key);
                setAuthor(LibraryAuthorFilter(keys));
              },
            ),
          TextButton.icon(
            onPressed: () async {
              final author = await showLibraryAuthorFilter(
                context,
                initial: filters.author,
                options: authors,
              );
              if (context.mounted && author != null) setAuthor(author);
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 7),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: CNTheme.withSystemFont(const TextStyle(fontSize: 12)),
            ),
            icon: const Icon(CupertinoIcons.search, size: 13),
            label: Text(tr('查找作者')),
          ),
        ]),
      ],
    );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          backgroundColor: selected ? palette.selected : palette.sidebar,
          foregroundColor: selected ? palette.accent : palette.textSecondary,
          minimumSize: const Size(0, 28),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: CNTheme.withSystemFont(
            TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

bool _usesOptions(LibraryListColumn column) => switch (column) {
  LibraryListColumn.publicationStatus ||
  LibraryListColumn.edition ||
  LibraryListColumn.format ||
  LibraryListColumn.file => true,
  _ => false,
};

bool _hasNumber(LibraryListColumn column) => switch (column) {
  LibraryListColumn.volumes ||
  LibraryListColumn.localFiles ||
  LibraryListColumn.progress => true,
  _ => false,
};

class _FilterRow extends StatelessWidget {
  const _FilterRow({
    required this.filter,
    required this.columns,
    required this.onField,
    required this.onOperator,
    required this.onValue,
    required this.onRemove,
  });

  final LibraryTableFilter filter;
  final List<LibraryFilterColumn> columns;
  final ValueChanged<LibraryListColumn> onField;
  final ValueChanged<_FilterOperator> onOperator;
  final ValueChanged<String> onValue;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final options = columns
        .firstWhere((item) => item.column == filter.column)
        .values;
    final discrete =
        _usesOptions(filter.column) &&
        filter._operator == _FilterOperator.equals &&
        options.isNotEmpty &&
        (filter._value.isEmpty || options.contains(filter._value));
    final numeric =
        filter._operator == _FilterOperator.atLeast ||
        filter._operator == _FilterOperator.atMost;
    return Row(
      children: [
        Expanded(
          child: CNDropdownButtonFormField<LibraryListColumn>(
            key: ValueKey(filter.column),
            initialValue: filter.column,
            isExpanded: true,
            decoration: InputDecoration(isDense: true, labelText: tr('字段')),
            items: [
              for (final field in columns)
                DropdownMenuItem(
                  value: field.column,
                  child: Text(field.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) {
              if (value != null) onField(value);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: CNDropdownButtonFormField<_FilterOperator>(
            key: ValueKey(filter._operator),
            initialValue: filter._operator,
            isExpanded: true,
            decoration: InputDecoration(isDense: true, labelText: tr('条件')),
            items: [
              for (final operator in _FilterOperator.values)
                if (operator != _FilterOperator.atLeast &&
                        operator != _FilterOperator.atMost ||
                    _hasNumber(filter.column))
                  DropdownMenuItem(
                    value: operator,
                    child: Text(
                      operator.label,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
            ],
            onChanged: (value) {
              if (value != null) onOperator(value);
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: !filter._operator.needsValue
              ? const SizedBox.shrink()
              : discrete
              ? CNDropdownButtonFormField<String>(
                  initialValue: filter._value.isEmpty ? null : filter._value,
                  isExpanded: true,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: tr('取值'),
                  ),
                  items: [
                    for (final value in options)
                      DropdownMenuItem(
                        value: value,
                        child: Text(value, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) onValue(value);
                  },
                )
              : TextFormField(
                  key: ValueKey((filter.column, filter._operator)),
                  initialValue: filter._value,
                  onChanged: onValue,
                  keyboardType: numeric
                      ? const TextInputType.numberWithOptions(decimal: true)
                      : TextInputType.text,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText:
                        numeric && filter.column == LibraryListColumn.progress
                        ? tr('百分比（0–100）')
                        : tr('取值'),
                  ),
                ),
        ),
        IconButton(
          tooltip: tr('移除此条件'),
          onPressed: onRemove,
          icon: const Icon(CupertinoIcons.xmark, size: 13),
        ),
      ],
    );
  }
}
