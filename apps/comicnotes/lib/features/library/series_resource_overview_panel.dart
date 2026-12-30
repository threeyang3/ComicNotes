import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'import_title.dart';
import 'series_resource_overview.dart';
import 'volume_display_name.dart';

class SeriesResourceOverviewPanel extends StatelessWidget {
  const SeriesResourceOverviewPanel({
    super.key,
    required this.scope,
    required this.scopeLabel,
  });

  final SeriesResourceEdition scope;
  final String scopeLabel;

  @override
  Widget build(BuildContext context) {
    if (scope.entries.isEmpty) return const SizedBox.shrink();
    final palette = CNPalette.of(context);
    return Padding(
      key: const ValueKey('series-resource-overview'),
      padding: const EdgeInsets.only(top: CNSpace.xs),
      child: CNSurfaceCard(
        padding: const EdgeInsets.symmetric(
          horizontal: CNSpace.sm,
          vertical: 2,
        ),
        child: Wrap(
          spacing: CNSpace.md,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Tooltip(
              message: trf('已入库 {count} 个文件', {'count': scope.fileCount}),
              child: Text(
                trf('{count} 个文件', {'count': scope.fileCount}),
                style: CNTypography.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
            Tooltip(
              message: trf('本机可读 {count} 个文件', {'count': scope.localFileCount}),
              child: Text(
                trf('本机可读 {count}', {'count': scope.localFileCount}),
                style: CNTypography.caption.copyWith(
                  color: palette.textSecondary,
                ),
              ),
            ),
            if (scope.gaps.isNotEmpty)
              Tooltip(
                message: trf('第 {range} 卷未登记', {
                  'range': _rangeText(scope.gaps),
                }),
                child: Icon(
                  CupertinoIcons.exclamationmark_circle,
                  size: 15,
                  color: palette.warning,
                ),
              ),
            TextButton.icon(
              key: const ValueKey('resource-summary-toggle'),
              style: TextButton.styleFrom(
                minimumSize: Size(
                  0,
                  CNTheme.usesTouchLayout(context) ? 44 : 32,
                ),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => CNDialog(
                  title: Text(tr('文件清单')),
                  maxWidth: 640,
                  scrollable: false,
                  content: SizedBox(
                    width: 600,
                    child: _ResourceFiles(
                      edition: scope,
                      scopeLabel: scopeLabel,
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(tr('关闭')),
                    ),
                  ],
                ),
              ),
              icon: const Icon(CupertinoIcons.list_bullet, size: 15),
              label: Text(tr('查看文件')),
            ),
          ],
        ),
      ),
    );
  }
}

class _ResourceFiles extends StatelessWidget {
  const _ResourceFiles({required this.edition, required this.scopeLabel});
  final SeriesResourceEdition edition;
  final String scopeLabel;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final muted = CNTypography.caption.copyWith(color: palette.textSecondary);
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
    final others = edition.otherEntries;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            constraints.maxWidth <
            290 * MediaQuery.textScalerOf(context).scale(12) / 12;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              trf('{label} · {count} 个文件', {
                'label': scopeLabel,
                'count': edition.fileCount,
              }),
              style: muted,
            ),
            if (edition.gaps.isNotEmpty)
              Text(
                trf('第 {range} 卷未登记', {'range': _rangeText(edition.gaps)}),
                style: muted.copyWith(color: palette.warning),
              ),
            const SizedBox(height: CNSpace.xs),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount:
                    volumes.length + (others.isEmpty ? 0 : 1 + others.length),
                itemBuilder: (context, index) {
                  if (index == volumes.length) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: CNSpace.xs),
                      child: Text(
                        trf('特殊或待核对（{count}）', {'count': others.length}),
                        style: muted,
                      ),
                    );
                  }
                  final special = index > volumes.length;
                  return _fileRow(
                    special
                        ? others[index - volumes.length - 1]
                        : volumes[index],
                    compact: compact,
                    other: special,
                    localColor: palette.success,
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _fileRow(
    LibraryEntry entry, {
    required bool compact,
    bool other = false,
    required Color localColor,
  }) {
    return _ResourceFileRow(
      title: other
          ? entry.publication.title
          : ImportTitle.displayVolumeLabel(
              confirmedVolumeNumber(entry.publication)!,
            ),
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
              ? CupertinoIcons.checkmark_circle
              : CupertinoIcons.minus_circle,
          size: 14,
          color: statusColor,
        ),
        const SizedBox(width: 4),
        Text(
          hasLocalCopy ? tr('有本机副本') : tr('无本机副本'),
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
          Icon(CupertinoIcons.doc_text, size: 16, color: palette.textTertiary),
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
                if (needsPreparation) Text(tr('页数待解析'), style: secondary),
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
