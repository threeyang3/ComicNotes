import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../library/library_window_toolbar.dart';
import '../library/publication_section.dart';
import '../library/volume_display_name.dart';
import 'light_novel_edition_editor.dart';
import 'light_novel_notes_list.dart';
import 'light_novel_store.dart';
import 'light_novel_volumes.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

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
    this.isSeriesVisible,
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
  final bool Function(SeriesId)? isSeriesVisible;

  @override
  State<LightNovelLibraryPage> createState() => _LightNovelLibraryPageState();
}

class _LightNovelLibraryPageState extends State<LightNovelLibraryPage> {
  SeriesId? _selected;
  bool _notes = false;
  final _search = TextEditingController();
  String get _query => _search.text;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<LibraryEntry> get _epubs => widget.catalog.browseEntries
      .where(
        (entry) =>
            entry.document.format == DocumentFormat.epub &&
            !PublicationSection.isArtbookOrReference(entry) &&
            (widget.isSeriesVisible?.call(entry.series.id) ?? true),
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

  bool _noteIsVisible(LightNovelTextNote note) {
    final isVisible = widget.isSeriesVisible;
    if (isVisible == null) return true;
    final catalog = widget.catalog;
    final id = note.anchor.documentId;
    final source = catalog.browseDocument(
      catalog.resolveDocumentAlias(id) ?? id,
    );
    return isVisible(source?.series.id ?? note.seriesId);
  }

  Widget _notesView(SeriesSummary? series) {
    final query = _query.trim().toLowerCase();
    final notes = widget.store
        .notes(seriesId: series?.series.id)
        .where(_noteIsVisible)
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
      return Padding(
        padding: const EdgeInsets.all(28),
        child: CNEmptyState(
          icon: CNSystemSymbol(
            'books.vertical',
            fallback: CupertinoIcons.book,
            size: 40,
            color: CNPalette.of(context).textTertiary,
          ),
          title: _query.isEmpty ? tr('把轻小说加入书架') : tr('没有匹配的系列'),
          description: tr('导入 EPUB，或选择书库中已有的系列。每一卷可以保存多个译本与修订版。'),
          primaryAction: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: widget.onImport,
                icon: const CNSystemSymbol(
                  'plus',
                  fallback: CupertinoIcons.add,
                  size: 16,
                ),
                label: Text(tr('导入 EPUB')),
              ),
              OutlinedButton(
                onPressed: _manageSeries,
                child: Text(tr('从书库添加系列')),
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
              subtitle: trf('{documentsLength} 卷 · {documentCount} 个版本', {
                'documentsLength': lightNovelVolumeGroups(
                  summary.documents,
                ).length,
                'documentCount': summary.documentCount,
              }),
              cover: ComicCover(
                document: cover.document,
                title: summary.series.title,
                cache: widget.covers,
                seriesCover: summary.series.coverUri,
                centerInFrame: true,
              ),
              onTap: () => setState(() {
                _selected = summary.series.id;
                _search.clear();
              }),
            );
          },
        );
      },
    );
  }

  Widget _volumes(SeriesSummary series) {
    final palette = CNPalette.of(context);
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
    final cover = series.lastRead ?? series.publications.first;
    final author = series.series.author?.trim() ?? '';
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: CNSpace.lg),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: CNSpace.md,
            children: [
              SizedBox(
                width: 80,
                height: 80 / CNLayout.posterAspectRatio,
                child: CNDetailArtwork(
                  child: ComicCover(
                    document: cover.document,
                    title: series.series.title,
                    cache: widget.covers,
                    seriesCover: series.series.coverUri,
                    centerInFrame: true,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: CNSpace.xxs,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(
                              series.series.title,
                              style: CNTypography.titleLarge.copyWith(
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                        ),
                        if (widget.onShowBookDetails case final show?)
                          IconButton(
                            tooltip: tr('书目资料与文件管理'),
                            onPressed: () => show(series),
                            icon: CNSystemSymbol(
                              'info.circle',
                              fallback: CupertinoIcons.info_circle,
                              size: 18,
                              color: palette.textSecondary,
                            ),
                          ),
                      ],
                    ),
                    if (author.isNotEmpty)
                      Text(
                        author,
                        style: CNTypography.body.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        for (final entries in visible)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: CNSurfaceCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      volumeDisplayName(
                        entries.first,
                        includeVolumeTitle: true,
                      ),
                      style: CNTypography.headline.copyWith(
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: CNSpace.xs),
                  for (final (index, entry) in entries.indexed) ...[
                    if (index > 0)
                      Divider(
                        height: 16,
                        thickness: .5,
                        indent: 48 + CNSpace.sm,
                        color: palette.separator.withValues(alpha: .55),
                      ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: CNSpace.sm,
                        children: [
                          SizedBox(
                            width: 48,
                            height: 72,
                            child: ClipRRect(
                              borderRadius: CNRadius.card,
                              child: ComicCover(
                                document: entry.document,
                                title: entry.publication.title,
                                cache: widget.covers,
                                seriesCover: entry.publication.coverUri,
                                centerInFrame: true,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        lightNovelEditionLabel(
                                          widget.store.editionFor(
                                            entry.document.id,
                                          ),
                                        ),
                                        style: CNTypography.body.copyWith(
                                          color: palette.textPrimary,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    if (entry.isRead) CNBadge(label: tr('已读')),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  entry.document.originalFilename ??
                                      entry.document.title ??
                                      entry.publication.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: CNTypography.bodySecondary.copyWith(
                                    color: palette.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    FilledButton.tonal(
                                      onPressed: () => widget.onRead(entry),
                                      child: Text(
                                        entry.hasResumePosition
                                            ? tr('继续阅读')
                                            : tr('阅读'),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: tr('版本信息'),
                                      onPressed: () => editLightNovelEdition(
                                        context,
                                        widget.store,
                                        entry,
                                      ),
                                      icon: CNSystemSymbol(
                                        'tag',
                                        fallback: CupertinoIcons.tag,
                                        size: 16,
                                        color: palette.textSecondary,
                                      ),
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
                ],
              ),
            ),
          ),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.all(28),
            child: Text(
              tr('没有匹配的卷册。'),
              textAlign: TextAlign.center,
              style: TextStyle(color: palette.textSecondary),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final palette = CNPalette.of(context);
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
                    tr('轻小说'),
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
                    color: palette.accent,
                  ),
                  title: tr('开启轻小说书架'),
                  description: tr('启用后可导入 EPUB、管理译本并保存文字笔记。'),
                  primaryAction: FilledButton(
                    onPressed: widget.onManageModule,
                    child: Text(tr('启用轻小说模块')),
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
          tooltip: tr('导入 EPUB'),
          onPressed: widget.onImport,
          icon: const CNSystemSymbol(
            'plus',
            fallback: CupertinoIcons.add,
            size: 18,
          ),
        ),
        IconButton(
          tooltip: tr('管理轻小说系列'),
          onPressed: _manageSeries,
          icon: const CNSystemSymbol(
            'text.badge.plus',
            fallback: CupertinoIcons.text_badge_plus,
            size: 18,
          ),
        ),
        IconButton(
          tooltip: tr('轻小说模块设置'),
          onPressed: widget.onManageModule,
          icon: const CNSystemSymbol(
            'slider.horizontal.3',
            fallback: CupertinoIcons.slider_horizontal_3,
            size: 18,
          ),
        ),
      ];
      final heading = Row(
        children: [
          if (series != null)
            IconButton(
              tooltip: tr('返回轻小说系列'),
              onPressed: () => setState(() {
                _selected = null;
                _search.clear();
              }),
              icon: const CNSystemSymbol(
                'chevron.left',
                fallback: CupertinoIcons.chevron_left,
                size: 18,
              ),
            ),
          Expanded(
            child: Text(
              (_notes ? series?.series.title : null) ?? tr('轻小说'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: series == null || _notes
                  ? Theme.of(context).textTheme.headlineSmall
                  : CNTypography.headline.copyWith(
                      color: palette.textSecondary,
                    ),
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
                CNSegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(series == null ? tr('系列书架') : tr('卷册与版本')),
                    ),
                    ButtonSegment(value: true, label: Text(tr('文字笔记'))),
                  ],
                  selected: {_notes},
                  onSelectionChanged: (value) => setState(() {
                    _notes = value.single;
                    _search.clear();
                  }),
                ),
                if (widget.onOpenVocabulary != null)
                  IconButton(
                    key: const ValueKey('novel-vocabulary'),
                    tooltip: tr('日语生词本'),
                    onPressed: widget.onOpenVocabulary,
                    icon: CNSystemSymbol(
                      'character.book.closed',
                      fallback: CupertinoIcons.book,
                      size: 18,
                      color: palette.textSecondary,
                    ),
                  ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width < 520
                        ? double.infinity
                        : 240,
                    minWidth: 160,
                  ),
                  child: TextField(
                    controller: _search,
                    key: ValueKey(
                      'novel-search-${series?.series.id.value}-$_notes',
                    ),
                    decoration: cnSearchDecoration(
                      context,
                      hint: _notes ? tr('搜索摘录、笔记和标签') : tr('搜索系列或版本'),
                      compact: true,
                      onClear: _query.isEmpty
                          ? null
                          : () => setState(_search.clear),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (!widget.showHeading && series == null) ...actions,
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: .5,
            color: palette.separator.withValues(alpha: .6),
          ),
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
      setState(() => _error = tr('系列分类未能保存，请重试。'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final visible = widget.series
        .where(
          (summary) =>
              summary.series.title.toLowerCase().contains(_query.toLowerCase()),
        )
        .toList();
    return CNDialog(
      maxWidth: 500,
      scrollable: false,
      title: Text(tr('管理轻小说系列')),
      content: SizedBox(
        width: 500,
        height: (MediaQuery.sizeOf(context).height * 0.55).clamp(200.0, 400.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              tr('选择含 EPUB 的系列加入轻小说模块。取消选择只移除分类，版本与笔记会保留。'),
              style: CNTypography.bodySecondary.copyWith(
                color: palette.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              decoration: cnSearchDecoration(
                context,
                hint: tr('查找已有系列'),
                compact: true,
              ),
              onChanged: (value) => setState(() => _query = value),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: Text(
                        tr('书库中还没有可添加的 EPUB 系列。'),
                        style: TextStyle(color: palette.textSecondary),
                      ),
                    )
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final series = visible[index];
                        return CNCheckboxListTile(
                          value: _selected.contains(series.series.id),
                          title: Text(series.series.title),
                          subtitle: Text(
                            trf('{documentsLength} 卷 · {documentCount} 个文件', {
                              'documentsLength': lightNovelVolumeGroups(
                                series.documents,
                              ).length,
                              'documentCount': series.documentCount,
                            }),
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
          child: Text(tr('取消')),
        ),
        FilledButton(onPressed: _save, child: Text(tr('保存'))),
      ],
    );
  }
}
