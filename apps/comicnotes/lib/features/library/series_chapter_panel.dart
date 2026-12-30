import 'dart:async';
import 'dart:collection';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../reader/reader_volume_sequence.dart';
import '../sources/source_errors.dart';
import 'edition_tags.dart';
import 'publication_section.dart';
import 'series_chapter_loader.dart';
import 'series_cover.dart' show firstSeriesEntry;
import 'series_reading_editions.dart' show seriesReadingEditionKey;
import 'volume_display_name.dart';

bool supportsSeriesChapters(LibraryEntry entry) =>
    switch (entry.document.format) {
      DocumentFormat.cbz || DocumentFormat.epub || DocumentFormat.pdf => true,
      _ => false,
    };

typedef SeriesChapterSelection = ({LibraryEntry entry, int pageIndex});

Future<SeriesChapterSelection?> showSeriesChapters(
  BuildContext context, {
  required SeriesSummary summary,
  required SeriesChapterLoader loader,
  SeriesSummary? initialEditionScope,
  LibraryEntry? initialVolume,
  Future<bool> Function(BuildContext, LibraryEntry)? onAddDirectory,
  Future<bool> Function(BuildContext, List<DocumentId>)? onBatchChapters,
}) {
  final preferred = primarySeriesReadingScope(initialEditionScope ?? summary);
  final current =
      initialVolume ?? preferred.lastRead ?? firstSeriesEntry(preferred);
  final section = PublicationSection.forType(current.publication.type);
  return showDialog<SeriesChapterSelection>(
    context: context,
    builder: (_) => _SeriesChapterPanel(
      title: summary.series.title,
      volumes: ReaderVolumeSequence(
        summary.documents.where(section.includes),
        current,
      ).volumes,
      current: current,
      showAll: initialVolume == null,
      loader: loader,
      onAddDirectory: onAddDirectory,
      onBatchChapters: onBatchChapters,
    ),
  );
}

class _SeriesChapterPanel extends StatefulWidget {
  const _SeriesChapterPanel({
    required this.title,
    required this.volumes,
    required this.current,
    required this.showAll,
    required this.loader,
    this.onAddDirectory,
    this.onBatchChapters,
  });

  final String title;
  final List<ReaderVolumeTarget> volumes;
  final LibraryEntry current;
  final bool showAll;
  final SeriesChapterLoader loader;
  final Future<bool> Function(BuildContext, LibraryEntry)? onAddDirectory;
  final Future<bool> Function(BuildContext, List<DocumentId>)? onBatchChapters;

  @override
  State<_SeriesChapterPanel> createState() => _SeriesChapterPanelState();
}

typedef _DirectoryEdition = ({
  String label,
  Map<int, List<LibraryEntry>> volumes,
});

class _SeriesChapterPanelState extends State<_SeriesChapterPanel> {
  final _chapters = <DocumentId, List<ComicChapter>>{};
  final _previews = <DocumentId, SeriesChapterPreview>{};
  final _errors = <DocumentId, String>{};
  final _checked = <DocumentId>{};
  final _editions = <String, _DirectoryEdition>{};
  final _filesByEdition = <String, Map<int, LibraryEntry>>{};
  final _pending = Queue<LibraryEntry>();
  late String _selectedEdition;
  late int _selectedVolume;
  late bool _showAll;
  CancellationController? _request;
  DocumentId? _loading;
  bool _editing = false;

  Map<int, LibraryEntry> get _files => _filesByEdition[_selectedEdition]!;

