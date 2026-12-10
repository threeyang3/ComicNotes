import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:path/path.dart' as p;
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../platform/ipad_original_files.dart';
import '../covers/comic_cover.dart';
import '../covers/cover_cache.dart';
import '../folders/folder_settings_scope.dart';
import 'book_file_paths.dart';
import 'edition_tags.dart';
import 'import_title.dart';
import 'publication_names.dart';
import 'volume_display_name.dart';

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

VoidCallback? bookFileLocationsAction(
  BuildContext context,
  LibraryEntry entry, {
  Future<List<BookFilePath>> Function()? loadFilePaths,
}) {
  final known = knownBookFilePaths(entry);
  if (loadFilePaths == null && known.isEmpty) return null;
  return () {
    final paths = loadFilePaths == null
        ? Future<List<BookFilePath>>.value(known)
        : Future<List<BookFilePath>>.sync(loadFilePaths);
    showDialog<void>(
      context: context,
      builder: (dialogContext) => CNDialog(
        title: Text(tr('文件位置')),
        maxWidth: 540,
        content: SizedBox(
          width: 496,
          child: FutureBuilder<List<BookFilePath>>(
            future: paths,
            initialData: known,
            builder: (context, snapshot) => _BookPaths(
              paths: snapshot.data ?? known,
              loading: snapshot.connectionState != ConnectionState.done,
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(tr('完成')),
          ),
        ],
      ),
    );
  };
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
  final useNativeInspector = CNNativeForms.available;
  if (useNativeInspector && _nativeInspectorOpen) return;
  final knownPaths = knownBookFilePaths(entry);
  final readsEmbedded = _canReadEmbeddedMetadata(entry);
  final embedded = readsEmbedded
      ? Future<ComicInfo?>.sync(
          () =>
              loadMetadata?.call(entry.document.id) ??
              _readBookMetadata(entry.document.id, openDocument),
        )
      : Future<ComicInfo?>.value();
  final paths = loadFilePaths == null
      ? Future<List<BookFilePath>>.value(knownPaths)
      : Future<List<BookFilePath>>.sync(loadFilePaths);
  if (useNativeInspector) {
    final nativeResult = await _showNativeBookInspector(
      context,
      entry,
      embedded: readsEmbedded ? embedded : null,
      resolvedPaths: loadFilePaths == null ? null : paths,
      knownPaths: knownPaths,
      covers: covers,
      editable: onEditEditorial != null,
    );
    if (nativeResult != null || !context.mounted) {
      if (nativeResult == true && context.mounted) onEditEditorial?.call();
      return;
    }
  }
  final edit = await showDialog<bool>(
    context: context,
    builder: (context) => CNDialog(
      title: Text(tr('文件详情')),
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
            child: Text(tr('编辑章节与资料…')),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('完成')),
        ),
      ],
    ),
  );
  if (edit == true && context.mounted) onEditEditorial?.call();
}

const _inspectorChannel = MethodChannel('comicnotes/book-inspector');
int _nextInspectorId = 0;
bool _nativeInspectorOpen = false;

