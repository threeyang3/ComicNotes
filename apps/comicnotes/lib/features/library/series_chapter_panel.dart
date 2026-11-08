import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart' show CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../reader/reader_volume_sequence.dart';
import '../sources/source_errors.dart';
import 'series_chapter_loader.dart';
import 'series_cover.dart' show firstSeriesEntry;
import 'volume_display_name.dart';

bool supportsSeriesChapters(LibraryEntry entry) =>
    switch (entry.document.format) {
      DocumentFormat.cbz || DocumentFormat.epub => true,
      _ => false,
    };

typedef SeriesChapterSelection = ({LibraryEntry entry, int pageIndex});

Future<SeriesChapterSelection?> showSeriesChapters(
  BuildContext context, {
  required SeriesSummary summary,
  required SeriesChapterLoader loader,
  LibraryEntry? initialVolume,
}) {
  final current =
      initialVolume ?? summary.lastRead ?? firstSeriesEntry(summary);
  return showDialog<SeriesChapterSelection>(
    context: context,
    builder: (_) => _SeriesChapterPanel(
      title: summary.series.title,
      volumes: ReaderVolumeSequence(summary.documents, current).volumes,
      current: current,
      showAll: initialVolume == null,
      loader: loader,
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
  });

  final String title;
  final List<ReaderVolumeTarget> volumes;
  final LibraryEntry current;
  final bool showAll;
  final SeriesChapterLoader loader;

  @override
  State<_SeriesChapterPanel> createState() => _SeriesChapterPanelState();
}

class _SeriesChapterPanelState extends State<_SeriesChapterPanel> {
  final _chapters = <DocumentId, List<ComicChapter>>{};
  final _errors = <DocumentId, String>{};
  final _checked = <DocumentId>{};
  late final List<LibraryEntry> _files;
  late int _selectedVolume;
  late bool _showAll;
  CancellationController? _request;
  DocumentId? _loading;

  @override
  void initState() {
    super.initState();
    _showAll = widget.showAll;
    _selectedVolume = widget.volumes.indexWhere(
      (volume) => volume.candidates.any(
        (entry) => entry.document.id == widget.current.document.id,
      ),
    );
    _files = [
      for (final (index, volume) in widget.volumes.indexed)
        _initialFile(volume, selected: index == _selectedVolume),
    ];
    _load();
  }

  LibraryEntry _initialFile(
    ReaderVolumeTarget volume, {
    required bool selected,
  }) {
    final supported = volume.candidates.where(supportsSeriesChapters).toList();
    if (supported.isEmpty) return volume.candidates.first;
    final available = supported.where(
      (entry) => entry.replica?.availability == DocumentAvailability.available,
    );
    if (selected &&
        supportsSeriesChapters(widget.current) &&
        (!widget.showAll ||
            available.isEmpty ||
            available.contains(widget.current))) {
      return widget.current;
    }
    final preferred = volume.preferred(widget.current);
    if (preferred != null && available.contains(preferred)) return preferred;
    return available.firstOrNull ?? supported.first;
  }

  void _load() {
    _request?.cancel();
    final request = CancellationController();
    _request = request;
    _loading = null;
    final entries = _showAll ? List.of(_files) : [_files[_selectedVolume]];
    for (final entry in entries) {
      final id = entry.document.id;
      if (supportsSeriesChapters(entry) && !_chapters.containsKey(id)) {
        final saved = widget.loader.cached(id);
        if (saved != null) _chapters[id] = saved;
      }
    }
    unawaited(_loadEntries(entries, request.token));
  }

  Future<void> _loadEntries(
    List<LibraryEntry> entries,
    CancellationToken token,
  ) async {
    for (final entry in entries) {
      final id = entry.document.id;
      if (!supportsSeriesChapters(entry) ||
          _checked.contains(id) ||
          _errors.containsKey(id)) {
        continue;
      }
      setState(() => _loading = id);
      try {
        final chapters = await widget.loader.load(id, token);
        if (!mounted || token.isCancelled) return;
        setState(() {
          _chapters[id] = chapters;
          _checked.add(id);
        });
      } catch (error) {
        if (!mounted || token.isCancelled) return;
        setState(() {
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
    final palette = CNPalette.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: SizedBox(
        width: 560,
        height: 620,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '聚合目录',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: palette.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭聚合目录',
                    onPressed: () {
                      _request?.cancel();
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 19,
                    ),
                    color: palette.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  CupertinoSlidingSegmentedControl<bool>(
                    groupValue: _showAll,
                    children: const {true: Text('全部卷册'), false: Text('单卷目录')},
                    onValueChanged: (value) {
                      if (value == null || value == _showAll) return;
                      setState(() => _showAll = value);
                      _load();
                    },
                  ),
                  if (!_showAll && _files.length > 1) _volumePicker(palette),
                ],
              ),
              const SizedBox(height: 10),
              Expanded(
                child: ListView.builder(
                  key: ValueKey((_showAll, _showAll ? null : _selectedVolume)),
                  itemCount: _showAll ? _files.length : 1,
                  itemBuilder: (context, index) => _volumeSection(
                    context,
                    _showAll ? index : _selectedVolume,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _volumePicker(CNPalette palette) {
    String label(LibraryEntry file) =>
        volumeDisplayName(file, includeVolumeTitle: true);
    final textStyle = CNTypography.bodySecondary.copyWith(
      color: palette.textPrimary,
    );
    return PopupMenuButton<int>(
      tooltip: '选择目录卷册',
      initialValue: _selectedVolume,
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
        for (final (index, file) in _files.indexed)
          CNCheckedMenuItem(
            value: index,
            checked: index == _selectedVolume,
            child: Flexible(
              child: Text(
                label(file),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textStyle,
              ),
            ),
          ),
      ],
      onSelected: (index) {
        if (index == _selectedVolume) return;
        setState(() => _selectedVolume = index);
        _load();
      },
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
                label(_files[_selectedVolume]),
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
    final entry = _files[index];
    final id = entry.document.id;
    final variants = widget.volumes[index].candidates
        .where(supportsSeriesChapters)
        .toList();
    final chapters = _chapters[id];
    final palette = CNPalette.of(context);
    final secondary = TextStyle(fontSize: 13, color: palette.textSecondary);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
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
                PopupMenuButton<LibraryEntry>(
                  tooltip: '选择目录版本',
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
                        child: Flexible(
                          child: Text(
                            [
                              readerVolumeEdition(variant) ?? '未注明版本',
                              readerVolumeDetails(variant),
                            ].join(' · '),
                          ),
                        ),
                      ),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                    child: Text(
                      '${readerVolumeEdition(entry) ?? '未注明版本'} ▾',
                      style: secondary,
                    ),
                  ),
                ),
            ],
          ),
          Divider(height: 12, color: palette.separator),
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
                      Text('第 ${chapter.pageIndex + 1} 页', style: secondary),
                      const SizedBox(width: 8),
                      Icon(
                        CupertinoIcons.chevron_right,
                        size: 12,
                        color: palette.textSecondary,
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
                  child: const Text('重试'),
                ),
              ],
            )
          else
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text(
                chapters != null
                    ? '此卷没有章节目录'
                    : !supportsSeriesChapters(entry)
                    ? '此文件格式暂不支持目录预览'
                    : _loading == id
                    ? '正在读取目录…'
                    : '等待读取目录',
                style: secondary,
              ),
            ),
        ],
      ),
    );
  }
}