  @override
  void initState() {
    super.initState();
    _showAll = widget.showAll;
    _selectedVolume = widget.volumes.indexWhere(
      (volume) => volume.candidates.any(
        (entry) => entry.document.id == widget.current.document.id,
      ),
    );
    _selectedEdition = editionIdentityLabel(widget.current) ?? '';
    for (final (index, volume) in widget.volumes.indexed) {
      for (final candidate in volume.candidates) {
        final label = editionIdentityLabel(candidate) ?? '';
        final edition = _editions.putIfAbsent(
          label,
          () => (
            label: editionDisplayLabel(candidate) ?? tr('未注明版本'),
            volumes: {},
          ),
        );
        edition.volumes.putIfAbsent(index, () => []).add(candidate);
      }
    }
    for (final edition in _editions.entries) {
      _filesByEdition[edition.key] = {
        for (final volume in edition.value.volumes.entries)
          volume.key: _initialFile(volume.value),
      };
    }
    _load();
  }

  LibraryEntry _initialFile(List<LibraryEntry> candidates) {
    final supported = candidates.where(supportsSeriesChapters).toList();
    if (supported.isEmpty) return candidates.first;
    final available = supported.where(
      (entry) => entry.replica?.availability == DocumentAvailability.available,
    );
    if (supported.contains(widget.current) &&
        (!widget.showAll ||
            available.isEmpty ||
            available.contains(widget.current))) {
      return widget.current;
    }
    return available.firstOrNull ?? supported.first;
  }

  void _load() {
    if (_editing) return;
    final entries = _showAll ? _files.values : [?_files[_selectedVolume]];
    _pending
      ..clear()
      ..addAll(entries);
    // A scope change can keep the same volume visible. Finish that read and
    // continue with the new queue instead of opening the same file twice.
    final loading = _loading;
    if (loading != null &&
        entries.any((entry) => entry.document.id == loading)) {
      return;
    }
    _request?.cancel();
    final request = CancellationController();
    _request = request;
    _loading = null;
    _previews.clear();
    unawaited(_loadEntries(request.token));
  }

  Future<void> _editDirectories(
    List<DocumentId> documents,
    Future<bool> Function() edit,
  ) async {
    if (_editing || documents.isEmpty) return;
    _request?.cancel();
    setState(() {
      _editing = true;
      _loading = null;
      _previews.clear();
    });
    try {
      if (await edit() && mounted) {
        for (final id in documents) {
          _chapters.remove(id);
          _checked.remove(id);
          _errors.remove(id);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _editing = false);
        _load();
      }
    }
  }

  List<DocumentId> _batchDocuments() {
    final current = _files[_selectedVolume] ?? _files.values.first;
    final edition = seriesReadingEditionKey(current);
    return [
      for (final entry in _files.values)
        if (supportsSeriesChapters(entry) &&
            seriesReadingEditionKey(entry) == edition)
          entry.document.id,
    ];
  }

  SeriesChapterPreview _preview(DocumentId id) =>
      _previews.putIfAbsent(id, () => widget.loader.preview(id));

  Future<void> _loadEntries(CancellationToken token) async {
    final cacheWork = Stopwatch();
    while (_pending.isNotEmpty) {
      if (cacheWork.elapsed >= const Duration(milliseconds: 8)) {
        // Even a warm directory can spend several frames decoding a long series.
        await WidgetsBinding.instance.endOfFrame;
        cacheWork.reset();
      }
      if (!mounted || token.isCancelled) return;
      final entry = _pending.removeFirst();
      final id = entry.document.id;
      if (!supportsSeriesChapters(entry) ||
          _checked.contains(id) ||
          _errors.containsKey(id)) {
        continue;
      }
      setState(() => _loading = id);
      try {
        cacheWork.start();
        final preview = _preview(id);
        cacheWork.stop();
        final chapters = await widget.loader.load(id, token, preview: preview);
        if (!mounted || token.isCancelled) return;
        setState(() {
          _previews.remove(id);
          _chapters[id] = chapters;
          _checked.add(id);
        });
      } catch (error) {
        if (!mounted || token.isCancelled) return;
        cacheWork.stop();
        setState(() {
          _previews.remove(id);
          _chapters.remove(id);
          _errors[id] = sourceMessage(error);
        });
      }
    }
    setState(() => _loading = null);
  }

