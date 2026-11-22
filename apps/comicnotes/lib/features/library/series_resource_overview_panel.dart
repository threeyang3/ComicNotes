import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'edition_tags.dart';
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
      : editionIdentityLabel(widget.overview.lastRead!);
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
    final touch = CNTheme.usesTouchLayout(context);
    final localColor = palette.dark
        ? const Color(0xFFA0DECB)
        : const Color(0xFF1B6956);
    final chooseEdition = overview.editions.length > 1;
    final scopeLabel = selected.edition ?? '版本未标记';
    return Container(
      key: const ValueKey('series-resource-overview'),
      margin: const EdgeInsets.only(top: CNSpace.xs),
      padding: const EdgeInsets.symmetric(horizontal: CNSpace.sm),
      decoration: BoxDecoration(
        color: palette.sidebar,
        borderRadius: const BorderRadius.all(Radius.circular(12)),
        border: Border.all(color: palette.separator, width: .5),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // A compact, independently focusable summary; opening the version
          // menu never toggles the detail disclosure or selects a file.
          Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              TextButton(
                key: const ValueKey('resource-summary-toggle'),
                style: TextButton.styleFrom(
                  foregroundColor: palette.textSecondary,
                  minimumSize: Size(0, touch ? 44 : 36),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.standard,
                ),
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Tooltip(
                  message: '资源详情',
                  child: Semantics(
                    button: true,
                    label: _expanded ? '收起资源详情' : '展开资源详情',
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Icon(CupertinoIcons.square_stack_3d_up, size: 16),
                        const SizedBox(width: 6),
                        const Text('已入库', style: TextStyle(fontSize: 12)),
                        Text(
                          '${selected.fileCount} 个文件',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          '本机可读',
                          style: TextStyle(fontSize: 12, color: localColor),
                        ),
                        Text(
                          '${selected.localFileCount} 个文件',
                          style: TextStyle(
                            fontSize: 12,
                            color: localColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          _expanded
                              ? CupertinoIcons.chevron_up
                              : CupertinoIcons.chevron_down,
                          size: 10,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (chooseEdition)
                CNPopupMenuButton<SeriesResourceEdition>(
                  tooltip: '资源版本范围',
                  initialValue: selected,
                  onSelected: (scope) =>
                      setState(() => _selectedEdition = scope.edition),
                  itemBuilder: (_) => [
                    for (final scope in overview.editions)
                      CNCheckedMenuItem(
                        value: scope,
                        checked: scope == selected,
                        child: scope.edition == null
                            ? const Text('版本未标记')
                            : EditionTags(edition: scope.edition),
                      ),
                  ],
                  child: Container(
                    constraints: BoxConstraints(minHeight: touch ? 44 : 32),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (selected.edition == null)
                          Text(
                            scopeLabel,
                            style: TextStyle(
                              fontSize: 12,
                              color: palette.textSecondary,
                            ),
                          )
                        else
                          Flexible(
                            child: EditionTags(edition: selected.edition),
                          ),
                        const SizedBox(width: CNSpace.xxs),
                        const Icon(CupertinoIcons.chevron_down, size: 9),
                      ],
                    ),
                  ),
                )
              else if (selected.edition != null)
                EditionTags(edition: selected.edition),
            ],
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Divider(height: 8, color: palette.separator),
                  _ResourceFiles(
                    edition: selected,
                    workFileCount: chooseEdition ? overview.fileCount : null,
                    localColor: localColor,
                  ),
                ],
              ),
            ),
        ],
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

String _rangeText(List<({int first, int last})> ranges) => ranges
    .map(
      (range) => range.first == range.last
          ? '${range.first}'
          : '${range.first}–${range.last}',
    )
    .join('、');
