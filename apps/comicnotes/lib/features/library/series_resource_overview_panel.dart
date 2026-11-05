import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'import_title.dart';
import 'series_resource_overview.dart';
import 'volume_display_name.dart';

class SeriesResourceOverviewPanel extends StatefulWidget {
  const SeriesResourceOverviewPanel({super.key, required this.overview});

  final SeriesResourceOverview overview;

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
      padding: const EdgeInsets.only(top: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
            final showDetailsLabel = constraints.maxWidth >= 385 * textScale;
            final panelWidth = _expanded
                ? 480.0
                : chooseEdition || selected.edition != null
                ? 450.0
                : 390.0;
            return SizedBox(
              width: panelWidth * textScale,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: palette.separator),
                  borderRadius: CNRadius.control,
                ),
                child: ClipRRect(
                  borderRadius: CNRadius.control,
                  child: ListTileTheme.merge(
                    horizontalTitleGap: 8,
                    child: ExpansionTile(
                      title: Wrap(
                        spacing: 12,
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
                              onSelected: (scope) => setState(
                                () => _selectedEdition = scope.edition,
                              ),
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
                          if (showDetailsLabel) ...[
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
                              semanticLabel: showDetailsLabel ? null : '资源详情',
                            ),
                          ),
                        ],
                      ),
                      minTileHeight: 34,
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      shape: const Border(),
                      collapsedShape: const Border(),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      onExpansionChanged: (value) =>
                          setState(() => _expanded = value),
                      children: _expanded
                          ? [
                              Divider(height: 12, color: palette.separator),
                              _ResourceFiles(
                                edition: selected,
                                workFileCount: chooseEdition
                                    ? overview.fileCount
                                    : null,
                                localColor: localColor,
                              ),
                            ]
                          : const [],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ResourceFiles extends StatelessWidget {
  const _ResourceFiles({
    required this.edition,
    required this.workFileCount,
    required this.localColor,
  });

  final SeriesResourceEdition edition;
  final int? workFileCount;
  final Color localColor;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final muted = TextStyle(fontSize: 12, color: palette.textSecondary);
    final heading = muted.copyWith(
      color: palette.textPrimary,
      fontWeight: FontWeight.w600,
    );
    final warning = palette.dark
        ? const Color(0xFFFFD188)
        : const Color(0xFF8B570B);
    final other = edition.otherEntries.toSet();
    final volumes =
        edition.entries.where((entry) => !other.contains(entry)).toList()
          ..sort((a, b) {
            final order = confirmedVolumeNumber(
              a.publication,
            )!.compareTo(confirmedVolumeNumber(b.publication)!);
            return order == 0
                ? a.document.id.value.compareTo(b.document.id.value)
                : order;
          });
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth <
            290 * MediaQuery.textScalerOf(context).scale(12) / 12;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Wrap(
                spacing: 12,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('文件清单', style: heading),
                  if (workFileCount case final count?)
                    Text('全作品 $count 个文件', style: muted)
                  else if (edition.edition == null)
                    Text('版本未标记', style: muted),
                ],
              ),
            ),
            if (edition.gaps.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 2, bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: warning.withValues(alpha: palette.dark ? .12 : .08),
                  borderRadius: CNRadius.surface,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline_rounded, size: 15, color: warning),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '第 ${_rangeText(edition.gaps)} 卷未登记',
                        style: muted.copyWith(color: warning),
                      ),
                    ),
                  ],
                ),
              ),
            for (final entry in volumes) _fileRow(entry, compact: compact),
            if (edition.otherEntries.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(top: 9, bottom: 3),
                child: Text(
                  '特殊或待核对（${edition.otherEntries.length}）',
                  style: heading,
                ),
              ),
              for (final entry in edition.otherEntries)
                _fileRow(entry, compact: compact, other: true),
            ],
          ],
        );
      },
    );
  }

  Widget _fileRow(
    LibraryEntry entry, {
    required bool compact,
    bool other = false,
  }) {
    return _ResourceFileRow(
      title: other
          ? entry.publication.title
          : ImportTitle.volumeLabel(confirmedVolumeNumber(entry.publication)!),
      filename: entry.document.title?.trim(),
      hasLocalCopy: edition.availableLocalDocuments.contains(entry.document.id),
      needsPreparation: entry.document.needsPreparation,
      localColor: localColor,
      compact: compact,
    );
  }
}

class _ResourceFileRow extends StatelessWidget {
  const _ResourceFileRow({
    required this.title,
    required this.filename,
    required this.hasLocalCopy,
    required this.needsPreparation,
    required this.localColor,
    required this.compact,
  });

  final String title;
  final String? filename;
  final bool hasLocalCopy;
  final bool needsPreparation;
  final Color localColor;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final secondary = TextStyle(fontSize: 11, color: palette.textSecondary);
    final file = filename;
    final statusColor = hasLocalCopy ? localColor : palette.textSecondary;
    final status = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          hasLocalCopy
              ? Icons.check_circle_outline
              : Icons.remove_circle_outline,
          size: 14,
          color: statusColor,
        ),
        const SizedBox(width: 4),
        Text(
          hasLocalCopy ? '有本机副本' : '无本机副本',
          style: secondary.copyWith(color: statusColor),
        ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.separator)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
      child: Row(
        children: [
          Icon(
            Icons.description_outlined,
            size: 16,
            color: palette.textTertiary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: title,
                  excludeFromSemantics: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
                if (file != null && file.isNotEmpty && file != title)
                  Tooltip(
                    message: file,
                    excludeFromSemantics: true,
                    child: Text(
                      file,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: secondary,
                    ),
                  ),
                if (needsPreparation) Text('页数待解析', style: secondary),
                if (compact)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: status,
                  ),
              ],
            ),
          ),
          if (!compact) ...[const SizedBox(width: 12), status],
        ],
      ),
    );
  }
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
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: tone.withValues(alpha: palette.dark ? .18 : .10),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Icon(icon, size: 14, color: tone),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(label, style: caption),
              Text.rich(
                TextSpan(
                  text: '$count',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                  children: [TextSpan(text: ' 个文件', style: caption)],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _rangeText(List<({int first, int last})> ranges) => ranges
    .map(
      (range) => range.first == range.last
          ? '${range.first}'
          : '${range.first}–${range.last}',
    )
    .join('、');
