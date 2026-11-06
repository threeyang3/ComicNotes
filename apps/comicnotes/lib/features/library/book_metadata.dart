import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'document_edition_editor.dart';
import 'volume_display_name.dart';

bool canShowBookMetadata(LibraryEntry entry) {
  final replica = entry.replica;
  final supported = switch (entry.document.format) {
    DocumentFormat.cbz ||
    DocumentFormat.epub ||
    DocumentFormat.mobi ||
    DocumentFormat.pdf => true,
    _ => false,
  };
  return supported && replica?.availability == DocumentAvailability.available;
}

Future<ComicInfo?> _readBookMetadata(
  DocumentId id,
  Future<ComicDocument> Function(DocumentId) openDocument,
) async {
  final document = await openDocument(id);
  try {
    return document.embeddedComicInfo;
  } finally {
    await document.close();
  }
}

/// Reuses file metadata while the local archive and its companion are unchanged.
class BookMetadataLoader {
  BookMetadataLoader({
    required this.openDocument,
    required this.localSourceVersion,
  });

  final Future<ComicDocument> Function(DocumentId) openDocument;
  final Future<String?> Function(DocumentId) localSourceVersion;
  final _recent = <DocumentId, ({String version, ComicInfo? info})>{};

  void remember(DocumentId id, String version, ComicInfo? info) {
    _recent.remove(id);
    _recent[id] = (version: version, info: info);
    if (_recent.length > 32) _recent.remove(_recent.keys.first);
  }

  Future<ComicInfo?> load(DocumentId id) async {
    final version = await _version(id);
    final saved = _recent[id];
    if (version != null && saved?.version == version) {
      remember(id, version, saved!.info);
      return saved.info;
    }
    final info = await _readBookMetadata(id, openDocument);
    if (version != null && await _version(id) == version) {
      remember(id, version, info);
    }
    return info;
  }

  Future<String?> _version(DocumentId id) async {
    try {
      return await localSourceVersion(id);
    } on Exception {
      return null;
    }
  }
}

Future<void> showBookMetadata(
  BuildContext context,
  LibraryEntry entry, {
  required Future<ComicDocument> Function(DocumentId) openDocument,
  Future<ComicInfo?> Function(DocumentId)? loadMetadata,
}) async {
  if (!canShowBookMetadata(entry)) return;
  Future<ComicInfo?>? embedded;
  await showDialog<void>(
    context: context,
    builder: (context) => CNDialog(
      title: const Text('书目信息'),
      content: SizedBox(
        width: 460,
        height: math.min(420.0, MediaQuery.sizeOf(context).height * .56),
        child: FutureBuilder<ComicInfo?>(
          future: embedded ??=
              loadMetadata?.call(entry.document.id) ??
              _readBookMetadata(entry.document.id, openDocument),
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '正在读取书目信息…',
                      style: CNTypography.bodySecondary.copyWith(
                        color: CNPalette.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              );
            }
            final info = snapshot.data;
            final number =
                volumeNumber(entry) ?? int.tryParse(info?.number ?? '');
            final author =
                entry.series.author ?? info?.writer ?? info?.penciller;
            final artist = info?.penciller;
            final releaseDate =
                entry.publication.releaseDate ?? info?.releaseDate;
            final rows = <(String, String?)>[
              ('书名', entry.publication.title),
              if (info?.title != entry.publication.title) ('文件书名', info?.title),
              ('系列', entry.series.title),
              if (number != null) ('卷册', '第 $number 卷'),
              (
                '版本',
                entry.editionIsManual
                    ? fileEdition(entry)
                    : fileEdition(entry) ?? info?.edition,
              ),
              ('原名', entry.series.originalTitle ?? info?.originalTitle),
              ('作者', author),
              if (artist != author) ('绘者', artist),
              ('译者', info?.translator),
              ('出版社', info?.publisher),
              ('出版品牌', info?.imprint),
              ('出版日期', releaseDate?.toIso8601String().split('T').first),
              (
                '原版出版',
                info?.originalReleaseDate?.toIso8601String().split('T').first,
              ),
              ('ISBN / EAN', info?.gtin),
              ('语言', info?.languageIso),
              ('原作语言', info?.originalLanguageIso),
              ('来源网址', info?.web),
              ('简介', info?.summary),
            ];
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final (label, value) in rows)
                    if (value != null && value.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(width: 86, child: Text(label)),
                            Expanded(child: SelectableText(value)),
                          ],
                        ),
                      ),
                  if (snapshot.hasError)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text('无法读取文件的书目信息。'),
                    ),
                ],
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    ),
  );
}
