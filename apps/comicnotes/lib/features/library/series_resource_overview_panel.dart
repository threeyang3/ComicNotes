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
    final localColor = palette.dark
        ? const Color(0xFFA0DECB)
        : const Color(0xFF1B6956);
    final editionColor = palette.dark
        ? const Color(0xFFE4C5FF)
        : const Color(0xFF68418F);
    final chooseEdition = overview.editions.length > 1;
    final editionChip = DecoratedBox(
      decoration: BoxDecoration(
        color: editionColor.withValues(alpha: palette.dark ? .18 : .10),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 124),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  scopeLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: editionColor,
                  ),
                ),
              ),
              if (chooseEdition)
                Icon(Icons.arrow_drop_down, color: editionColor, size: 16),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: LayoutBuilder(
        builder: (context, constraints) => DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: palette.separator),
            borderRadius: CNRadius.control,
          ),
          child: ClipRRect(
            borderRadius: CNRadius.control,
            child: ExpansionTile(
              title: Wrap(
                spacing: constraints.maxWidth < 390 ? 10 : 20,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _ResourceCount(
                    label: '已入库',
                    count: selected.fileCount,
                    icon: Icons.layers_outlined,
                    tone: palette.accent,
                  ),
                  _ResourceCount(
                    label: '本机可读',
                    count: selected.localFileCount,
                    icon: Icons.storage_rounded,
                    tone: localColor,
                  ),
                  if (chooseEdition)
                    PopupMenuButton<SeriesResourceEdition>(
                      tooltip: '资源版本范围',
                      initialValue: selected,
                      onSelected: (scope) =>
                          setState(() => _selectedEdition = scope.edition),
                      itemBuilder: (_) => [
                        for (final scope in overview.editions)
                          CNCheckedMenuItem(
                            value: scope,
                            checked: scope == selected,
                            child: Text(scope.edition ?? '版本未标记'),
                          ),
                      ],
                      child: editionChip,
                    )
                  else if (selected.edition != null)
                    editionChip,
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (constraints.maxWidth >= 400) ...[
                    Text(
                      '资源详情',
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],
                  AnimatedRotation(
                    turns: _expanded ? .5 : 0,
                    duration: CNMotion.normal,
                    child: Icon(
                      Icons.expand_more,
                      size: 18,
                      color: palette.textSecondary,
                      semanticLabel: constraints.maxWidth < 400 ? '资源详情' : null,
                    ),
                  ),
                ],
              ),
              minTileHeight: 50,
              tilePadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 6,
              ),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              shape: const Border(),
              collapsedShape: const Border(),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              onExpansionChanged: (value) => setState(() => _expanded = value),
              children: _expanded
                  ? [
                      const Divider(height: 12),
                      DefaultTextStyle.merge(
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.textSecondary,
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            Text('版本 · $scopeLabel'),
                            if (chooseEdition)
                              Text('全作品 · ${overview.fileCount} 个文件'),
                            if (selected.registeredVolumes.isNotEmpty)
                              Text(
                                '已登记 · ${_volumeLabel(selected.registeredVolumes)}',
                              ),
                            if (selected.localVolumes.isNotEmpty)
                              Text(
                                '本机 · ${_volumeLabel(selected.localVolumes)}',
                              ),
                            if (selected.otherEntries.isNotEmpty)
                              Text(
                                '特殊或待核对 · ${selected.otherEntries.length} 个文件',
                              ),
                            if (selected.gaps.isNotEmpty)
                              Text(
                                '第 ${_rangeText(selected.gaps, limit: selected.gaps.length)} 卷未登记',
                              ),
                          ],
                        ),
                      ),
                      if (discovery != null)
                        SeriesPublicationReferenceDetails(
                          model: discovery,
                          seriesId: widget.seriesId,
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
          ),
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
        '有本机副本'
      else
        '无本机副本',
      if (entry.document.needsPreparation) '页数待解析',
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

class _ResourceCount extends StatelessWidget {
  const _ResourceCount({
    required this.label,
    required this.count,
    required this.icon,
    required this.tone,
  });

  final String label;
  final int count;
  final IconData icon;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final caption = TextStyle(fontSize: 11, color: palette.textSecondary);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 29,
          height: 29,
          decoration: BoxDecoration(
            color: tone.withValues(alpha: palette.dark ? .18 : .10),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(icon, size: 16, color: tone),
        ),
        const SizedBox(width: 7),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: caption),
            Text.rich(
              TextSpan(
                text: '$count',
                style: TextStyle(
                  fontSize: 17,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
                children: [TextSpan(text: ' 个文件', style: caption)],
              ),
            ),
          ],
        ),
      ],
    );
  }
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
