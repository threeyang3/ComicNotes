import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/edition_tags.dart';
import 'reader_volume_sequence.dart';

typedef ReaderVolumeSelection = ({
  ReaderVolumeTarget target,
  LibraryEntry entry,
});

typedef _EditionFilter = ({bool all, String? edition});

Future<ReaderVolumeSelection?> showReaderVolumePicker(
  BuildContext context,
  List<ReaderVolumeTarget> volumes,
  LibraryEntry current,
) {
  final editions = {
    for (final volume in volumes)
      for (final entry in volume.candidates) readerVolumeEdition(entry),
  };
  final namedEditions = editions.nonNulls.toList()..sort();
  final filters = <_EditionFilter>[
    (all: true, edition: null),
    for (final edition in namedEditions) (all: false, edition: edition),
    if (editions.contains(null)) (all: false, edition: null),
  ];
  var selected = (all: false, edition: readerVolumeEdition(current));

  return showDialog<ReaderVolumeSelection>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final numbered = <ReaderVolumeSelection>[];
        final other = <ReaderVolumeSelection>[];
        final otherEditions = <ReaderVolumeSelection>[];
        for (final volume in volumes) {
          final candidates = selected.all
              ? volume.candidates
              : volume.candidates
                    .where(
                      (entry) => readerVolumeEdition(entry) == selected.edition,
                    )
                    .toList();
          if (candidates.isEmpty) {
            otherEditions.addAll(
              volume.candidates.map((entry) => (target: volume, entry: entry)),
            );
            continue;
          }
          (volume.isNumbered ? numbered : other).addAll(
            candidates.map((entry) => (target: volume, entry: entry)),
          );
        }

        final palette = CNPalette.of(context);
        final mac = Theme.of(context).platform == TargetPlatform.macOS;
        return CNDialog(
          insetPadding: const EdgeInsets.all(CNSpace.md),
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: (MediaQuery.sizeOf(context).height * .78).clamp(
              0.0,
              520.0,
            ),
          ),
          scrollable: false,
          titlePadding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
          contentPadding: EdgeInsets.zero,
          title: Row(
            children: [
              Expanded(
                child: Text(
                  '选择卷册',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: CNTypography.title.copyWith(
                    color: palette.textPrimary,
                  ),
                ),
              ),
              CNPopupMenuButton<_EditionFilter>(
                key: const ValueKey('reader-volume-edition'),
                tooltip: '选择版别',
                position: PopupMenuPosition.under,
                constraints: const BoxConstraints(minWidth: 148, maxWidth: 260),
                itemBuilder: (_) => [
                  for (final filter in filters)
                    CNCheckedMenuItem(
                      value: filter,
                      checked: filter == selected,
                      child: _EditionFilterLabel(filter),
                    ),
                ],
                onSelected: (filter) => setState(() => selected = filter),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 142),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: palette.separator),
                    borderRadius: CNRadius.control,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: _EditionFilterLabel(selected)),
                      const SizedBox(width: 6),
                      const Icon(CupertinoIcons.chevron_down, size: 11),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '取消换卷',
                style: mac ? CNCompactWindowToolbar.buttonStyle(context) : null,
                onPressed: () => Navigator.pop(context),
                icon: const Icon(CupertinoIcons.xmark, size: 14),
              ),
            ],
          ),
          content: SizedBox(
            key: const ValueKey('reader-volume-picker-panel'),
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Divider(height: 1),
                Flexible(
                  child: ListView(
                    key: ValueKey(selected),
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                    children: [
                      for (final (label, entries) in [
                        ('编号卷册', numbered),
                        ('其他卷册', other),
                        ('其他版别', otherEditions),
                      ])
                        if (entries.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                          for (final candidate in entries)
                            _VolumeRow(
                              candidate: candidate,
                              isCurrent:
                                  candidate.entry.document.id ==
                                  current.document.id,
                            ),
                        ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _EditionFilterLabel extends StatelessWidget {
  const _EditionFilterLabel(this.filter);

  final _EditionFilter filter;

  @override
  Widget build(BuildContext context) {
    if (filter.edition case final edition?) {
      return EditionTags(edition: edition);
    }
    return Text(
      filter.all ? '全部版别' : '未标注版别',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: CNTypography.bodySecondary.copyWith(
        color: CNPalette.of(context).textPrimary,
      ),
    );
  }
}

class _VolumeRow extends StatelessWidget {
  const _VolumeRow({required this.candidate, required this.isCurrent});

  final ReaderVolumeSelection candidate;
  final bool isCurrent;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final entry = candidate.entry;
    final title = readerVolumeTitle(entry, includeEdition: false);
    final edition = readerVolumeEdition(entry);
    final editionTags = editionLabelsForEntry(entry);
    final filename = entry.document.title?.trim();
    final hasSimilarFile = candidate.target.candidates.any(
      (other) =>
          other.document.id != entry.document.id &&
          readerVolumeTitle(other, includeEdition: false) == title &&
          readerVolumeEdition(other) == edition,
    );
    final includeTitle =
        filename != null &&
        filename.isNotEmpty &&
        (hasSimilarFile || filename != entry.publication.title.trim()) &&
        filename != title;
    final details = readerVolumeDetails(
      entry,
      includeTitle: includeTitle,
      includeFormat: hasSimilarFile,
    );
    final needsNumberConfirmation = readerVolumeSuggestedNumber(entry) != null;
    return ListTile(
      key: ValueKey(entry.document.id),
      dense: true,
      minTileHeight: 46,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      shape: const RoundedRectangleBorder(borderRadius: CNRadius.item),
      selected: isCurrent,
      selectedTileColor: mac
          ? palette.selected
          : palette.accent.withValues(alpha: .10),
      focusColor: mac ? palette.accent.withValues(alpha: .18) : null,
      hoverColor: mac ? palette.hover : null,
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: CNTypography.body.copyWith(
          color: palette.textPrimary,
          fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (editionTags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: EditionTags.labels(editionTags),
            ),
          Text(
            needsNumberConfirmation ? '卷号待确认 · $details' : details,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: CNTypography.bodySecondary.copyWith(
              color: palette.textSecondary,
              fontSize: 12,
            ),
          ),
        ],
      ),
      trailing: isCurrent
          ? Text(
              '当前阅读',
              style: TextStyle(
                color: palette.accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            )
          : null,
      onTap: isCurrent ? null : () => Navigator.pop(context, candidate),
    );
  }
}
