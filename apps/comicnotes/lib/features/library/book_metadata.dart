import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import 'document_edition_editor.dart';
import 'import_title.dart';
import 'publication_names.dart';
import 'volume_display_name.dart';
import 'book_file_paths.dart';

export 'book_file_paths.dart';

// Catalog details and recorded paths remain available for every file format,
// including files that are offline or still waiting for preparation.
bool canShowBookMetadata(LibraryEntry entry) => true;

bool _canReadEmbeddedMetadata(LibraryEntry entry) {
  final replica = entry.replica;
  final supported = switch (entry.document.format) {
    DocumentFormat.cbz ||
    DocumentFormat.epub ||
    DocumentFormat.mobi ||
    DocumentFormat.pdf => true,
    _ => false,
  };
  return supported &&
      !entry.document.needsPreparation &&
      replica?.availability == DocumentAvailability.available;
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
  CoverCache? covers,
  Future<List<BookFilePath>> Function()? loadFilePaths,
  VoidCallback? onEditEditorial,
}) async {
  final knownPaths = knownBookFilePaths(entry);
  final embedded = _canReadEmbeddedMetadata(entry)
      ? Future<ComicInfo?>.sync(
          () =>
              loadMetadata?.call(entry.document.id) ??
              _readBookMetadata(entry.document.id, openDocument),
        )
      : Future<ComicInfo?>.value();
  final paths = Future<List<BookFilePath>>.sync(
    () => loadFilePaths?.call() ?? knownPaths,
  );
  final edit = await showDialog<bool>(
    context: context,
    builder: (context) => CNDialog(
      title: const Text('文件详情'),
      maxWidth: 600,
      content: SizedBox(
        width: 552,
        height: math.min(460.0, MediaQuery.sizeOf(context).height * .61),
        child: FutureBuilder<ComicInfo?>(
          future: embedded,
          builder: (context, snapshot) => FutureBuilder<List<BookFilePath>>(
            future: paths,
            initialData: knownPaths,
            builder: (context, pathSnapshot) => _BookMetadataContent(
              entry: entry,
              covers: covers,
              info: snapshot.data,
              loading: snapshot.connectionState != ConnectionState.done,
              failed: snapshot.hasError,
              paths: pathSnapshot.data ?? knownPaths,
              pathsLoading:
                  pathSnapshot.connectionState != ConnectionState.done,
            ),
          ),
        ),
      ),
      actions: [
        if (onEditEditorial != null)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('编辑章节与资料…'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('完成'),
        ),
      ],
    ),
  );
  if (edit == true && context.mounted) onEditEditorial?.call();
}

class _BookMetadataContent extends StatelessWidget {
  const _BookMetadataContent({
    required this.entry,
    required this.covers,
    required this.info,
    required this.loading,
    required this.failed,
    required this.paths,
    required this.pathsLoading,
  });

