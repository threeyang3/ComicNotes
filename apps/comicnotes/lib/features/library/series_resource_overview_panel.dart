import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../discovery/comic_discovery.dart';
import '../discovery/series_metadata_panel.dart';
import 'import_title.dart';
import 'series_resource_overview.dart';
import 'volume_display_name.dart';

class SeriesResourceOverviewPanel extends StatefulWidget {
  const SeriesResourceOverviewPanel({
    super.key,
    required this.overview,
    required this.seriesId,
    this.discovery,
  });

  final SeriesResourceOverview overview;
  final String seriesId;
  final ComicDiscovery? discovery;

  @override
  State<SeriesResourceOverviewPanel> createState() =>
      _SeriesResourceOverviewPanelState();
}

class _SeriesResourceOverviewPanelState
    extends State<SeriesResourceOverviewPanel> {
  late String? _selectedEdition = widget.overview.lastRead == null
      ? widget.overview.editions.firstOrNull?.edition
      : normalizeDocumentEdition(widget.overview.lastRead!.edition);
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final overview = widget.overview;
    if (overview.editions.isEmpty) return const SizedBox.shrink();
    final selected =
        overview.editions
            .where((scope) => scope.edition == _selectedEdition)
            .firstOrNull ??
        overview.editions.first;
    final palette = CNPalette.of(context);
    final discovery = widget.discovery;
    final otherEntries = selected.otherEntries.toSet();
    final scopeLabel = selected.edition ?? '版本未标记';
    final registration = [
      if (selected.registeredVolumes.isNotEmpty)
        _volumeLabel(selected.registeredVolumes),
      '${selected.registeredVolumes.length} 个普通卷号',
      '${selected.fileCount} 个文件',
      if (selected.otherEntries.isNotEmpty)
        '${selected.otherEntries.length} 个特殊或待核对文件',
    ].join(' · ');
    final local = [
      if (selected.localVolumes.isNotEmpty) _volumeLabel(selected.localVolumes),
      '${selected.localFileCount} 个文件有可用本机副本记录',
    ].join(' · ');
    final last = selected.lastRead;
    final reading = [
      if (selected.completedVolumes.isNotEmpty)
        '已读${_volumeLabel(selected.completedVolumes)}'
      else if (selected.completedFileCount == 0)
        '暂无读完记录',
      if (selected.completedFileCount > 0)
        '${selected.completedFileCount} 个文件已读完',
      if (last != null)
        '最近读到${_entryLabel(last, otherEntries.contains(last))} · 第 ${last.progress!.pageIndex + 1} 页',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: palette.separator),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    '资源概览',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    '全作品 · ${overview.fileCount} 个文件',
                    style: TextStyle(
                      fontSize: 12,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
              _row(
                context,
                '出版参考',
                discovery == null
                    ? const Text('暂无出版参考')
                    : SeriesPublicationStatus(
                        model: discovery,
                        seriesId: widget.seriesId,
                        showUnknown: true,
                      ),
              ),
              _row(
                context,
                '版本范围',
                overview.editions.length == 1
                    ? Text(scopeLabel)
                    : Align(
                        alignment: Alignment.centerLeft,
                        child: PopupMenuButton<SeriesResourceEdition>(
                          tooltip: '资源版本范围',
                          initialValue: selected,
                          onSelected: (scope) =>
                              setState(() => _selectedEdition = scope.edition),
                          itemBuilder: (context) => [
                            for (final scope in overview.editions)
                              CNCheckedMenuItem(
                                value: scope,
                                checked: scope == selected,
                                child: Text(scope.edition ?? '版本未标记'),
                              ),
                          ],
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  scopeLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: palette.accent),
                                ),
                              ),
                              Icon(
                                Icons.arrow_drop_down,
                                color: palette.accent,
                                size: 16,
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
              _row(context, '已登记资源', Text(registration)),
              _row(context, '本机资源', Text(local)),
              _row(context, '阅读情况', Text(reading)),
              if (selected.gaps.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    '「$scopeLabel」范围内第 ${_rangeText(selected.gaps)} 卷未登记',
                    style: TextStyle(
                      color: palette.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ),
              ExpansionTile(
                title: const Text('资源详情', style: TextStyle(fontSize: 12)),
                minTileHeight: 30,
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                shape: const Border(),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                onExpansionChanged: (value) =>
                    setState(() => _expanded = value),
                children: _expanded
                    ? [
                        if (discovery != null)
                          SeriesPublicationReferenceDetails(
                            model: discovery,
                            seriesId: widget.seriesId,
                          ),
                        const Padding(
                          padding: EdgeInsets.only(top: 6, bottom: 4),
                          child: Text(
                            '本机状态按已登记的副本记录统计。',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                        if (!selected.canCompareNumbering)
                          const Text(
                            '当前版本或卷号口径待核对。',
                            style: TextStyle(fontSize: 12),
                          ),
                        if (selected.gaps.length > 4)
                          Text(
                            '完整内部缺口为第 ${_rangeText(selected.gaps, limit: selected.gaps.length)} 卷',
                            style: const TextStyle(fontSize: 12),
                          ),
                        for (final entry in selected.entries)
                          _fileDetails(
                            context,
                            selected,
                            entry,
                            otherEntries.contains(entry),
                          ),
                      ]
                    : const [],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, String title, Widget content) {
    final palette = CNPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: DefaultTextStyle.merge(
        style: TextStyle(fontSize: 12, color: palette.textSecondary),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 76, child: Text(title)),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }

  Widget _fileDetails(
    BuildContext context,
    SeriesResourceEdition scope,
    LibraryEntry entry,
    bool other,
  ) {
    final palette = CNPalette.of(context);
    final title = _entryLabel(entry, other);
    final filename = entry.document.title?.trim();
    final state = [
      if (scope.availableLocalDocuments.contains(entry.document.id))
        '有可用本机副本记录'
      else
        '暂无可用本机副本记录',
      if (entry.document.needsPreparation) '页数待解析',
      if (entry.progress?.completed == true) '已读完',
      if (other) '特殊或待核对',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        [
          title,
          if (filename != null && filename.isNotEmpty && filename != title)
            filename,
          state,
        ].join(' · '),
        style: TextStyle(fontSize: 12, color: palette.textSecondary),
      ),
    );
  }

  static String _entryLabel(LibraryEntry entry, bool other) => other
      ? entry.publication.title
      : ImportTitle.volumeLabel(confirmedVolumeNumber(entry.publication)!);
}

String _volumeLabel(List<int> numbers) {
  final ranges = <({int first, int last})>[];
  var first = numbers.first;
  var last = first;
  for (final number in numbers.skip(1)) {
    if (number - last != 1) {
      ranges.add((first: first, last: last));
      first = number;
    }
    last = number;
  }
  ranges.add((first: first, last: last));
  return '第 ${_rangeText(ranges)} 卷';
}

String _rangeText(List<({int first, int last})> ranges, {int limit = 4}) {
  final text = ranges
      .take(limit)
      .map(
        (range) => range.first == range.last
            ? '${range.first}'
            : '${range.first}–${range.last}',
      )
      .join('、');
  return ranges.length > limit ? '$text 等' : text;
}
