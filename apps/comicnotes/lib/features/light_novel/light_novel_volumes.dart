import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import '../reader/reader_volume_picker.dart' show ReaderVolumeSelection;
import '../reader/reader_volume_sequence.dart';
import 'light_novel_edition_editor.dart';
import 'light_novel_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Different files remain distinct editions within the same confirmed volume.
/// Unnumbered extras keep their own publication identity.
List<List<LibraryEntry>> lightNovelVolumeGroups(
  Iterable<LibraryEntry> entries,
) {
  final groups = <(SeriesId, int?, PublicationId?), List<LibraryEntry>>{};
  for (final entry in entries) {
    final number = confirmedVolumeNumber(entry.publication);
    groups
        .putIfAbsent((
          entry.series.id,
          number,
          number == null ? entry.publication.id : null,
        ), () => [])
        .add(entry);
  }
  return groups.values.toList()..sort((a, b) {
    final first = a.first.publication, second = b.first.publication;
    final order = (first.number ?? first.sortOrder).compareTo(
      second.number ?? second.sortOrder,
    );
    return order != 0 ? order : first.title.compareTo(second.title);
  });
}

String? _editionIdentity(LightNovelEdition? value) {
  if (value == null) return null;
  final fields = [
    value.language,
    value.translator,
    value.publisher,
    value.imprint,
    value.revision,
    value.extras,
  ].map((field) => field.trim().toLowerCase()).toList();
  if (value.kind == LightNovelEditionKind.unspecified &&
      fields.every((field) => field.isEmpty)) {
    return null;
  }
  return jsonEncode([value.kind.name, ...fields]);
}

LibraryEntry? preferredLightNovelVolume(
  LightNovelStore store,
  ReaderVolumeTarget target,
  LibraryEntry current, {
  DocumentId? remembered,
}) {
  final candidates = target.candidates
      .where((entry) => entry.document.format == DocumentFormat.epub)
      .toList();
  final chosen = candidates
      .where((entry) => entry.document.id == remembered)
      .firstOrNull;
  if (chosen != null) return chosen;
  final identity = _editionIdentity(store.editionFor(current.document.id));
  if (identity != null) {
    final matching = candidates
        .where(
          (entry) =>
              _editionIdentity(store.editionFor(entry.document.id)) == identity,
        )
        .toList();
    return matching.length == 1 ? matching.single : null;
  }
  // Unknown editions never fall back to comic region labels such as 台版.
  // Multiple versions, or a new explicit translation, require a choice.
  return candidates.length == 1 &&
          _editionIdentity(store.editionFor(candidates.single.document.id)) ==
              null
      ? candidates.single
      : null;
}

Future<ReaderVolumeSelection?> showLightNovelVolumePicker(
  BuildContext context,
  LightNovelStore store,
  List<ReaderVolumeTarget> volumes,
  LibraryEntry current, {
  String? title,
}) {
  final effectiveTitle = title ?? tr('选择轻小说卷册与版本');
  final choices = [
    for (final target in volumes)
      for (final entry in target.candidates)
        if (entry.document.format == DocumentFormat.epub)
          (target: target, entry: entry),
  ];
  return showDialog<ReaderVolumeSelection>(
    context: context,
    builder: (context) {
      final palette = CNPalette.of(context);
      return CNDialog(
        maxWidth: 480,
        scrollable: false,
        title: Text(effectiveTitle),
        content: SizedBox(
          width: 480,
          height: (MediaQuery.sizeOf(context).height * .6).clamp(120, 480),
          child: ListView.separated(
            itemCount: choices.length,
            separatorBuilder: (_, _) => Divider(
              height: 1,
              thickness: .5,
              color: palette.separator.withValues(alpha: .55),
            ),
            itemBuilder: (context, index) {
              final choice = choices[index];
              final isCurrent = choice.entry.document.id == current.document.id;
              return ListTile(
                shape: const RoundedRectangleBorder(
                  borderRadius: CNRadius.control,
                ),
                selected: isCurrent,
                title: Text(
                  volumeDisplayName(choice.entry, includeVolumeTitle: true),
                ),
                subtitle: Text(
                  [
                    lightNovelEditionLabel(
                      store.editionFor(choice.entry.document.id),
                    ),
                    choice.entry.document.originalFilename ??
                        choice.entry.document.title ??
                        choice.entry.publication.title,
                  ].join('\n'),
                ),
                trailing: isCurrent ? CNBadge(label: tr('当前阅读')) : null,
                onTap: isCurrent ? null : () => Navigator.pop(context, choice),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('取消换卷')),
          ),
        ],
      );
    },
  );
}