  final LibraryEntry entry;
  final CoverCache? covers;
  final ComicInfo? info;
  final bool loading;
  final bool failed;
  final List<BookFilePath> paths;
  final bool pathsLoading;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final document = entry.document;
    final seriesTitle = entry.series.title;
    final volumeNumberHint = volumeNumber(entry);
    final number = volumeNumberHint ?? int.tryParse(info?.number ?? '');
    final volume = number == null ? null : ImportTitle.volumeLabel(number);
    final displayVolume = volumeDisplayName(entry, includeVolumeTitle: true);
    final filename = originalVolumeFilename(entry);
    final volumeTitle = displayVolume == volume || displayVolume == seriesTitle
        ? null
        : volumeNumberHint != null && displayVolume.startsWith('$volume · ')
        ? displayVolume.substring(volume!.length + 3)
        : _distinct(displayVolume, [seriesTitle, volume]);
    final edition = entry.editionIsManual
        ? fileEdition(entry)
        : _known(fileEdition(entry)) ?? _known(info?.edition);
    final author =
        _known(entry.series.author) ??
        _known(info?.writer) ??
        _known(info?.penciller);
    final original = _distinct(
      _known(entry.series.originalTitle) ?? info?.originalTitle,
      [seriesTitle, volumeTitle],
    );
    final summary = _known(info?.summary);
    final description = summary ?? _known(entry.series.description);
    final progress = entry.progress;
    final page = progress == null ? null : progress.pageIndex + 1;
    final pageCount = document.pageCount;
    final source = switch (entry.replica?.kind) {
      DocumentReplicaKind.remote => '网盘副本',
      DocumentReplicaKind.local || DocumentReplicaKind.managedLocal => '本机副本',
      null => null,
    };
    final fileTitle = _distinct(info?.title, [
      seriesTitle,
      volumeTitle,
      volume,
    ]);
    final knownTitles = [seriesTitle, volumeTitle, volume, fileTitle];

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BookIdentity(
            entry: entry,
            covers: covers,
            volumeTitle: volumeTitle,
            author: author,
            original: original,
            badges: [?volume, ?edition],
          ),
          _MetadataSection(
            title: '文件与路径',
            fields: [
              ('位置', source),
              ('格式', document.format.name.toUpperCase()),
              ('页数', pageCount > 0 ? '$pageCount 页' : null),
              ('文件大小', _fileSize(document.expectedRemoteSize)),
              (
                '目录',
                (info?.chapters.length ?? 0) > 0
                    ? '${info!.chapters.length} 章'
                    : null,
              ),
            ],
            footer: _BookPaths(paths: paths, loading: pathsLoading),
            wideFields: [
              ('卷册全名', entry.publication.fullTitle ?? filename),
              if (entry.publication.fullTitle != null) ('原始文件名', filename),
              ('文件书名', fileTitle),
              ('导入标题', _distinct(document.title, knownTitles)),
            ],
          ),
          if (loading || failed)
            Padding(
              padding: const EdgeInsets.only(top: CNSpace.md),
              child: Row(
                children: [
                  if (loading) ...[
                    const CupertinoActivityIndicator(radius: 7),
                    const SizedBox(width: CNSpace.xs),
                  ],
                  Flexible(
                    child: Text(
                      loading ? '正在读取书目信息…' : '无法读取文件的书目信息。',
                      style: CNTypography.bodySecondary.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          _MetadataSection(
            title: '出版与创作',
            fields: [
              ('出版社', info?.publisher),
              ('出版品牌', info?.imprint),
              (
                '出版日期',
                _date(entry.publication.releaseDate ?? info?.releaseDate),
              ),
              ('原版出版', _date(info?.originalReleaseDate)),
              ('绘者', _distinct(info?.penciller, [author])),
              ('译者', info?.translator),
              ('ISBN / EAN', info?.gtin),
              ('语言', info?.languageIso),
              (
                '原作语言',
                _distinct(info?.originalLanguageIso, [info?.languageIso]),
              ),
            ],
            wideFields: [('来源网址', info?.web)],
          ),
          if (description != null)
            _MetadataSection(
              title: summary != null ? '本卷简介' : '作品简介',
              body: description,
            ),
          _MetadataSection(
            title: '阅读与书库',
            fields: [
              ('阅读状态', entry.isRead ? '已读' : '未读'),
              (
                '上次位置',
                page == null
                    ? null
                    : pageCount > 0
                    ? '第 ${math.min(page, pageCount)} / $pageCount 页'
                    : '第 $page 页',
              ),
              ('最近阅读', _date(progress?.updatedAt.toLocal())),
              ('入库日期', _date(document.createdAt.toLocal())),
            ],
          ),
        ],
      ),
    );
  }
}

class _BookIdentity extends StatelessWidget {
  const _BookIdentity({
    required this.entry,
    required this.covers,
    required this.volumeTitle,
    required this.author,
    required this.original,
    required this.badges,
  });

