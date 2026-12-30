import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'publication_status.dart';
import 'author_filter.dart';
import 'author_filter_button.dart';
import 'edition_tags.dart';
import 'library_macos_chrome.dart';
import 'publication_section.dart';
import 'shelf_filter.dart';
import 'volume_display_name.dart';

enum _ShelfAddSort {
  title('书名升序'),
  titleDescending('书名降序'),
  recentAdded('最近导入'),
  recentRead('最近阅读');

  const _ShelfAddSort(this._label);
  final String _label;
  String get label => tr(_label);
}

/// Select from the whole library while keeping the destination shelf fixed.
class ShelfAddScreen extends StatefulWidget {
  const ShelfAddScreen({
    super.key,
    required this.catalog,
    required this.shelf,
    required this.entries,
    this.singleBooks = false,
    this.publicationFilter = LibraryPublicationFilter.all,
    this.readingFilter = LibraryReadingFilter.all,
    this.authorFilter = const LibraryAuthorFilter.all(),
  });

  final LibraryCatalog catalog;
  final Shelf shelf;
  final List<LibraryEntry> entries;
  final bool singleBooks;
  final LibraryPublicationFilter publicationFilter;
  final LibraryReadingFilter readingFilter;
  final LibraryAuthorFilter authorFilter;

  @override
  State<ShelfAddScreen> createState() => _ShelfAddScreenState();
}

class _ShelfAddScreenState extends State<ShelfAddScreen> {
  late bool _singleBooks = widget.singleBooks;
  late var _publication = widget.publicationFilter;
  late var _reading = widget.readingFilter;
  late var _author = widget.authorFilter;
  PublicationSection? _sectionFilter;
  var _sort = _ShelfAddSort.title;
  var _query = '';
  final _seriesSelection = <SeriesId>{};
  final _bookSelection = <DocumentId>{};
  var _busy = false;
  String? _error;

  // Read membership once on entry, without reloading page maps or artwork.
  late final _includedSeries = widget.catalog
      .seriesOnShelf(widget.shelf.id)
      .map((series) => series.id)
      .toSet();
  late final _includedBooks = widget.catalog
      .entriesOnShelf(widget.shelf.id, candidates: widget.entries)
      .map((entry) => entry.document.id)
      .toSet();
  late final _seriesRows = summarizeSeries(
    widget.entries,
  ).map((summary) => _ShelfChoice(summary.series, summary.documents)).toList();
  late final _bookRows = [
    for (final entry in widget.entries) _ShelfChoice(entry.series, [entry]),
  ];
  late final _hasPublicationStatus = widget.entries.any(
    (entry) => entry.hasPublicationStatus,
  );

  bool get _showPublicationStatus =>
      _hasPublicationStatus &&
      !(_singleBooks && _sectionFilter == PublicationSection.artbook);

  bool _alreadyIncluded(_ShelfChoice row) => _singleBooks
      ? _includedBooks.contains(row.entries.single.document.id)
      : _includedSeries.contains(row.series.id) &&
            row.entries.every(
              (entry) => _includedBooks.contains(entry.document.id),
            );

  bool _isSelected(_ShelfChoice row) => _singleBooks
      ? _bookSelection.contains(row.entries.single.document.id)
      : _seriesSelection.contains(row.series.id);

  void _select(_ShelfChoice row, bool selected) {
    if (_singleBooks) {
      final id = row.entries.single.document.id;
      selected ? _bookSelection.add(id) : _bookSelection.remove(id);
    } else {
      selected
          ? _seriesSelection.add(row.series.id)
          : _seriesSelection.remove(row.series.id);
    }
  }

  List<_ShelfChoice> _visibleRows() {
    final query = japaneseSearchKey(_query.trim());
    final section = _singleBooks ? _sectionFilter : null;
    final rows = (_singleBooks ? _bookRows : _seriesRows).where((row) {
      if (!_author.includes(row.series) ||
          (_showPublicationStatus &&
              _publication != LibraryPublicationFilter.all &&
              (!row.hasPublicationStatus ||
                  !_publication.includes(row.series))) ||
          !row.entries.any(_reading.includes) ||
          (section != null && !section.includes(row.entries.single))) {
        return false;
      }
      return query.isEmpty ||
          [
            row.series.title,
            row.series.originalTitle ?? '',
            row.series.author ?? '',
            for (final entry in row.entries) ...[
              entry.publication.title,
              entry.publication.fullTitle ?? '',
              entry.document.originalFilename ?? '',
              entry.document.title ?? '',
            ],
          ].any((value) => japaneseSearchKey(value).contains(query));
    }).toList();
    rows.sort((a, b) {
      final titleOrder = japaneseSearchKey(
        a.title(_singleBooks),
      ).compareTo(japaneseSearchKey(b.title(_singleBooks)));
      final order = switch (_sort) {
        _ShelfAddSort.title => titleOrder,
        _ShelfAddSort.titleDescending => -titleOrder,
        _ShelfAddSort.recentAdded => b.addedAt.compareTo(a.addedAt),
        _ShelfAddSort.recentRead => switch ((a.readAt, b.readAt)) {
          (null, null) => b.addedAt.compareTo(a.addedAt),
          (null, _) => 1,
          (_, null) => -1,
          (final left?, final right?) => right.compareTo(left),
        },
      };
      return order != 0
          ? order
          : a.identity(_singleBooks).compareTo(b.identity(_singleBooks));
    });
    return rows;
  }