  @override
  void dispose() {
    _request?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final closeLabel = tr('关闭聚合目录');
    final palette = CNPalette.of(context);
    final missingVolume = !_showAll && !_files.containsKey(_selectedVolume);
    final visibleVolumes = _showAll ? _files.keys.toList() : [_selectedVolume];
    return CNDialog(
      maxWidth: 560,
      constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
      scrollable: false,
      title: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('聚合目录')),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: 13,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ],
            ),
          ),
          Tooltip(
            message: closeLabel,
            excludeFromSemantics: true,
            child: IconButton(
              onPressed: () {
                _request?.cancel();
                Navigator.of(context).pop();
              },
              icon: Icon(
                CupertinoIcons.xmark_circle_fill,
                semanticLabel: closeLabel,
                size: 19,
              ),
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        height: (MediaQuery.sizeOf(context).height * 0.65).clamp(240.0, 520.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                CupertinoSlidingSegmentedControl<bool>(
                  groupValue: _showAll,
                  children: {true: Text(tr('全部卷册')), false: Text(tr('单卷目录'))},
                  onValueChanged: (value) {
                    if (value == null || value == _showAll) return;
                    setState(() => _showAll = value);
                    _load();
                  },
                ),
                if (_editions.length > 1) _editionPicker(palette),
                if (!_showAll && (_files.length > 1 || missingVolume))
                  _volumePicker(palette),
                if (widget.onBatchChapters case final batch?
                    when _files.values.any(supportsSeriesChapters))
                  TextButton.icon(
                    key: const ValueKey('series-directory-batch'),
                    onPressed: _editing
                        ? null
                        : () {
                            final documents = _batchDocuments();
                            unawaited(
                              _editDirectories(
                                documents,
                                () => batch(context, documents),
                              ),
                            );
                          },
                    icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
                    label: Text(tr('批量扫描/整理目录')),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Expanded(
              child: missingVolume
                  ? Center(child: Text(tr('此版别没有这一卷')))
                  : ListView.builder(
                      key: ValueKey((
                        _selectedEdition,
                        _showAll ? null : _selectedVolume,
                      )),
                      itemCount: visibleVolumes.length,
                      itemBuilder: (context, index) =>
                          _volumeSection(context, visibleVolumes[index]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _editionPicker(CNPalette palette) => _directoryPicker(
    palette,
    tooltip: tr('选择目录版别'),
    selected: _selectedEdition,
    label: _editions[_selectedEdition]!.label,
    options: {
      for (final edition in _editions.entries) edition.key: edition.value.label,
    },
    onSelected: (edition) {
      if (edition == _selectedEdition) return;
      setState(() => _selectedEdition = edition);
      _load();
    },
  );

  Widget _volumePicker(CNPalette palette) {
    final options = _files.map(
      (index, file) =>
          MapEntry(index, volumeDisplayName(file, includeVolumeTitle: true)),
    );
    return _directoryPicker(
      palette,
      tooltip: tr('选择目录卷册'),
      selected: _selectedVolume,
      label: options[_selectedVolume] ?? widget.volumes[_selectedVolume].title,
      options: options,
      onSelected: (index) {
        if (index == _selectedVolume) return;
        setState(() => _selectedVolume = index);
        _load();
      },
    );
  }

  Widget _directoryPicker<T extends Object>(
    CNPalette palette, {
    required String tooltip,
    required T selected,
    required String label,
    required Map<T, String> options,
    required ValueChanged<T> onSelected,
  }) {
    final textStyle = CNTypography.bodySecondary.copyWith(
      color: palette.textPrimary,
    );
    return CNPopupMenuButton<T>(
      tooltip: tooltip,
      initialValue: selected,
      position: PopupMenuPosition.under,
      offset: const Offset(0, 4),
      constraints: const BoxConstraints(
        minWidth: 144,
        maxWidth: 272,
        maxHeight: 282,
      ),
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      color: palette.surfaceElevated,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: CNRadius.control),
      borderRadius: CNRadius.control,
      itemBuilder: (_) => [
        for (final option in options.entries)
          CNCheckedMenuItem(
            value: option.key,
            checked: option.key == selected,
            child: Text(
              option.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textStyle,
            ),
          ),
      ],
      onSelected: onSelected,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 218),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          border: Border.all(color: palette.separator),
          borderRadius: CNRadius.control,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textStyle,
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_down,
              size: 11,
              color: palette.textSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _volumeSection(BuildContext context, int index) {
    final entry = _files[index]!;
    final id = entry.document.id;
    final variants = _editions[_selectedEdition]!.volumes[index]!
        .where(supportsSeriesChapters)
        .toList();
    final chapters =
        _chapters[id] ??
        (supportsSeriesChapters(entry) && !_errors.containsKey(id)
            ? _preview(id).chapters
            : null);
    final palette = CNPalette.of(context);
    final secondary = TextStyle(fontSize: 13, color: palette.textSecondary);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CNSurfaceCard(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    volumeDisplayName(entry, includeVolumeTitle: true),
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (variants.length > 1)
                  CNPopupMenuButton<LibraryEntry>(
                    tooltip: tr('选择目录文件'),
                    initialValue: entry,
                    onSelected: (selected) {
                      if (selected.document.id == id) return;
                      setState(() => _files[index] = selected);
                      _load();
                    },
                    itemBuilder: (_) => [
                      for (final variant in variants)
                        CNCheckedMenuItem(
                          value: variant,
                          checked: variant.document.id == id,
                          child: Text(readerVolumeDetails(variant)),
                        ),
                    ],
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surfaceElevated,
                        border: Border.all(
                          color: palette.separator.withValues(alpha: .6),
                          width: .5,
                        ),
                        borderRadius: CNRadius.control,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          CNSystemSymbol(
                            'doc.on.doc',
                            fallback: CupertinoIcons.doc_on_doc,
                            size: 13,
                            color: palette.textSecondary,
                          ),
                          Icon(
                            CupertinoIcons.chevron_down,
                            size: 10,
                            color: palette.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            Divider(
              height: 14,
              thickness: .5,
              color: palette.separator.withValues(alpha: .55),
            ),
            if (chapters != null && chapters.isNotEmpty)
              for (final chapter in chapters)
                InkWell(
                  borderRadius: CNRadius.control,
                  onTap: () {
                    if (ModalRoute.of(context)?.isCurrent != true) return;
                    _request?.cancel();
                    Navigator.of(
                      context,
                    ).pop((entry: entry, pageIndex: chapter.pageIndex));
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Expanded(child: Text(chapter.title)),
                        const SizedBox(width: 12),
                        Semantics(
                          label: trf('第 {page} 页', {
                            'page': chapter.pageIndex + 1,
                          }),
                          excludeSemantics: true,
                          child: Text(
                            'P.${chapter.pageIndex + 1}',
                            style: secondary,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Icon(
                          CupertinoIcons.chevron_right,
                          size: 12,
                          color: palette.textTertiary,
                        ),
                      ],
                    ),
                  ),
                )
            else if (_errors[id] case final error?)
              Row(
                children: [
                  Expanded(child: Text(error, style: secondary)),
                  TextButton(
                    onPressed: () {
                      _errors.remove(id);
                      _load();
                    },
                    child: Text(tr('重试')),
                  ),
                ],
              )
            else if (chapters != null && supportsSeriesChapters(entry))
              Row(
                children: [
                  Expanded(child: Text(tr('此卷没有章节目录'), style: secondary)),
                  if (widget.onAddDirectory case final add?)
                    TextButton(
                      key: ValueKey('series-directory-add:${id.value}'),
                      onPressed: _editing
                          ? null
                          : () => _editDirectories([
                              id,
                            ], () => add(context, entry)),
                      child: Text(tr('添加目录')),
                    ),
                ],
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  !supportsSeriesChapters(entry)
                      ? tr('此文件格式暂不支持目录预览')
                      : _loading == id
                      ? tr('正在读取目录…')
                      : tr('等待读取目录'),
                  style: secondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
