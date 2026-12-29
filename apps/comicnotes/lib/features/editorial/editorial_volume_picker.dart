import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import 'editorial_volume_pager.dart';

typedef EditorialVolumeChoice = ({
  DocumentId? id,
  bool online,
  List<DocumentId> batch,
  bool batchMetadata,
});

/// A bounded summary picker: neither rebuilding nor selecting a row reads the
/// whole library, page maps, image data or remote file information.
class EditorialVolumePicker extends StatefulWidget {
  const EditorialVolumePicker({
    super.key,
    required this.catalog,
    required this.seriesId,
    this.canBatchMetadata = false,
  });
  final SqliteLibraryCatalog catalog;
  final SeriesId seriesId;
  final bool canBatchMetadata;

  @override
  State<EditorialVolumePicker> createState() => _EditorialVolumePickerState();
}

class _EditorialVolumePickerState extends State<EditorialVolumePicker> {
  final _search = TextEditingController();
  late final EditorialVolumePager _pager;
  StreamSubscription<void>? _changes, _chapterChanges;
  List<LibraryEntry>? _chapterPage;
  Map<DocumentId, int?> _chapterCounts = const {};
  final _batchIds = <DocumentId>{};
  bool _batch = false;

  @override
  void initState() {
    super.initState();
    _pager = EditorialVolumePager(
      query: (text, limit, offset) => widget.catalog.searchSummaries(
        text,
        limit,
        offset,
        seriesId: widget.seriesId,
      ),
    );
    _pager.reload();
    _pager.addListener(_refresh);
    _changes = widget.catalog.organizationChanges.listen(
      (_) => _pager.reload(),
    );
    _chapterChanges = widget.catalog.chapterDirectoryChanges.listen((_) {
      _chapterPage = null;
      _refresh();
    });
    _cacheVisibleChapterCounts();
  }

  void _refresh() {
    if (mounted) setState(_cacheVisibleChapterCounts);
  }

  void _cacheVisibleChapterCounts() {
    final entries = _pager.items;
    if (identical(_chapterPage, entries)) return;
    _chapterPage = entries;
    _chapterCounts = {
      for (final entry in entries) entry.document.id: _chapterCount(entry),
    };
  }

  int? _chapterCount(LibraryEntry entry) {
    final document = entry.document;
    try {
      final cached = widget.catalog.chapterCache(document.id, offline: true);
      return cached?.fingerprint == document.fingerprint &&
              cached?.pageCount == document.pageCount
          ? cached?.chapters.length
          : null;
    } on FormatException {
      return null;
    }
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
    unawaited(_chapterChanges?.cancel());
    _pager.removeListener(_refresh);
    _pager.dispose();
    _search.dispose();
    super.dispose();
  }

  void _choose(bool online) {
    final entry = _pager.selected;
    if (entry == null) return;
    Navigator.pop(context, (
      id: entry.document.id,
      online: online,
      batch: const <DocumentId>[],
      batchMetadata: false,
    ));
  }

  void _toggleBatch() => setState(() {
    _batch = !_batch;
    if (!_batch) _batchIds.clear();
  });

  void _selectBatch(DocumentId id) => setState(() {
    if (_batchIds.contains(id)) {
      _batchIds.remove(id);
    } else {
      _batchIds.add(id);
    }
  });

  bool _canBatch(LibraryEntry entry) =>
      !entry.document.isReflowableEpub &&
      const {
        DocumentFormat.cbz,
        DocumentFormat.pdf,
        DocumentFormat.epub,
      }.contains(entry.document.format);

  void _selectPage() => setState(() {
    _batchIds.addAll(
      _pager.items.where(_canBatch).map((entry) => entry.document.id),
    );
  });

  void _selectOnlyMissing() => setState(() {
    _batchIds
      ..clear()
      ..addAll([
        for (final entry in widget.catalog.summariesForSeries(widget.seriesId))
          if (_canBatch(entry) && (_chapterCount(entry) ?? 0) == 0)
            entry.document.id,
      ]);
  });

