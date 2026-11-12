import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import 'editorial_volume_pager.dart';

typedef EditorialVolumeChoice = ({
  DocumentId? id,
  bool online,
  List<DocumentId> batch,
});

/// A bounded summary picker: neither rebuilding nor selecting a row reads the
/// whole library, page maps, image data or remote file information.
class EditorialVolumePicker extends StatefulWidget {
  const EditorialVolumePicker({
    super.key,
    required this.catalog,
    required this.seriesId,
  });
  final SqliteLibraryCatalog catalog;
  final SeriesId seriesId;

  @override
  State<EditorialVolumePicker> createState() => _EditorialVolumePickerState();
}

class _EditorialVolumePickerState extends State<EditorialVolumePicker> {
  final _search = TextEditingController();
  late final EditorialVolumePager _pager;
  StreamSubscription<void>? _changes;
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
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    unawaited(_changes?.cancel());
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
      title: Text(_batch ? '选择要审核的卷册' : '卷册资料'),
      maxWidth: 720,
      scrollable: false,
      content: SizedBox(
        width: 640,
        height: 500,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('metadata-volume-search'),
              controller: _search,
              maxLength: 160,
              decoration: InputDecoration(
                labelText: '搜索卷名或版本',
                prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                counterText: '',
                isDense: true,
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除搜索',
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
                          const Text('暂时无法读取书库列表。'),
                          TextButton.icon(
                            onPressed: _pager.reload,
                            icon: const Icon(
                              CupertinoIcons.arrow_clockwise,
                              size: 16,
                            ),
                            label: const Text('重试'),
                          ),
                        ],
                      ),
                    )
                  : _pager.items.isEmpty
                  ? Center(
                      child: Text(
                        _pager.pending ? '正在筛选…' : '没有找到卷册。',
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
                          final batchAllowed =
                              format == DocumentFormat.cbz ||
                              format == DocumentFormat.pdf ||
                              format == DocumentFormat.epub;
                          if (_batch) {
                            return CheckboxListTile(
                              key: ValueKey('batch-volume-${id.value}'),
                              dense: true,
                              controlAffinity: ListTileControlAffinity.leading,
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
                                    : '批量目录目前仅支持 CBZ、PDF 和 EPUB',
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
                    '第 ${_pager.page} 页 · 本页 ${_pager.items.length} 卷',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                ),
                IconButton(
                  tooltip: '上一页',
                  style: CNCompactWindowToolbar.buttonStyle(context),
                  onPressed: _pager.hasPrevious ? _pager.previous : null,
                  icon: const Icon(CupertinoIcons.chevron_left, size: 15),
                ),
                IconButton(
                  tooltip: '下一页',
                  style: CNCompactWindowToolbar.buttonStyle(context),
                  onPressed: _pager.hasNext ? _pager.next : null,
                  icon: const Icon(CupertinoIcons.chevron_right, size: 15),
                ),
              ],
            ),
            if (!_batch && selected != null && !canMatch)
              Text(
                '此卷还没有稳定页面记录，请先正常打开一次。',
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
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: _toggleBatch,
          child: Text(_batch ? '返回单卷' : '批量审核目录'),
        ),
        if (_batch)
          FilledButton(
            onPressed: _batchIds.isEmpty
                ? null
                : () => Navigator.pop(context, (
                    id: null as DocumentId?,
                    online: false,
                    batch: _batchIds.toList(),
                  )),
            child: Text('审核所选 ${_batchIds.length} 卷'),
          )
        else ...[
          TextButton(
            onPressed: selected == null ? null : () => _choose(false),
            child: const Text('编辑目录与资料'),
          ),
          FilledButton.icon(
            onPressed: canMatch ? () => _choose(true) : null,
            icon: const Icon(CupertinoIcons.search, size: 16),
            label: const Text('在线匹配本卷'),
          ),
        ],
      ],
    );
  }
}