Future<bool?> _showNativeBookInspector(
  BuildContext context,
  LibraryEntry entry, {
  required Future<ComicInfo?>? embedded,
  required Future<List<BookFilePath>>? resolvedPaths,
  required List<BookFilePath> knownPaths,
  required CoverCache? covers,
  required bool editable,
}) async {
  final id = ++_nextInspectorId;
  var open = true;
  var metadataLoading = embedded != null;
  var metadataFailed = false;
  var pathsLoading = resolvedPaths != null;
  var paths = knownPaths;
  ComicInfo? info;
  final coverUri = entry.publication.coverUri;
  final coverPolicy = coverUri == null
      ? FolderSettingsScope.maybeOf(context)?.coverFor(entry.document.id).name
      : null;

  Map<String, Object?> snapshot() => {
    'id': id,
    'editable': editable,
    ..._BookDetails.from(entry, info).nativeSnapshot(
      paths: paths,
      pathsLoading: pathsLoading,
      metadataLoading: metadataLoading,
      metadataFailed: metadataFailed,
    ),
  };

  Future<bool> sendCover(String path, {String? crop}) async {
    if (!open) return false;
    try {
      return await _inspectorChannel.invokeMethod<bool>('cover', {
            'id': id,
            'path': path,
            'crop': ?crop,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> loadCover() async {
    if (coverUri?.scheme == 'file') {
      String? path;
      try {
        path = File.fromUri(coverUri!).path;
      } on UnsupportedError {
        // Some imported cover URIs cannot be represented as local paths.
      } on ArgumentError {
        // An invalid saved URI can still fall back to the cached cover.
      }
      if (path != null && await sendCover(path)) return;
    }
    if (!open) return;
    final file = await covers?.load(entry.document, cachedOnly: true);
    if (file != null) await sendCover(file.path, crop: coverPolicy);
  }

  Future<void> update() async {
    if (!open) return;
    try {
      await _inspectorChannel.invokeMethod<void>('update', snapshot());
    } on MissingPluginException {
      // Older or test hosts use the Flutter inspector below.
    }
  }

  _nativeInspectorOpen = true;
  try {
    return await CNModalActivity.during(() async {
      final result = _inspectorChannel.invokeMethod<bool>('show', {
        ...snapshot(),
        if (entry.document.needsPreparation)
          'preparation': entry.document.preparationError == null
              ? tr('正在准备')
              : tr('解析失败'),
      });
      unawaited(
        embedded?.then<void>(
          (value) {
            info = value;
            metadataLoading = false;
            return update();
          },
          onError: (Object _, StackTrace _) {
            metadataLoading = false;
            metadataFailed = true;
            return update();
          },
        ),
      );
      unawaited(
        resolvedPaths?.then<void>(
          (value) {
            paths = value;
            pathsLoading = false;
            return update();
          },
          onError: (Object _, StackTrace _) {
            pathsLoading = false;
            return update();
          },
        ),
      );
      unawaited(loadCover());
      return await result ?? false;
    });
  } on MissingPluginException {
    return null;
  } finally {
    open = false;
    _nativeInspectorOpen = false;
  }
}

String get _metadataLoadingText => tr('正在读取书目信息…');
String get _metadataFailedText => tr('无法读取文件的书目信息。');
String get _pathsLoadingText => tr('正在读取文件路径…');
String get _pathsEmptyText => tr('暂无可用的文件路径');

class _DetailSection {
  const _DetailSection(
    this.title, {
    this.fields = const [],
    this.wideFields = const [],
    this.body,
  });

  final String title;
  final List<(String, String?)> fields;
  final List<(String, String?)> wideFields;
  final String? body;

  List<(String, String)> get values => _knownFields(fields);
  List<(String, String)> get wideValues => _knownFields(wideFields);

  static List<(String, String)> _knownFields(List<(String, String?)> fields) =>
      [
        for (final (label, value) in fields)
          if (_known(value) case final text?) (label, text),
      ];

  Map<String, Object?> toNative({
    List<BookFilePath> paths = const [],
    List<Map<String, Object?>> statuses = const [],
  }) => {
    'title': title,
    'fields': [
      for (final (label, value) in [...values, ...wideValues])
        {'label': label, 'value': value},
      for (final path in paths)
        {'label': path.label, 'value': path.path, 'copy': true},
    ],
    'body': ?body,
    'statuses': statuses,
  };
}

class _BookDetails {
  const _BookDetails({
    required this.title,
    required this.volumeTitle,
    required this.author,
    required this.original,
    required this.badges,
    required this.editionTags,
    required this.file,
    required this.otherSections,
  });

  final String title;
  final String? volumeTitle;
  final String? author;
  final String? original;
  final List<String> badges;
  final List<String> editionTags;
  final _DetailSection file;
  final List<_DetailSection> otherSections;

  Map<String, Object?> nativeSnapshot({
    required List<BookFilePath> paths,
    required bool pathsLoading,
    required bool metadataLoading,
    required bool metadataFailed,
  }) => {
    'title': title,
    'subtitles': [?volumeTitle, ?original, ?author],
    'badges': badges,
    'editionTags': editionTags.map(nativeEditionTag).toList(growable: false),
    'sections': [
      file.toNative(
        paths: paths,
        statuses: [
          if (pathsLoading || paths.isEmpty)
            {
              'text': pathsLoading ? _pathsLoadingText : _pathsEmptyText,
              'loading': pathsLoading,
            },
          if (metadataLoading || metadataFailed)
            {
              'text': metadataLoading
                  ? _metadataLoadingText
                  : _metadataFailedText,
              'loading': metadataLoading,
            },
        ],
      ),
      for (final section in otherSections)
        if (section.values.isNotEmpty ||
            section.wideValues.isNotEmpty ||
            section.body != null)
          section.toNative(),
    ],
  };

  factory _BookDetails.from(LibraryEntry entry, ComicInfo? info) {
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
    final reflowable = document.isReflowableEpub;
    final unit = reflowable ? tr('节') : tr('页');
    final source = switch (entry.replica?.kind) {
      DocumentReplicaKind.remote => tr('网盘副本'),
      DocumentReplicaKind.local
          when IPadOriginalFiles.isReference(entry.replica!.location) =>
        tr('原文件 · 直接读取'),
      DocumentReplicaKind.local ||
      DocumentReplicaKind.managedLocal => tr('本机副本'),
      null => null,
    };
    final fileTitle = _distinct(info?.title, [
      seriesTitle,
      volumeTitle,
      volume,
    ]);
    final knownTitles = [seriesTitle, volumeTitle, volume, fileTitle];
    final editionTags = editionLabelsForEntry(
      entry,
      publisher: _known(info?.publisher),
      fallbackEdition: _known(info?.edition),
      translator: _known(info?.translator),
    );

    return _BookDetails(
      title: seriesTitle,
      volumeTitle: volumeTitle,
      author: author,
      original: original,
      badges: [?volume],
      editionTags: editionTags,
      file: _DetailSection(
        tr('文件与路径'),
        fields: [
          (tr('位置'), source),
          (tr('格式'), document.format.name.toUpperCase()),
          (
            reflowable ? tr('内容节数') : tr('页数'),
            pageCount > 0 ? '$pageCount $unit' : null,
          ),
          (tr('文件大小'), _fileSize(document.expectedRemoteSize)),
          (
            tr('目录'),
            (info?.chapters.length ?? 0) > 0
                ? trf('{count} 章', {'count': info!.chapters.length})
                : null,
          ),
        ],
        wideFields: [
          (tr('卷册全名'), entry.publication.fullTitle ?? filename),
          if (entry.publication.fullTitle != null) (tr('原始文件名'), filename),
          (tr('文件书名'), fileTitle),
          (tr('导入标题'), _distinct(document.title, knownTitles)),
        ],
      ),
      otherSections: [
        _DetailSection(
          tr('出版与创作'),
          fields: [
            (tr('出版社'), info?.publisher ?? entry.editionPublisher),
            (tr('出版品牌'), info?.imprint),
            (
              tr('出版日期'),
              _date(entry.publication.releaseDate ?? info?.releaseDate),
            ),
            (tr('原版出版'), _date(info?.originalReleaseDate)),
            (tr('绘者'), _distinct(info?.penciller, [author])),
            if (editionTags.contains('民间')) // l10n-ignore
              (tr('译者'), info?.translator),
            ('ISBN / EAN', info?.gtin),
            (tr('语言'), info?.languageIso),
            (
              tr('原作语言'),
              _distinct(info?.originalLanguageIso, [info?.languageIso]),
            ),
          ],
          wideFields: [(tr('来源网址'), info?.web)],
        ),
        if (description != null)
          _DetailSection(
            summary != null ? tr('本卷简介') : tr('作品简介'),
            body: description,
          ),
        _DetailSection(
          tr('阅读与书库'),
          fields: [
            (tr('阅读状态'), entry.isRead ? tr('已读') : tr('未读')),
            (
              tr('上次位置'),
              page == null
                  ? null
                  : pageCount > 0
                  ? trf('第 {page} / {total} {unit}', {
                      'page': math.min(page, pageCount),
                      'total': pageCount,
                      'unit': unit,
                    })
                  : trf('第 {page} {unit}', {'page': page, 'unit': unit}),
            ),
            (tr('最近阅读'), _date(progress?.updatedAt.toLocal())),
            (tr('入库日期'), _date(document.createdAt.toLocal())),
          ],
        ),
      ],
    );
  }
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
    final details = _BookDetails.from(entry, info);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _BookIdentity(
            entry: entry,
            covers: covers,
            volumeTitle: details.volumeTitle,
            author: details.author,
            original: details.original,
            badges: details.badges,
            editionTags: details.editionTags,
          ),
          _MetadataSection(
            section: details.file,
            footer: _BookPaths(paths: paths, loading: pathsLoading),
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
                      loading ? _metadataLoadingText : _metadataFailedText,
                      style: CNTypography.bodySecondary.copyWith(
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          for (final section in details.otherSections)
            _MetadataSection(section: section),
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
    required this.editionTags,
  });

  final LibraryEntry entry;
  final CoverCache? covers;
  final String? volumeTitle;
  final String? author;
  final String? original;
  final List<String> badges;
  final List<String> editionTags;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final secondary = CNTypography.bodySecondary.copyWith(
      color: palette.textSecondary,
    );
    final volumeStyle = CNTypography.headline.copyWith(
      color: palette.textPrimary,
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
                  if (volumeTitle case final title?)
                    Padding(
                      padding: const EdgeInsets.only(top: CNSpace.xxs),
                      child: SelectableText(title, style: volumeStyle),
                    ),
                  for (final line in [?original, ?author])
                    Padding(
                      padding: const EdgeInsets.only(top: CNSpace.xxs),
                      child: SelectableText(line, style: secondary),
                    ),
                  if (badges.isNotEmpty || editionTags.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: CNSpace.xs),
                      child: Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final badge in badges)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: CNSpace.xxs,
                              ),
                              child: Text(
                                badge,
                                style: CNTypography.label.copyWith(
                                  color: palette.textSecondary,
                                ),
                              ),
                            ),
                          for (final label in editionTags)
                            EditionTag(label: label),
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
  const _MetadataSection({required this.section, this.footer});

  final _DetailSection section;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final fields = [...section.values, ...section.wideValues];
    final body = section.body;
    if (fields.isEmpty && body == null && footer == null) {
      return const SizedBox.shrink();
    }
    final palette = CNPalette.of(context);
    final labelStyle = CNTypography.bodySecondary.copyWith(
      color: palette.textSecondary,
    );
    final valueStyle = CNTypography.body.copyWith(color: palette.textPrimary);
    final separator = Divider(
      height: 1,
      thickness: .6,
      color: palette.separator,
    );
    final rows = LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final aligned = constraints.maxWidth >= 300 * math.max(1.0, scale);
        final labelWidth = math.min(132 * scale, constraints.maxWidth * .34);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, (label, value)) in fields.indexed) ...[
              if (index > 0) separator,
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: aligned
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: CNSpace.md,
                        children: [
                          SizedBox(
                            width: labelWidth,
                            child: Text(label, style: labelStyle),
                          ),
                          Expanded(
                            child: SelectableText(value, style: valueStyle),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(label, style: labelStyle),
                          SelectableText(value, style: valueStyle),
                        ],
                      ),
              ),
            ],
          ],
        );
      },
    );
    final heading = Semantics(
      header: true,
      child: Text(
        section.title,
        style: CNTypography.headline.copyWith(color: palette.textPrimary),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: CNSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          separator,
          const SizedBox(height: CNSpace.sm),
          heading,
          if (fields.isNotEmpty) ...[const SizedBox(height: CNSpace.xxs), rows],
          if (body != null)
            Padding(
              padding: const EdgeInsets.only(top: CNSpace.xs),
              child: SelectableText(body, style: valueStyle),
            ),
          if (fields.isNotEmpty && footer != null) separator,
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
    final actionStyle = CNTheme.usesTouchLayout(context)
        ? IconButton.styleFrom(
            foregroundColor: palette.textSecondary,
            minimumSize: const Size.square(44),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.standard,
          )
        : CNCompactWindowToolbar.buttonStyle(context);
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
                if (Theme.of(context).platform == TargetPlatform.windows &&
                    path.isLocal &&
                    p.isAbsolute(path.path))
                  IconButton(
                    tooltip: tr('在文件资源管理器中打开位置'),
                    style: actionStyle,
                    icon: const Icon(CupertinoIcons.folder_open, size: 17),
                    onPressed: () async {
                      final opened =
                          await const MethodChannel(
                            'comicnotes/platform',
                          ).invokeMethod<bool>('revealInExplorer', {
                            'path': path.path,
                          });
                      if (opened == true || !context.mounted) return;
                      cnShowNotice(
                        context,
                        CNNotice(title: tr('文件已移动，或 Windows 无法打开此位置。')),
                      );
                    },
                  ),
                IconButton(
                  tooltip: tr('复制路径'),
                  style: actionStyle,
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
              loading ? _pathsLoadingText : _pathsEmptyText,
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
