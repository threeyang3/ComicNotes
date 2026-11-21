import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../library/library_window_toolbar.dart';
import '../library/volume_display_name.dart';
import 'light_novel_edition_editor.dart';
import 'light_novel_notes_list.dart';
import 'light_novel_store.dart';
import 'light_novel_volumes.dart';

/// A separate presentation over existing Series/Publication/Document records.
/// It never copies a book into a second catalogue or changes comic editions.
class LightNovelLibraryPage extends StatefulWidget {
  const LightNovelLibraryPage({
    super.key,
    required this.catalog,
    required this.store,
    required this.onRead,
    required this.onReadNote,
    required this.onImport,
    required this.onManageModule,
    this.onShowBookDetails,
    this.onOpenVocabulary,
    this.covers,
    this.pageTools,
    this.showHeading = true,
  });

  final LibraryCatalog catalog;
  final LightNovelStore store;
  final ValueChanged<LibraryEntry> onRead;
  final void Function(LibraryEntry, LightNovelTextNote) onReadNote;
  final VoidCallback onImport, onManageModule;
  final ValueChanged<SeriesSummary>? onShowBookDetails;
  final VoidCallback? onOpenVocabulary;
  final CoverCache? covers;
  final LibraryPageToolsBuilder? pageTools;
  final bool showHeading;

  @override
  State<LightNovelLibraryPage> createState() => _LightNovelLibraryPageState();
}

class _LightNovelLibraryPageState extends State<LightNovelLibraryPage> {
  SeriesId? _selected;
  bool _notes = false;
  String _query = '';

  List<LibraryEntry> get _epubs => widget.catalog.browseEntries
      .where(
        (entry) =>
            entry.document.format == DocumentFormat.epub &&
            entry.publication.type != PublicationType.artbook,
      )
      .toList();

