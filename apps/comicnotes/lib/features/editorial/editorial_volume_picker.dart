import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import 'editorial_volume_pager.dart';

typedef EditorialVolumeChoice = ({DocumentId id, bool online});

/// A bounded summary picker: neither rebuilding nor selecting a row reads the
/// whole library, page maps, image data or remote file information.
class EditorialVolumePicker extends StatefulWidget {
  const EditorialVolumePicker({super.key, required this.catalog});
  final SqliteLibraryCatalog catalog;

  @override
  State<EditorialVolumePicker> createState() => _EditorialVolumePickerState();
}

class _EditorialVolumePickerState extends State<EditorialVolumePicker> {
  final _search = TextEditingController();
  late final EditorialVolumePager _pager;
  StreamSubscription<void>? _changes;

  @override
  void initState() {
    super.initState();
    _pager = EditorialVolumePager(query: widget.catalog.searchSummaries);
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
    Navigator.pop(context, (id: entry.document.id, online: online));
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
      title: const Text('卷册资料'),
      maxWidth: 720,
      scrollable: false,
      content: SizedBox(
        width: 640,
        height: 500,
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (constraints.maxHeight >= 320) ...[
                Text('选择具体一卷，再匹配书目或编辑章节；不会自动扫描网盘。', style: small),
                const SizedBox(height: 10),
              ],
              TextField(
                key: const ValueKey('metadata-volume-search'),
                controller: _search,
                maxLength: 160,
                decoration: InputDecoration(
                  labelText: '搜索作品、卷名、作者或版本',
                  prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                  counterText: '',
                  isDense: true,
                  suffixIcon: _search.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: const Icon(
                            CupertinoIcons.xmark_circle,
                            size: 16,
                          ),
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
                            final active =
                                _pager.selectedId == entry.document.id;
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
                                entry.series.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${volumeDisplayName(entry, includeVolumeTitle: true)}'
                                '${entry.edition == null ? '' : ' · ${entry.edition}'}',
                                maxLines: 2,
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
              if (selected != null && !canMatch)
                Text(
                  '此卷还没有稳定页面记录，请先正常打开一次。',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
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
    );
  }
}
