import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import '../../platform/artwork_file_picker.dart';
import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../covers/cover_crop_dialog.dart';
import 'edition_tags.dart';
import 'volume_display_name.dart';
import 'series_cover.dart';

typedef SeriesCoverChoice = ({Uri? uri});

/// A null result is dismissal; a choice with a null URI restores automatic art.
Future<SeriesCoverChoice?> chooseSeriesCover(
  BuildContext context, {
  required SeriesSummary summary,
  required CoverCache? covers,
  required Directory? applicationSupport,
}) async {
  final entries = [...summary.documents]
    ..sort((a, b) {
      final order = a.publication.sortOrder.compareTo(b.publication.sortOrder);
      if (order != 0) return order;
      final number = (volumeNumber(a) ?? 1 << 30).compareTo(
        volumeNumber(b) ?? 1 << 30,
      );
      if (number != 0) return number;
      return a.document.id.value.compareTo(b.document.id.value);
    });
  final selection = await showDialog<Object>(
    context: context,
    builder: (context) => CNDialog(
      title: Text(tr('选择系列封面')),
      maxWidth: 620,
      scrollable: false,
      content: SizedBox(
        width: 580,
        height: 380,
        child: GridView.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 132,
            mainAxisExtent: 194,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
          ),
          itemCount: entries.length,
          itemBuilder: (context, index) {
            final entry = entries[index];
            final uri = seriesCoverUri(entry.document.id.value);
            final selected = summary.series.coverUri == uri;
            final title = volumeDisplayName(entry, includeVolumeTitle: true);
            final editionTags = editionLabelsForEntry(entry);
            final palette = CNPalette.of(context);
            return Semantics(
              key: ValueKey('series-cover:${entry.document.id.value}'),
              button: true,
              selected: selected,
              child: Material(
                color: selected
                    ? palette.accent.withValues(alpha: .14)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.pop(context, (uri: uri)),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Column(
                      children: [
                        Expanded(
                          child: Stack(
                            alignment: Alignment.topRight,
                            children: [
                              ComicCover(
                                document: entry.document,
                                title: title,
                                cache: covers,
                                seriesCover: entry.publication.coverUri,
                                centerInFrame: true,
                                applyFolderCover: false,
                              ),
                              if (selected)
                                Icon(
                                  CupertinoIcons.checkmark_circle_fill,
                                  color: palette.accent,
                                  size: 18,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (editionTags.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          EditionTags.labels(editionTags, compact: true),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      actions: [
        if (summary.series.coverUri != null)
          TextButton(
            onPressed: () => Navigator.pop(context, (uri: null)),
            child: Text(tr('恢复自动')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        if (applicationSupport != null)
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, _localImage),
            icon: const Icon(CupertinoIcons.photo, size: 16),
            label: Text(tr('选取图片…')),
          ),
      ],
    ),
  );
  if (selection != _localImage) return selection as SeriesCoverChoice?;
  if (!context.mounted || applicationSupport == null) return null;
  try {
    final file = await pickArtworkFile(tr('选取封面'));
    if (file == null || !context.mounted) return null;
    final uri = await showCoverCropDialog(
      context,
      title: summary.series.title,
      applicationSupport: applicationSupport,
      loadOriginal: () async {
        if (await file.length() > 40 * 1024 * 1024) {
          throw FormatException(tr('请选取小于 40 MB 的图片'));
        }
        return file.readAsBytes();
      },
    );
    return uri == null ? null : (uri: uri);
  } catch (error) {
    if (context.mounted) {
      cnShowNotice(
        context,
        CNNotice(
          title: error is FormatException ? error.message : tr('无法打开封面图片。'),
          kind: CNNoticeKind.error,
        ),
        replaceCurrent: true,
      );
    }
    return null;
  }
}

const _localImage = Object();