  Future<void> _manageSeries() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _SeriesPicker(widget.store, summarizeSeries(_epubs)),
    );
    if (mounted) setState(() {});
  }

  LibraryEntry? _entryFor(LightNovelTextNote note) => widget
      .catalog
      .browseEntries
      .where((entry) => entry.document.id == note.anchor.documentId)
      .firstOrNull;

  bool _canRead(LightNovelTextNote note) {
    final entry = _entryFor(note);
    return entry != null &&
        !entry.isSyncedOnly &&
        entry.document.fingerprint == note.anchor.fingerprint;
  }

  Widget _notesView(SeriesSummary? series) {
    final query = _query.trim().toLowerCase();
    final notes = widget.store
        .notes(seriesId: series?.series.id)
        .where(
          (note) =>
              query.isEmpty ||
              [
                note.anchor.quote,
                note.body,
                ...note.tags,
              ].join(' ').toLowerCase().contains(query),
        )
        .toList();
    return LightNovelNotesList(
      store: widget.store,
      notes: notes,
      canRead: _canRead,
      labelFor: (note) {
        final entry = _entryFor(note);
        return [
          if (entry != null) volumeDisplayName(entry, includeSeries: true),
          note.anchor.chapterTitle,
        ].where((label) => label.isNotEmpty).join(' · ');
      },
      onRead: (note) {
        final entry = _entryFor(note);
        if (entry != null) widget.onReadNote(entry, note);
      },
    );
  }

  Widget _seriesGrid(List<SeriesSummary> series) {
    if (series.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.auto_stories_outlined, size: 42),
              const SizedBox(height: 16),
              Text(
                _query.isEmpty ? '把轻小说加入书架' : '没有匹配的系列',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              const Text(
                '导入 EPUB，或选择书库中已有的系列。每一卷可以保存多个译本与修订版。',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: widget.onImport,
                    icon: const Icon(Icons.add),
                    label: const Text('导入 EPUB'),
                  ),
                  OutlinedButton(
                    onPressed: _manageSeries,
                    child: const Text('从书库添加系列'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        final inset = bounds.maxWidth < 520 ? 18.0 : 32.0;
        const gap = 22.0;
        final available = math.max(0.0, bounds.maxWidth - inset * 2);
        final columns = math.max(1, ((available + gap) / (190 + gap)).ceil());
        final width = (available - gap * (columns - 1)) / columns;
        final caption = MediaQuery.textScalerOf(context).scale(46) + 18;
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(inset, 16, inset, 24),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisExtent: width / CNLayout.posterAspectRatio + caption,
            crossAxisSpacing: gap,
            mainAxisSpacing: 22,
          ),
          itemCount: series.length,
          itemBuilder: (context, index) {
            final summary = series[index];
            final cover = summary.lastRead ?? summary.publications.first;
            return CNPosterCard(
              title: summary.series.title,
              alignMetadata: true,
              subtitle:
                  '${lightNovelVolumeGroups(summary.documents).length} 卷 · ${summary.documentCount} 个版本',
              cover: ComicCover(
                document: cover.document,
                title: summary.series.title,
                cache: widget.covers,
                seriesCover: summary.series.coverUri,
                centerInFrame: true,
              ),
              onTap: () => setState(() {
                _selected = summary.series.id;
                _query = '';
              }),
            );
          },
        );
      },
    );
  }

  Widget _volumes(SeriesSummary series) {
    final volumes = lightNovelVolumeGroups(series.documents);
    final query = _query.trim().toLowerCase();
    final visible = volumes
        .where(
          (entries) =>
              query.isEmpty ||
              entries.any(
                (entry) =>
                    '${volumeDisplayName(entry)} ${lightNovelEditionLabel(widget.store.editionFor(entry.document.id))}'
                        .toLowerCase()
                        .contains(query),
              ),
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        if (series.series.author?.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('作者：${series.series.author}'),
          ),
        if (widget.onShowBookDetails != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => widget.onShowBookDetails!(series),
              icon: const Icon(Icons.info_outline, size: 16),
              label: const Text('书目资料与文件管理'),
            ),
          ),
        for (final entries in visible)
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    volumeDisplayName(entries.first, includeVolumeTitle: true),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  for (final entry in entries)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 56,
                            height: 80,
                            child: ComicCover(
                              document: entry.document,
                              title: entry.publication.title,
                              cache: widget.covers,
                              seriesCover: entry.publication.coverUri,
                              centerInFrame: true,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  lightNovelEditionLabel(
                                    widget.store.editionFor(entry.document.id),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  entry.document.originalFilename ??
                                      entry.document.title ??
                                      entry.publication.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    FilledButton.tonal(
                                      onPressed: () => widget.onRead(entry),
                                      child: Text(
                                        entry.hasResumePosition ? '继续阅读' : '阅读',
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () => editLightNovelEdition(
                                        context,
                                        widget.store,
                                        entry,
                                      ),
                                      child: const Text('版本信息'),
                                    ),
                                    if (entry.isRead)
                                      const Padding(
                                        padding: EdgeInsets.all(8),
                                        child: Text('已读'),
                                      ),
                                  ],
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
          ),
        if (visible.isEmpty)
          const Padding(padding: EdgeInsets.all(28), child: Text('没有匹配的卷册。')),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      if (!widget.store.enabled) {
        final tools = widget.pageTools;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (tools != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: LibraryPageHeading(
                  heading: Text(
                    '轻小说',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  buildTools: tools,
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: CNEmptyState(
                  icon: Icon(
                    CupertinoIcons.book_fill,
                    size: 38,
                    color: CNPalette.of(context).accent,
                  ),
                  title: '开启轻小说书架',
                  description: '启用后可导入 EPUB、管理译本并保存文字笔记。',
                  primaryAction: FilledButton(
                    onPressed: widget.onManageModule,
                    child: const Text('启用轻小说模块'),
                  ),
                ),
              ),
            ),
          ],
        );
      }
      final all = summarizeSeries(
        _epubs.where(
          (entry) => widget.store.isLightNovelSeries(entry.series.id),
        ),
      )..sort((a, b) => a.series.title.compareTo(b.series.title));
      final series = all
          .where((series) => series.series.id == _selected)
          .firstOrNull;
      final query = _query.trim().toLowerCase();
      final visible = all
          .where(
            (series) =>
                query.isEmpty ||
                '${series.series.title} ${series.series.author ?? ''}'
                    .toLowerCase()
                    .contains(query),
          )
          .toList();
      final actions = [
        IconButton(
          tooltip: '导入 EPUB',
          onPressed: widget.onImport,
          icon: const Icon(Icons.add),
        ),
        IconButton(
          tooltip: '管理轻小说系列',
          onPressed: _manageSeries,
          icon: const Icon(Icons.playlist_add),
        ),
        IconButton(
          tooltip: '轻小说模块设置',
          onPressed: widget.onManageModule,
          icon: const Icon(Icons.tune),
        ),
      ];
      final heading = Row(
        children: [
          if (series != null)
            IconButton(
              tooltip: '返回轻小说系列',
              onPressed: () => setState(() {
                _selected = null;
                _query = '';
              }),
              icon: const Icon(Icons.arrow_back),
            ),
          Expanded(
            child: Text(
              series?.series.title ?? '轻小说',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
          ),
        ],
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showHeading || series != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: widget.pageTools == null
                  ? Row(
                      children: [
                        Expanded(child: heading),
                        ...actions,
                      ],
                    )
                  : LibraryPageHeading(
                      heading: heading,
                      buildTools: widget.pageTools!,
                      actions: actions,
                    ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              widget.showHeading || series != null ? 4 : 16,
              20,
              12,
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(series == null ? '系列书架' : '卷册与版本'),
                    ),
                    const ButtonSegment(value: true, label: Text('文字笔记')),
                  ],
                  selected: {_notes},
                  onSelectionChanged: (value) => setState(() {
                    _notes = value.single;
                    _query = '';
                  }),
                ),
                if (widget.onOpenVocabulary != null)
                  TextButton.icon(
                    key: const ValueKey('novel-vocabulary'),
                    onPressed: widget.onOpenVocabulary,
                    icon: const Icon(Icons.book_outlined, size: 18),
                    label: const Text('日语生词本'),
                  ),
                SizedBox(
                  width: 220,
                  child: TextField(
                    key: ValueKey(
                      'novel-search-${series?.series.id.value}-$_notes',
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search, size: 20),
                      hintText: _notes ? '搜索摘录、笔记和标签' : '搜索系列或版本',
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
                if (!widget.showHeading && series == null) ...actions,
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _notes
                ? _notesView(series)
                : series == null
                ? _seriesGrid(visible)
                : _volumes(series),
          ),
        ],
      );
    },
  );
}