  Widget _chapterBadge(DocumentId id, CNPalette palette) {
    final count = _chapterCounts[id];
    return CNBadge(
      label: switch (count) {
        null => tr('目录待扫描'),
        0 => tr('缺目录'),
        _ => trf('已有目录 {count}', {'count': count}),
      },
      color: (count ?? 0) > 0 ? palette.accent : palette.textSecondary,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final selected = _pager.selected;
    final canMatch =
        selected != null &&
        selected.document.fingerprint?.isNotEmpty == true &&
        selected.document.pageCount > 0;
    final small = Theme.of(context).textTheme.bodySmall;
    return CNDialog(
      title: Text(_batch ? tr('选择要审核的卷册') : tr('卷册资料')),
      maxWidth: 720,
      scrollable: false,
      content: SizedBox(
        width: 640,
        height: 500,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.canBatchMetadata && !_batch)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  onPressed: () => Navigator.pop(context, (
                    id: null as DocumentId?,
                    online: false,
                    batch: const <DocumentId>[],
                    batchMetadata: true,
                  )),
                  icon: const Icon(CupertinoIcons.search, size: 16),
                  label: Text(tr('批量补全卷册资料')),
                ),
              ),
            TextField(
              key: const ValueKey('metadata-volume-search'),
              controller: _search,
              maxLength: 160,
              decoration: InputDecoration(
                labelText: tr('搜索卷名或版本'),
                prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                counterText: '',
                isDense: true,
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: tr('清除搜索'),
                        icon: const Icon(CupertinoIcons.xmark_circle, size: 16),
                        onPressed: () {
                          _search.clear();
                          _pager.search('');
                        },
                      ),
              ),
              onChanged: _pager.search,
              onSubmitted: (_) => _pager.reload(),
            ),
            const SizedBox(height: 6),
            if (_batch)
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: !_pager.pending && _pager.items.any(_canBatch)
                        ? _selectPage
                        : null,
                    child: Text(tr('全选当前页')),
                  ),
                  TextButton(
                    onPressed: _pager.pending ? null : _selectOnlyMissing,
                    child: Text(tr('仅选缺目录卷')),
                  ),
                ],
              ),
            SizedBox(
              height: 2,
              child: _pager.pending ? const LinearProgressIndicator() : null,
            ),
            Expanded(
              child: _pager.error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(tr('暂时无法读取书库列表。')),
                          TextButton.icon(
                            onPressed: _pager.reload,
                            icon: const Icon(
                              CupertinoIcons.arrow_clockwise,
                              size: 16,
                            ),
                            label: Text(tr('重试')),
                          ),
                        ],
                      ),
                    )
                  : _pager.items.isEmpty
                  ? Center(
                      child: Text(
                        _pager.pending ? tr('正在筛选…') : tr('没有找到卷册。'),
                        style: small,
                      ),
                    )
                  : Scrollbar(
                      child: ListView.builder(
                        key: PageStorageKey((
                          'metadata-volumes',
                          _pager.query,
                          _pager.page,
                        )),
                        itemCount: _pager.items.length,
                        itemBuilder: (context, index) {
                          final entry = _pager.items[index];
                          final id = entry.document.id;
                          final format = entry.document.format;
                          final batchAllowed = _canBatch(entry);
                          if (_batch) {
                            return CNCheckboxListTile(
                              key: ValueKey('batch-volume-${id.value}'),
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
                              secondary: _chapterBadge(id, palette),
                              value: _batchIds.contains(id),
                              onChanged: batchAllowed && !_pager.pending
                                  ? (_) => _selectBatch(id)
                                  : null,
                              title: Text(
                                volumeDisplayName(
                                  entry,
                                  includeVolumeTitle: true,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                batchAllowed
                                    ? [
                                        format.name.toUpperCase(),
                                        ?entry.edition,
                                      ].join(' · ')
                                    : entry.document.isReflowableEpub
                                    ? tr('文字 EPUB 使用原生目录')
                                    : tr('该格式不支持批量目录'),
                              ),
                            );
                          }
                          final active = _pager.selectedId == entry.document.id;
                          return ListTile(
                            key: ValueKey(
                              'metadata-volume-${entry.document.id.value}',
                            ),
                            dense: true,
                            selected: active,
                            selectedTileColor: palette.selected,
                            leading: Icon(
                              active
                                  ? CupertinoIcons.checkmark_circle_fill
                                  : CupertinoIcons.circle,
                              size: 19,
                              color: active
                                  ? palette.accent
                                  : palette.textSecondary,
                            ),
                            trailing: _chapterBadge(id, palette),
                            title: Text(
                              volumeDisplayName(
                                entry,
                                includeVolumeTitle: true,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: entry.edition == null
                                ? null
                                : Text(
                                    entry.edition!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                            onTap: _pager.pending
                                ? null
                                : () => _pager.select(entry.document.id),
                          );
                        },
                      ),
                    ),
            ),
            const Divider(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    trf('第 {page} 页 · 本页 {count} 卷', {
                      'page': _pager.page,
                      'count': _pager.items.length,
                    }),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                ),
                IconButton(
                  tooltip: tr('上一页'),
                  style: CNCompactWindowToolbar.buttonStyle(context),
                  onPressed: _pager.hasPrevious ? _pager.previous : null,
                  icon: const Icon(CupertinoIcons.chevron_left, size: 15),
                ),
                IconButton(
                  tooltip: tr('下一页'),
                  style: CNCompactWindowToolbar.buttonStyle(context),
                  onPressed: _pager.hasNext ? _pager.next : null,
                  icon: const Icon(CupertinoIcons.chevron_right, size: 15),
                ),
              ],
            ),
            if (!_batch && selected != null && !canMatch)
              Text(
                tr('此卷还没有稳定页面记录，请先正常打开一次。'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: small,
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        TextButton(
          onPressed: _toggleBatch,
          child: Text(_batch ? tr('返回单卷') : tr('批量审核目录')),
        ),
        if (_batch)
          FilledButton(
            onPressed: _batchIds.isEmpty
                ? null
                : () => Navigator.pop(context, (
                    id: null as DocumentId?,
                    online: false,
                    batch: _batchIds.toList(),
                    batchMetadata: false,
                  )),
            child: Text(trf('审核所选 {count} 卷', {'count': _batchIds.length})),
          )
        else ...[
          TextButton(
            onPressed: selected == null ? null : () => _choose(false),
            child: Text(tr('编辑目录与资料')),
          ),
          FilledButton.icon(
            onPressed: canMatch ? () => _choose(true) : null,
            icon: const Icon(CupertinoIcons.search, size: 16),
            label: Text(tr('在线匹配本卷')),
          ),
        ],
      ],
    );
  }
}
