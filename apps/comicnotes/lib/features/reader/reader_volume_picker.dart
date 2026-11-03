import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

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

        return AlertDialog(
          title: const Text('选择卷册'),
          content: SizedBox(
            width: 420,
            height: (MediaQuery.sizeOf(context).height * .58).clamp(0.0, 420.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text('版别'),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButton<_EditionFilter>(
                        key: const ValueKey('reader-volume-edition'),
                        value: selected,
                        isExpanded: true,
                        isDense: true,
                        items: [
                          for (final filter in filters)
                            DropdownMenuItem(
                              value: filter,
                              child: Text(
                                filter.all ? '全部版别' : filter.edition ?? '未标注版别',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (filter) {
                          if (filter != null) setState(() => selected = filter);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView(
                    children: [
                      for (final (label, entries) in [
                        ('编号卷册', numbered),
                        ('其他卷册', other),
                        ('其他版别', otherEditions),
                      ])
                        if (entries.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              label,
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                          ),
                          for (final candidate in entries)
                            ListTile(
                              key: ValueKey(candidate.entry.document.id),
                              contentPadding: EdgeInsets.zero,
                              title: Text(readerVolumeTitle(candidate.entry)),
                              subtitle: Text(
                                readerVolumeDetails(candidate.entry),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing:
                                  candidate.entry.document.id ==
                                      current.document.id
                                  ? const Text('当前阅读')
                                  : null,
                              onTap:
                                  candidate.entry.document.id ==
                                      current.document.id
                                  ? null
                                  : () => Navigator.pop(context, candidate),
                            ),
                        ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消换卷'),
            ),
          ],
        );
      },
    ),
  );
}