class _SeriesPicker extends StatefulWidget {
  const _SeriesPicker(this.store, this.series);
  final LightNovelStore store;
  final List<SeriesSummary> series;
  @override
  State<_SeriesPicker> createState() => _SeriesPickerState();
}

class _SeriesPickerState extends State<_SeriesPicker> {
  late final _selected = {...widget.store.seriesIds};
  String? _error;
  String _query = '';

  void _save() {
    try {
      widget.store.setSeriesIds(_selected);
      Navigator.pop(context);
    } catch (_) {
      setState(() => _error = '系列分类未能保存，请重试。');
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = widget.series
        .where(
          (summary) =>
              summary.series.title.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();
    return AlertDialog(
      title: const Text('管理轻小说系列'),
      content: SizedBox(
        width: 500,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('选择含 EPUB 的系列加入轻小说模块。取消选择只移除分类，版本与笔记会保留。'),
            const SizedBox(height: 12),
            TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '查找已有系列',
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: visible.isEmpty
                  ? const Center(child: Text('书库中还没有可添加的 EPUB 系列。'))
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final series = visible[index];
                        return CheckboxListTile(
                          value: _selected.contains(series.series.id),
                          title: Text(series.series.title),
                          subtitle: Text(
                            '${lightNovelVolumeGroups(series.documents).length} 卷 · ${series.documentCount} 个文件',
                          ),
                          onChanged: (value) => setState(() {
                            value == true
                                ? _selected.add(series.series.id)
                                : _selected.remove(series.series.id);
                          }),
                        );
                      },
                    ),
            ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
