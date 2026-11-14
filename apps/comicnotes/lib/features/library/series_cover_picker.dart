import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../covers/cover_crop_dialog.dart';
import 'document_edition_editor.dart';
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
      title: const Text('选择系列封面'),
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
            final edition = fileEdition(entry);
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
                                  Icons.check_circle,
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
                        if (edition != null && edition.isNotEmpty)
                          Text(
                            edition,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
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
            child: const Text('恢复自动'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        if (applicationSupport != null)
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, _localImage),
            icon: const Icon(Icons.image_outlined, size: 17),
            label: const Text('选取图片…'),
          ),
      ],
    ),
  );
  if (selection != _localImage) return selection as SeriesCoverChoice?;
  if (!context.mounted || applicationSupport == null) return null;
  try {
    final file = await openFile(
      confirmButtonText: '选取封面',
      acceptedTypeGroups: const [
        XTypeGroup(
          label: '图片',
          uniformTypeIdentifiers: [
            'public.png',
            'public.jpeg',
            'org.webmproject.webp',
          ],
          extensions: ['png', 'jpg', 'jpeg', 'webp'],
        ),
      ],
    );
    if (file == null || !context.mounted) return null;
    final uri = await showCoverCropDialog(
      context,
      title: summary.series.title,
      applicationSupport: applicationSupport,
      loadOriginal: () async {
        if (await file.length() > 40 * 1024 * 1024) {
          throw const FormatException('请选取小于 40 MB 的图片');
        }
        return file.readAsBytes();
      },
    );
    return uri == null ? null : (uri: uri);
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开封面图片。')));
    }
    return null;
  }
}

const _localImage = Object();