  final LibraryEntry entry;
  final CoverCache? covers;
  final String? volumeTitle;
  final String? author;
  final String? original;
  final List<String> badges;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final secondary = CNTypography.bodySecondary.copyWith(
      color: palette.textSecondary,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 320;
        final coverWidth = math.min(
          compact ? 58.0 : 88.0,
          constraints.maxWidth * .32,
        );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: coverWidth,
              height: coverWidth / CNLayout.posterAspectRatio,
              child: ClipRRect(
                borderRadius: CNRadius.card,
                child: ComicCover(
                  document: entry.document,
                  title: entry.series.title,
                  cache: covers,
                  cachedOnly: true,
                  seriesCover: entry.publication.coverUri,
                  centerInFrame: true,
                ),
              ),
            ),
            SizedBox(width: compact ? CNSpace.sm : CNSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    entry.series.title,
                    style:
                        (compact ? CNTypography.title : CNTypography.titleLarge)
                            .copyWith(color: palette.textPrimary),
                  ),
                  for (final line in [?volumeTitle, ?original, ?author])
                    Padding(
                      padding: const EdgeInsets.only(top: CNSpace.xxs),
                      child: SelectableText(line, style: secondary),
                    ),
                  if (badges.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: CNSpace.xs),
                      child: Wrap(
                        spacing: CNSpace.xs,
                        runSpacing: CNSpace.xxs,
                        children: [
                          for (final badge in badges)
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.sidebar,
                                borderRadius: CNRadius.card,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: CNSpace.xs,
                                  vertical: CNSpace.xxs,
                                ),
                                child: Text(
                                  badge,
                                  style: CNTypography.label.copyWith(
                                    color: palette.textPrimary,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _MetadataSection extends StatelessWidget {
  const _MetadataSection({
    required this.title,
    this.fields = const [],
    this.wideFields = const [],
    this.body,
    this.footer,
  });

  final String title;
  final List<(String, String?)> fields;
  final List<(String, String?)> wideFields;
  final String? body;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final values = [
      for (final (label, value) in fields)
        if (_known(value) case final text?) (label, text),
    ];
    final wideValues = [
      for (final (label, value) in wideFields)
        if (_known(value) case final text?) (label, text),
    ];
    if (values.isEmpty &&
        wideValues.isEmpty &&
        body == null &&
        footer == null) {
      return const SizedBox.shrink();
    }
    final palette = CNPalette.of(context);
    final valueStyle = CNTypography.bodySecondary.copyWith(
      color: palette.textPrimary,
    );
    Widget field(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: CNTypography.label.copyWith(color: palette.textSecondary),
        ),
        const SizedBox(height: 2),
        SelectableText(value, style: valueStyle),
      ],
    );
    final grid = LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        final count = (constraints.maxWidth / (152 * scale)).floor().clamp(
          1,
          3,
        );
        final width = (constraints.maxWidth - CNSpace.md * (count - 1)) / count;
        return Wrap(
          spacing: CNSpace.md,
          runSpacing: CNSpace.sm,
          children: [
            for (final (label, value) in values)
              SizedBox(width: width, child: field(label, value)),
            for (final (label, value) in wideValues)
              SizedBox(width: constraints.maxWidth, child: field(label, value)),
          ],
        );
      },
    );
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: CNTypography.headline.copyWith(color: palette.textPrimary),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: CNSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(height: 1, color: palette.separator),
          const SizedBox(height: CNSpace.sm),
          heading,
          const SizedBox(height: CNSpace.sm),
          if (values.isNotEmpty || wideValues.isNotEmpty) grid,
          if (body != null) SelectableText(body!, style: valueStyle),
          ?footer,
        ],
      ),
    );
  }
}

class _BookPaths extends StatelessWidget {
  const _BookPaths({required this.paths, required this.loading});

  final List<BookFilePath> paths;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final path in paths)
          Padding(
            padding: const EdgeInsets.only(top: CNSpace.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        path.label,
                        style: CNTypography.label.copyWith(
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      SelectableText(
                        path.path,
                        style: CNTypography.bodySecondary.copyWith(
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '复制路径',
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: path.path)),
                  icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
                ),
              ],
            ),
          ),
        if (loading || paths.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: CNSpace.sm),
            child: Text(
              loading ? '正在读取文件路径…' : '暂无可用的文件路径',
              style: CNTypography.bodySecondary.copyWith(
                color: palette.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}

String? _known(String? value) {
  final text = value?.trim();
  return text == null || text.isEmpty ? null : text;
}

String? _distinct(String? value, List<String?> shown) {
  final text = _known(value);
  return text == null || shown.contains(text) ? null : text;
}

String? _date(DateTime? date) => date?.toIso8601String().split('T').first;

String? _fileSize(int? bytes) {
  if (bytes == null || bytes <= 0) return null;
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
  return '$bytes B';
}