  int get _selectedCount => _bookSelection.length + _seriesSelection.length;

  Future<void> _apply() async {
    if (_busy || _selectedCount == 0) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      widget.catalog.updateShelfMembership(
        widget.shelf.id,
        series: _seriesSelection,
        documents: _bookSelection,
        included: true,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = tr('添加未完成，请重试。已选项目仍然保留。');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visibleRows();
    final available = rows.where((row) => !_alreadyIncluded(row)).toList();
    final allSelected = available.isNotEmpty && available.every(_isSelected);
    final hiddenSelection = _selectedCount - rows.where(_isSelected).length;
    final title = trf('添加到「{shelf}」', {'shelf': widget.shelf.title});
    return Scaffold(
      appBar: CNCompactWindowToolbar.usesCompactLayout(context)
          ? LibraryCompactWindowToolbar(
              onBack: () => Navigator.maybePop(context),
              title: Text(title),
              actions: const [],
            )
          : AppBar(title: Text(title)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: CustomScrollView(
              key: const ValueKey('shelf-add-content'),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        CNSegmentedButton<bool>(
                          segments: [
                            ButtonSegment(value: false, label: Text(tr('系列'))),
                            ButtonSegment(value: true, label: Text(tr('单本'))),
                          ],
                          selected: {_singleBooks},
                          onSelectionChanged: _busy
                              ? null
                              : (value) =>
                                    setState(() => _singleBooks = value.single),
                        ),
                        SizedBox(
                          width: 240,
                          child: TextField(
                            key: const ValueKey('shelf-add-search'),
                            enabled: !_busy,
                            decoration: InputDecoration(
                              labelText: tr('搜索书名、卷名或作者'),
                              prefixIcon: const Icon(CupertinoIcons.search),
                            ),
                            onChanged: (value) =>
                                setState(() => _query = value),
                          ),
                        ),
                        LibraryAuthorFilterButton(
                          filter: _author,
                          series: _seriesRows.map((row) => row.series),
                          onChanged: _busy
                              ? null
                              : (value) => setState(() => _author = value),
                        ),
                        if (_singleBooks)
                          SizedBox(
                            width: 134,
                            child:
                                CNDropdownButtonFormField<PublicationSection>(
                                  key: const ValueKey(
                                    'shelf-add-section-filter',
                                  ),
                                  initialValue: _sectionFilter,
                                  isExpanded: true,
                                  decoration: InputDecoration(
                                    labelText: tr('卷册分类'),
                                  ),
                                  items: [
                                    DropdownMenuItem(child: Text(tr('全部类别'))),
                                    for (final value
                                        in PublicationSection.values)
                                      DropdownMenuItem(
                                        value: value,
                                        child: Text(value.label),
                                      ),
                                  ],
                                  onChanged: _busy
                                      ? null
                                      : (value) => setState(
                                          () => _sectionFilter = value,
                                        ),
                                ),
                          ),
                        if (_showPublicationStatus)
                          SizedBox(
                            width: 170,
                            child:
                                CNDropdownButtonFormField<
                                  LibraryPublicationFilter
                                >(
                                  key: const ValueKey(
                                    'shelf-add-publication-filter',
                                  ),
                                  initialValue: _publication,
                                  decoration: InputDecoration(
                                    labelText: tr('连载状态'),
                                  ),
                                  items: [
                                    for (final value
                                        in LibraryPublicationFilter.values)
                                      DropdownMenuItem(
                                        value: value,
                                        child: Text(value.label),
                                      ),
                                  ],
                                  onChanged: _busy
                                      ? null
                                      : (value) {
                                          if (value != null) {
                                            setState(
                                              () => _publication = value,
                                            );
                                          }
                                        },
                                ),
                          ),
                        SizedBox(
                          width: 150,
                          child:
                              CNDropdownButtonFormField<LibraryReadingFilter>(
                                key: const ValueKey('shelf-add-reading-filter'),
                                initialValue: _reading,
                                decoration: InputDecoration(
                                  labelText: tr('阅读状态'),
                                ),
                                items: [
                                  for (final value
                                      in LibraryReadingFilter.values)
                                    DropdownMenuItem(
                                      value: value,
                                      child: Text(value.label),
                                    ),
                                ],
                                onChanged: _busy
                                    ? null
                                    : (value) {
                                        if (value != null) {
                                          setState(() => _reading = value);
                                        }
                                      },
                              ),
                        ),
                        SizedBox(
                          width: 145,
                          child: CNDropdownButtonFormField<_ShelfAddSort>(
                            key: const ValueKey('shelf-add-sort'),
                            initialValue: _sort,
                            decoration: InputDecoration(labelText: tr('排序')),
                            items: [
                              for (final value in _ShelfAddSort.values)
                                DropdownMenuItem(
                                  value: value,
                                  child: Text(value.label),
                                ),
                            ],
                            onChanged: _busy
                                ? null
                                : (value) {
                                    if (value != null) {
                                      setState(() => _sort = value);
                                    }
                                  },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      _singleBooks
                          ? tr('从整个书库选择单本，只加入所选文件。')
                          : tr('从整个书库选择系列。整系列加入后，现有卷册及后续新卷都会收录。'),
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton(
                          onPressed: _busy || available.isEmpty
                              ? null
                              : () => setState(() {
                                  for (final row in available) {
                                    _select(row, !allSelected);
                                  }
                                }),
                          child: Text(
                            allSelected ? tr('取消选择当前结果') : tr('选择当前结果'),
                          ),
                        ),
                        Text(
                          hiddenSelection > 0
                              ? trf(
                                  '显示 {shown} 项 · 已选 {series} 个系列、{books} 本（含 {hidden} 项被筛选隐藏）',
                                  {
                                    'shown': rows.length,
                                    'series': _seriesSelection.length,
                                    'books': _bookSelection.length,
                                    'hidden': hiddenSelection,
                                  },
                                )
                              : trf(
                                  '显示 {shown} 项 · 已选 {series} 个系列、{books} 本',
                                  {
                                    'shown': rows.length,
                                    'series': _seriesSelection.length,
                                    'books': _bookSelection.length,
                                  },
                                ),
                        ),
                        if (_selectedCount > 0)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => setState(() {
                                    _bookSelection.clear();
                                    _seriesSelection.clear();
                                  }),
                            child: Text(tr('清空选择')),
                          ),
                      ],
                    ),
                  ),
                ),
                if (rows.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: Text(tr('没有符合条件的作品，请调整筛选或搜索。'))),
                  )
                else
                  SliverList.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      final included = _alreadyIncluded(row);
                      final count = row.entries
                          .where(
                            (entry) =>
                                _includedBooks.contains(entry.document.id),
                          )
                          .length;
                      final editionTags = _singleBooks
                          ? editionLabelsForEntry(row.entries.single)
                          : const <String>[];
                      final caption = [
                        if (!_singleBooks)
                          trf('{count} 个文件', {'count': row.entries.length}),
                        if (included)
                          tr('已在书架')
                        else if (count > 0)
                          trf('已有 {count} 个文件在书架', {'count': count}),
                      ].join(' · ');
                      return CNCheckboxListTile(
                        key: ValueKey(
                          'shelf-add-row:${row.identity(_singleBooks)}',
                        ),
                        title: Text(row.title(_singleBooks)),
                        subtitle: editionTags.isEmpty
                            ? (caption.isEmpty ? null : Text(caption))
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  EditionTags.labels(editionTags),
                                  if (caption.isNotEmpty) Text(caption),
                                ],
                              ),
                        secondary: row.hasPublicationStatus
                            ? PublicationStatusBadge(
                                status: row.series.publicationStatus,
                              )
                            : null,
                        value: included || _isSelected(row),
                        onChanged: _busy || included
                            ? null
                            : (value) =>
                                  setState(() => _select(row, value == true)),
                      );
                    },
                  ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _busy ? null : () => Navigator.pop(context),
                    child: Text(tr('取消')),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    key: const ValueKey('shelf-add-confirm'),
                    onPressed: _busy || _selectedCount == 0 ? null : _apply,
                    child: Text(
                      trf('加入书架（{count}）', {'count': _selectedCount}),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShelfChoice {
  _ShelfChoice(this.series, this.entries)
    : addedAt = entries
          .map((entry) => entry.document.createdAt)
          .reduce((a, b) => a.isAfter(b) ? a : b),
      readAt = entries
          .map((entry) => entry.progress?.updatedAt)
          .whereType<DateTime>()
          .fold<DateTime?>(
            null,
            (latest, value) =>
                latest == null || value.isAfter(latest) ? value : latest,
          );

  final Series series;
  final List<LibraryEntry> entries;
  final DateTime addedAt;
  final DateTime? readAt;

  bool get hasPublicationStatus =>
      entries.any((entry) => entry.hasPublicationStatus);

  String title(bool singleBooks) =>
      singleBooks ? singleBookDisplayName(entries.single) : series.title;

  String identity(bool singleBooks) => singleBooks
      ? 'book:${entries.single.document.id.value}'
      : 'series:${series.id.value}';
}
