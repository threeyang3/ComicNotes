import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:path/path.dart' as p;

import '../documents/local_document_factory.dart';
import '../library/edition_tags.dart'
    show
        buildEditionLabels,
        editionWithDirectoryHints,
        editionWithSourceTranslation;
import '../library/import_title.dart';
import 'mangatag_export.dart';

class MetadataSuggestion {
  const MetadataSuggestion(
    this.field,
    this.value,
    this.source, {
    this.url,
    this.evidence,
  });
  final EditorialField field;
  final String value, source;
  final String? url, evidence;
}

/// A session pins the existing content fingerprint, but not a fresh document ID.
/// Saving does not rewrite files; exporting never changes catalog ownership.
class EditorialSession {
  EditorialSession({
    required this.catalog,
    required this.document,
    required this.native,
    required this.localPath,
    this.readable = true,
    this.actorNamespace = '',
    this.suggestions = const [],
  }) {
    final entry = catalog.browseDocument(document.id);
    if (entry?.document.format == DocumentFormat.remotePages ||
        document.documentPages.any((page) => !page.locator.isArchive)) {
      // Archive chapter/sidecar exporters require physical entry metadata.
      // Reject at the common session boundary, including batch and Agent paths.
      throw StateError(tr('在线按页漫画暂不支持原文件整理和外挂资料。请在在线书库修改本机备注资料。'));
    }
    if (entry == null ||
        entry.document.fingerprint != document.fingerprint ||
        entry.document.pageCount != document.pageCount) {
      throw StateError(tr('打开的文件与书库版本不一致，未进入编辑。'));
    }
    initialEntry = entry;
    if (readable && !document.hasDeferredComicInfo) {
      catalog.saveChapterCache(
        document.id,
        DocumentChapterCacheEntry(
          sourceVersion: '',
          fingerprint: document.fingerprint,
          pageCount: document.pageCount,
          chapters:
              (document.embeddedComicInfo?.chapters ?? const <ComicChapter>[])
                  .map((c) => (title: c.title, pageIndex: c.pageIndex)),
        ),
      );
    }
    state = catalog.editorialState(document.id);
    expectedLibraryFields = catalog.libraryEditorialFields(document.id);
    final saved = catalog.editorialContent(document.id);
    final initial = saved ?? EditorialContent();
    history = EditorialHistory(
      initial.copyWith(
        chapters: initial.overridesChapters || !canAnchorPages
            ? initial.chapters
            : nativeChapters(document),
        metadata: {
          ...initial.metadata,
          for (final field in initial.metadata.keys)
            if (field.hasLibraryField) field: expectedLibraryFields[field],
        },
      ),
    );
    _initial = jsonEncode(history.current.toJson());
  }
  final SqliteLibraryCatalog catalog;
  final ComicDocument document;
  final NativeEditorial native;
  final String? localPath;
  final String actorNamespace;
  final bool readable;
  final List<MetadataSuggestion> suggestions;
  late final LibraryEntry initialEntry;
  late EditorialState state;
  late EditorialHistory history;
  late Map<EditorialField, String?> expectedLibraryFields;
  late String _initial;
  bool get dirty => jsonEncode(history.current.toJson()) != _initial;
  DocumentId get id => document.id;
  LibraryEntry get entry =>
      catalog.browseDocument(id) ?? (throw StateError(tr('书库记录已移除。')));
  bool get isReflowableEpub =>
      initialEntry.document.isReflowableEpub ||
      document.epubPublication != null;
  bool get canReadImages => readable && !isReflowableEpub;
  bool get canAnchorPages =>
      !isReflowableEpub && document.documentPages.length == document.pageCount;
  bool get documentIsCurrent {
    final current = catalog.summaryForDocument(id)?.document;
    return current?.fingerprint == document.fingerprint &&
        current?.pageCount == document.pageCount;
  }

  Map<EditorialField, String?> get displayedFields => {
    ...documentEditorialFields(document),
    ...expectedLibraryFields,
    ...history.current.metadata,
  };

  Future<List<ComicChapter>> readEmbeddedEpubChapters() async {
    if (entry.document.format != DocumentFormat.epub) return const [];
    if (isReflowableEpub) {
      return document.embeddedComicInfo?.chapters ?? const [];
    }
    if (document case final EpubComicDocument epub) return epub.nativeChapters;
    // OpenDocumentUseCase may wrap the document with an external sidecar.
    final path = localPath;
    if (path == null) return const [];
    final epub = await EpubComicDocument.openSource(
      await LocalFileDataSource.open(path),
      id: id,
      expectedFingerprint: document.fingerprint,
    );
    try {
      return epub.nativeChapters;
    } finally {
      await epub.close();
    }
  }

  static List<EditorialChapter> nativeChapters(ComicDocument document) {
    final info = document.embeddedComicInfo;
    if (info == null ||
        info.chapters.isEmpty ||
        document.documentPages.length != document.pageCount) {
      return const [];
    }
    final fromSidecar = info.mangaTag?['chapters'] is List;
    return [
      for (final (index, chapter) in info.chapters.indexed)
        if (chapter.pageIndex >= 0 && chapter.pageIndex < document.pageCount)
          EditorialChapter(
            parentId: chapter.parentId,
            number: chapter.number,
            fragment: chapter.fragment,
            id:
                chapter.id ??
                'native-${sha256.convert(utf8.encode('${document.fingerprint}|$index|${chapter.pageIndex}|${chapter.title}'))}',
            title: chapter.title,
            pageIndex: chapter.pageIndex,
            pageId: document.pageAt(chapter.pageIndex).id.value,
            resource: document.pageAt(chapter.pageIndex).sourceName,
            source: fromSidecar ? 'sidecar' : 'native',
            evidence: tr('文件或兼容侧车中的章节目录'),
          ),
    ];
  }

  void replaceChapters(Iterable<EditorialChapter> chapters) {
    _requirePageChapters();
    history.push(
      history.current.copyWith(overridesChapters: true, chapters: chapters),
    );
  }

  void setField(EditorialField field, String? value) => history.push(
    history.current.copyWith(
      metadata: {
        ...history.current.metadata,
        field: normalizeEditorialValue(field, value),
      },
      provenance: {
        ...history.current.provenance,
        field: '用户手动编辑', // l10n-ignore
      },
    ),
  );
  void useFileChapters() {
    _requirePageChapters();
    history.push(
      history.current.copyWith(
        overridesChapters: false,
        chapters: nativeChapters(document),
      ),
    );
  }

  void _requirePageChapters() {
    if (isReflowableEpub) {
      throw StateError(tr('文字 EPUB 的目录按正文位置定位，暂不支持按漫画页码修改章节。'));
    }
  }

  void saveDraft() => catalog.saveEditorialDraft(
    id,
    history.current,
    fingerprint: document.fingerprint,
    baseRevision: state.revision,
  );

  bool restoreDraft({bool acceptStaleBase = false}) {
    final draft = catalog.editorialDraft(id);
    if (draft == null) return false;
    if (draft.baseRevision != state.revision && !acceptStaleBase) {
      throw StateError(tr('草稿基于较早修订，请先比较差异并明确确认。'));
    }
    history.push(draft.content);
    return true;
  }

  Future<void> save({
    bool resolveConflicts = false,
    EditorialContent? proposedContent,
  }) async {
    final content = proposedContent ?? history.current;
    final revision = state.revision;
    final libraryFields = expectedLibraryFields;
    if (content.overridesChapters || content.chapters.isNotEmpty) {
      _requirePageChapters();
    }
    // Obtaining a device actor may await a platform call: recheck the document
    // and optimistic revision inside the transaction after that await.
    final actor = await native.installationId(namespace: actorNamespace);
    final current = entry;
    if (current.document.fingerprint != document.fingerprint ||
        current.document.pageCount != document.pageCount) {
      throw StateError(tr('保存期间文件版本变化；没有把旧章节绑定到新页面。'));
    }
    if (proposedContent != null &&
        !mapEquals(catalog.libraryEditorialFields(id), libraryFields)) {
      throw StateError(tr('系列或卷册资料已变化，请重新载入后比较。'));
    }
    final changes = <EditorialField, String?>{
      for (final item in content.metadata.entries)
        if (item.key.hasLibraryField &&
            (item.key != EditorialField.edition ||
                item.value != libraryFields[item.key] ||
                content.provenance[item.key] == '用户手动编辑')) // l10n-ignore
          item.key: item.value,
    };
    state = catalog.saveEditorial(
      id,
      content,
      actor: actor,
      expectedRevision: revision,
      libraryChanges: changes,
      expectedLibraryFields: libraryFields,
      resolveConflicts: resolveConflicts,
    );
    history.push(state.heads.single.content);
    expectedLibraryFields = catalog.libraryEditorialFields(id);
    _initial = jsonEncode(history.current.toJson());
  }

  /// Full-fidelity exchange remains independent from MangaTag's simple v1 view.
  String exportJSON() => const JsonEncoder.withIndent('  ').convert({
    'version': 1,
    'application': 'manjian',
    'kind': 'editorial-review',
    'documentId': id.value,
    'format': entry.document.format.name,
    'fingerprint': document.fingerprint,
    'pageCount': document.pageCount,
    'baseRevision': state.revision,
    'content': history.current.toJson(),
    'displayedMetadata': {
      for (final field in displayedFields.entries) field.key.name: field.value,
    },
    'conflicts': state.hasConflicts
        ? state.heads.map((h) => h.toJson()).toList()
        : [],
    'unmatchedContentRevisions': catalog
        .unmatchedEditorialStates(id)
        .map((s) => s.toJson())
        .toList(),
  });

  /// Imported proposals are drafts, never trusted causal revisions or DB writes.
  ({String revision, EditorialContent content}) reviewProposal(String text) {
    if (utf8.encode(text).length > 8 * 1024 * 1024) {
      throw FormatException(tr('JSON 提案超过 8 MiB。'));
    }
    final raw = jsonDecode(text);
    if (raw is! Map<String, dynamic> ||
        raw['version'] != 1 ||
        raw['kind'] != 'editorial-review' ||
        raw['documentId'] != id.value ||
        raw['format'] != entry.document.format.name ||
        raw['fingerprint'] != document.fingerprint ||
        raw['pageCount'] != document.pageCount ||
        raw['baseRevision'] is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(raw['baseRevision'] as String)) {
      throw FormatException(tr('提案不属于当前文档与内容版本，未按标题自动关联。'));
    }
    final content = EditorialContent.fromJson(raw['content']);
    if (isReflowableEpub &&
        (content.overridesChapters || content.chapters.isNotEmpty)) {
      throw FormatException(tr('文字 EPUB 不接受按漫画页码定位的章节提案。'));
    }
    for (final chapter in content.chapters) {
      if (resolveEditorialPage(chapter, document.documentPages) == null) {
        throw FormatException(tr('提案有不能核实的页面锚点。请先修正，不会自动跳转到其他页。'));
      }
    }
    return (revision: raw['baseRevision'] as String, content: content);
  }

  void loadProposal(String text, {bool acceptStaleBase = false}) {
    final proposal = reviewProposal(text);
    if (proposal.revision != state.revision && !acceptStaleBase) {
      throw StateError(tr('整理提案基于较早修订，请先比较差异并明确确认。'));
    }
    history.push(proposal.content);
  }

  /// MangaTag v1 describes a file and its chapter tree. Catalog revisions
  /// and conflict resolution still belong to the complete editorial JSON.
  /// An exact file hash is mandatory before emitting a .mangatag.json sidecar.
  Future<String> mangaTagJSON({bool Function()? isCurrent}) async {
    final path = localPath;
    if (path == null) {
      throw StateError(tr('兼容侧车需要可校验的本地副本；远端书目可导出完整章节 JSON。'));
    }
    return _mangaTagAt(path, isCurrent);
  }

  Future<String> _mangaTagAt(String path, bool Function()? isCurrent) async {
    _ensureExportActive(isCurrent);
    final snapshot = _exportSnapshot();
    if (!await File(path).exists()) {
      throw StateError(tr('找不到可校验的本地文件，请检查原文件位置或读取权限。'));
    }
    if (document.fingerprint.startsWith('pdf-range-v1:')) {
      throw StateError(tr('此 PDF 目前只有抽样内容指纹；兼容侧车需要完整内容核验。请先导出库内 JSON。'));
    }
    final before = await File(path).stat();
    final verified = await const LocalDocumentFactory().open(
      document: entry.document,
      source: await LocalFileDataSource.open(path),
      pageMap: document.documentPages,
    );
    try {
      if (verified.fingerprint != document.fingerprint ||
          verified.pageCount != document.pageCount) {
        throw StateError(tr('本地副本与当前内容版本不一致，未导出错误绑定的侧车。'));
      }
    } finally {
      await verified.close();
    }
    final digest = Platform.isAndroid || Platform.isLinux
        ? (await sha256
                  .bind(
                    File(path).openRead().map((bytes) {
                      _ensureExportActive(isCurrent);
                      return bytes;
                    }),
                  )
                  .first)
              .toString()
        : await native.fileDigest(path);
    final after = await File(path).stat();
    if (before.size != after.size ||
        before.modified != after.modified ||
        before.changed != after.changed) {
      throw StateError(tr('计算摘要期间文件发生变化。'));
    }
    _checkExportSnapshot(snapshot);
    _ensureExportActive(isCurrent);
    return _encodeMangaTag(snapshot.content, digest);
  }

  /// Writes a new companion to the exact original path. A managed copy's
  /// original import location is preferred when it is still recorded.
  Future<String> writeMangaTagBesideOriginal({
    bool Function()? isCurrent,
  }) async {
    final copy = localPath;
    if (copy == null || !p.isAbsolute(copy) || !readable) {
      throw StateError(tr('当前没有可以写入侧车的本地文件位置。'));
    }
    final origin =
        initialEntry.replica?.kind == DocumentReplicaKind.managedLocal
        ? localMangaTagCompanionBases(
            copy,
            format: initialEntry.document.format.name,
            origins: initialEntry.originLocations,
          ).skip(1).firstOrNull
        : null;
    final path = origin ?? copy;
    final destination = File('$path$mangaTagSidecarSuffix');
    if (await FileSystemEntity.type(destination.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw StateError(tr('原文件旁已有同名侧车。可使用“导出兼容侧车”另存。'));
    }

    final snapshot = _exportSnapshot();
    final before = await File(path).stat();
    final text = await _mangaTagAt(path, isCurrent);
    final directory = await Directory(p.dirname(path)).createTemp('.mangatag-');
    try {
      final pending = await File(
        p.join(directory.path, 'sidecar.json'),
      ).writeAsString(text, flush: true);
      final after = await File(path).stat();
      _ensureExportActive(isCurrent);
      if (before.size != after.size ||
          before.modified != after.modified ||
          before.changed != after.changed) {
        throw StateError(tr('原文件在校验后变化，未写入侧车。'));
      }
      // Exclusive reservation prevents replacing a sidecar independently
      // written by another window while the original was being verified.
      await destination.create(exclusive: true);
      try {
        _checkExportSnapshot(snapshot);
        _ensureExportActive(isCurrent);
        return (await pending.rename(destination.path)).path;
      } catch (_) {
        await destination.delete();
        rethrow;
      }
    } finally {
      await directory.delete(recursive: true);
    }
  }

  String _encodeMangaTag(
    EditorialContent content,
    String digest, {
    List<EpubChapterAnchor>? epubAnchors,
  }) {
    return encodeMangaTag(
      document: document,
      format: entry.document.format.name,
      digest: digest,
      content: content,
      displayed: displayedFields,
      chapters: _resolvedChapters(content),
      anchors: epubAnchors,
    );
  }

  Map<String, String?> nativeFields(EditorialContent content) {
    switch (entry.document.format) {
      case DocumentFormat.pdf:
        return {
          for (final item in content.metadata.entries)
            if (pdfFields.containsKey(item.key))
              pdfFields[item.key]!: item.value,
        };
      case DocumentFormat.epub:
        return {
          for (final item in content.metadata.entries)
            if (epubMetadataFields.contains(item.key.name))
              item.key.name: item.value,
          if (content.metadata[EditorialField.number] != null &&
              !content.metadata.containsKey(EditorialField.seriesTitle) &&
              displayedFields[EditorialField.seriesTitle] != null)
            'seriesTitle': displayedFields[EditorialField.seriesTitle],
        };
      case DocumentFormat.cbz:
        return comicInfoWriteFields(content.metadata);
      default:
        return const {};
    }
  }

  bool writesNativeField(EditorialField key) => switch (entry.document.format) {
    DocumentFormat.pdf => pdfFields.containsKey(key),
    DocumentFormat.epub => epubMetadataFields.contains(key.name),
    DocumentFormat.cbz => comicInfoWriteFields({key: null}).isNotEmpty,
    _ => false,
  };

  static const pdfFields = {
    EditorialField.title: 'title',
    EditorialField.writer: 'author',
    EditorialField.publisher: 'publisher',
    EditorialField.summary: 'description',
    EditorialField.language: 'language',
    EditorialField.tags: 'tags',
  };

  /// A reflowable book has no stable display page numbers. Bind a temporary
  /// export outline to its OPF spine only. Never install it in reading history.
  EditorialContent textCopyContent(List<ComicChapter> outline) {
    final publication = document.epubPublication;
    if (publication == null ||
        entry.document.format != DocumentFormat.epub ||
        outline.isEmpty ||
        outline.any(
          (c) => c.pageIndex < 0 || c.pageIndex >= publication.spine.length,
        )) {
      throw FormatException(tr('EPUB 导出需要有效且已核对的章节。'));
    }
    return history.current.copyWith(
      overridesChapters: true,
      chapters: [
        for (final (i, c) in outline.indexed)
          EditorialChapter(
            id: c.id ?? 'section-$i',
            parentId: c.parentId,
            title: c.title.trim(),
            number: c.number,
            pageIndex: c.pageIndex,
            pageId: document.pageAt(c.pageIndex).id.value,
            resource: publication.spine[c.pageIndex].path,
            fragment: c.fragment,
          ),
      ],
    );
  }

  /// The companion describes the exported bytes, not the original file.
  Future<String> publishCopyPair(
    String directory, {
    String? name,
    List<ComicChapter>? textOutline,
    bool Function()? isCurrent,
  }) async {
    final snapshot = _exportSnapshot();
    final format = entry.document.format;
    if (isReflowableEpub && snapshot.content.overridesChapters) {
      _requirePageChapters();
    }
    final content = textOutline == null
        ? snapshot.content
        : textCopyContent(textOutline);
    final epub = format == DocumentFormat.epub
        ? await _stageEpubCopy(content, isCurrent: isCurrent)
        : null;
    final staged =
        epub?.copy ??
        (format == DocumentFormat.pdf
            ? await _stagePdfCopy(snapshot.content, isCurrent: isCurrent)
            : await stageCopy(isCurrent: isCurrent));
    try {
      final digest = await native.fileDigest(staged.path);
      _checkExportSnapshot(snapshot);
      _ensureExportActive(isCurrent);
      final publish = switch (format) {
        DocumentFormat.pdf => native.publishPDFPair,
        DocumentFormat.epub => native.publishEPUBPair,
        _ => native.publishCBZPair,
      };
      return await publish(
        staged,
        directory: directory,
        name: name ?? suggestedFileName,
        sidecar: _encodeMangaTag(content, digest, epubAnchors: epub?.anchors),
      );
    } finally {
      await native.discard(staged);
    }
  }

  Future<StagedComicCopy> _stagePdfCopy(
    EditorialContent content, {
    bool Function()? isCurrent,
  }) async {
    _ensureExportActive(isCurrent);
    final path = localPath;
    final fields = nativeFields(content);
    if (!readable ||
        path == null ||
        (!content.overridesChapters && fields.isEmpty)) {
      throw StateError(tr('导出需要本机文件和已核对的目录或可写资料。'));
    }
    final chapters = _resolvedChapters(content);
    const prefix = 'pdf-sha256:';
    final fingerprint = document.fingerprint;
    String digest;
    if (fingerprint.startsWith(prefix)) {
      digest = fingerprint.substring(prefix.length);
    } else {
      final before = await File(path).stat();
      final verified = await const LocalDocumentFactory().open(
        document: entry.document,
        source: await LocalFileDataSource.open(path),
        pageMap: document.documentPages,
      );
      try {
        if (verified.fingerprint != fingerprint ||
            verified.pageCount != document.pageCount) {
          throw StateError(tr('下载副本与已审核的 PDF 版本不一致。'));
        }
      } finally {
        await verified.close();
      }
      digest = await native.fileDigest(path);
      final after = await File(path).stat();
      if (before.size != after.size ||
          before.modified != after.modified ||
          before.changed != after.changed) {
        throw StateError(tr('PDF 在核验期间变化，未导出。'));
      }
    }
    _ensureExportActive(isCurrent);
    return native.stagePDF(
      source: path,
      sha256: digest,
      pageCount: document.pageCount,
      fields: fields,
      chapters: !content.overridesChapters
          ? null
          : [
              for (final chapter in chapters)
                {
                  'id': chapter.id,
                  'parent': ?chapter.parentId,
                  'title': chapter.displayTitle,
                  'page': chapter.pageIndex,
                },
            ],
    );
  }

  Future<({StagedComicCopy copy, List<EpubChapterAnchor> anchors})>
  _stageEpubCopy(EditorialContent content, {bool Function()? isCurrent}) async {
    _ensureExportActive(isCurrent);
    final path = localPath;
    final fields = nativeFields(content);
    if (!readable ||
        path == null ||
        (!content.overridesChapters && fields.isEmpty)) {
      throw StateError(tr('导出需要本机文件和已核对的目录或可写资料。'));
    }
    final chapters = !content.overridesChapters
        ? null
        : [
            for (final c in _resolvedChapters(content))
              ComicChapter(
                id: c.id,
                parentId: c.parentId,
                title: c.displayTitle,
                pageIndex: c.pageIndex,
                fragment: c.fragment,
              ),
          ];
    final before = await File(path).stat();
    final original = await EpubDocument.openSource(
      await LocalFileDataSource.open(path),
      id: id,
      pageMap: document.documentPages,
      expectedFingerprint: document.fingerprint,
    );
    try {
      final plan = switch (original) {
        EpubTextDocument() => await original.planNavigation(
          chapters,
          metadata: fields,
        ),
        EpubComicDocument() => await original.planNavigation(
          chapters,
          metadata: fields,
        ),
        _ => throw StateError(tr('无法核对 EPUB 格式。')),
      };
      final digest = await native.fileDigest(path);
      final after = await File(path).stat();
      if (before.size != after.size ||
          before.modified != after.modified ||
          before.changed != after.changed) {
        throw StateError(tr('EPUB 在核验期间变化，未导出。'));
      }
      _ensureExportActive(isCurrent);
      final staged = await native.stageEPUB(
        source: path,
        sha256: digest,
        updates: plan.updates,
      );
      try {
        final exported = await EpubDocument.openSource(
          await LocalFileDataSource.open(staged.path),
          id: id,
          pageMap: document.documentPages,
          expectedFingerprint: isReflowableEpub ? null : document.fingerprint,
        );
        try {
          final matches = switch ((original, exported)) {
            (final EpubTextDocument text, final EpubTextDocument copy) =>
              await text.matchesNavigationCopy(
                copy,
                chapters,
                metadata: fields,
                anchors: plan.anchors,
              ),
            (EpubComicDocument(), final EpubComicDocument copy) =>
              copy.pageCount == document.pageCount &&
                  copy.hasMatchingNativeNavigation(
                    chapters,
                    metadata: fields,
                    anchors: plan.anchors,
                  ),
            _ => false,
          };
          if (!matches) throw StateError(tr('新 EPUB 的资料、页序或目录回读不一致。'));
        } finally {
          await exported.close();
        }
        return (copy: staged, anchors: plan.anchors);
      } catch (_) {
        await native.discard(staged);
        rethrow;
      }
    } finally {
      await original.close();
    }
  }

  Future<StagedComicCopy> stageCopy({bool Function()? isCurrent}) async {
    _ensureExportActive(isCurrent);
    final snapshot = _exportSnapshot();
    final path = localPath;
    if (!readable ||
        entry.document.format != DocumentFormat.cbz ||
        path == null) {
      throw StateError(tr('此格式或来源目前只提供库内编辑与 JSON 侧车，不会覆盖远端原件。'));
    }
    // A ComicInfo page accepts just one bookmark. Its matching v1 companion
    // carries the full tree, including multiple entries on the same page.
    final occupied = <int>{};
    final chapters = _resolvedChapters(
      snapshot.content,
    ).where((chapter) => occupied.add(chapter.pageIndex)).toList();
    // Pin the source again; a different replica must not receive this edit.
    final original = await CbzDocument.open(
      path,
      id: id,
      pageMap: document.documentPages,
      expectedFingerprint: document.fingerprint,
    );
    await original.close();
    _checkExportSnapshot(snapshot);
    _ensureExportActive(isCurrent);
    final links = snapshot.content.metadata[EditorialField.sourceLinks];
    if (links != null && links.contains('\n')) {
      throw FormatException(
        tr('ComicInfo Web 只写入一个来源链接；多个来源请保留在完整 JSON，或先明确选择单一链接。'),
      );
    }
    final fields = comicInfoWriteFields(snapshot.content.metadata);
    final staged = await native.stageCBZ(
      source: path,
      pageCount: document.pageCount,
      fields: fields,
      chapters: snapshot.content.overridesChapters
          ? [
              for (final c in chapters)
                {'title': c.displayTitle, 'page': c.pageIndex},
            ]
          : null,
    );
    try {
      _checkExportSnapshot(snapshot);
      _ensureExportActive(isCurrent);
      final checked = await CbzDocument.open(
        staged.path,
        id: id,
        pageMap: document.documentPages,
        expectedFingerprint: document.fingerprint,
      );
      try {
        final before = document.documentPages, after = checked.documentPages;
        if (before.length != after.length ||
            before.asMap().entries.any(
              (item) =>
                  item.value.id != after[item.key].id ||
                  item.value.sourceName != after[item.key].sourceName ||
                  item.value.pageIndex != after[item.key].pageIndex,
            )) {
          throw StateError(tr('副本的稳定页面映射验证失败。'));
        }
        if (fields.isNotEmpty && checked.embeddedComicInfo == null) {
          throw StateError(tr('新副本缺少可读的 ComicInfo 资料。'));
        }
        final readback = documentEditorialFields(checked);
        for (final field in snapshot.content.metadata.entries) {
          // Only the explicitly supported ComicInfo projection is written.
          // Extension fields remain in the library and full JSON proposal.
          if (comicInfoWriteFields({field.key: field.value}).isEmpty) continue;
          if (_comicInfoComparableValue(readback[field.key]) !=
              _comicInfoComparableValue(field.value)) {
            throw StateError(
              trf('新副本的“{field}”回读不一致。', {'field': field.key.label}),
            );
          }
        }
        if (snapshot.content.overridesChapters) {
          final expected = [...chapters]
            ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
          final actual =
              checked.embeddedComicInfo?.chapters ?? const <ComicChapter>[];
          if (actual.length != expected.length ||
              expected.asMap().entries.any(
                (item) =>
                    item.value.displayTitle != actual[item.key].title ||
                    item.value.pageIndex != actual[item.key].pageIndex,
              )) {
            throw StateError(tr('新副本目录回读不一致。'));
          }
        }
      } finally {
        await checked.close();
      }
      _checkExportSnapshot(snapshot);
      _ensureExportActive(isCurrent);
      return staged;
    } catch (_) {
      await native.discard(staged);
      rethrow;
    }
  }

  void _ensureExportActive(bool Function()? isCurrent) {
    if (isCurrent?.call() == false) {
      throw StateError(tr('已取消导出，未发布临时副本。'));
    }
  }

  ({EditorialContent content, String revision, String draft})
  _exportSnapshot() {
    if (state.hasConflicts) {
      throw StateError(tr('请先比较并确认并发修订，再导出文件。'));
    }
    final snapshot = (
      content: history.current,
      revision: state.revision,
      draft: jsonEncode(history.current.toJson()),
    );
    _checkExportSnapshot(snapshot);
    return snapshot;
  }

  void _checkExportSnapshot(
    ({EditorialContent content, String revision, String draft}) snapshot,
  ) {
    final current = entry.document;
    final libraryFields = catalog.libraryEditorialFields(id);
    if (current.fingerprint != document.fingerprint ||
        current.pageCount != document.pageCount ||
        catalog.editorialState(id).revision != snapshot.revision ||
        jsonEncode(history.current.toJson()) != snapshot.draft ||
        expectedLibraryFields.entries.any(
          (field) => libraryFields[field.key] != field.value,
        )) {
      throw StateError(tr('导出期间文件或资料已变化，临时副本将丢弃。请重新核对预览。'));
    }
  }

  List<EditorialChapter> _resolvedChapters(EditorialContent content) {
    final resolver = EditorialPageResolver(document.documentPages);
    return [
      for (final chapter in content.chapters)
        (() {
          final index = resolver.resolve(chapter);
          if (index == null) {
            throw StateError(
              trf('章节“{title}”的页面锚点失效，请先修正。', {'title': chapter.title}),
            );
          }
          return chapter.copyWith(pageIndex: index);
        })(),
    ];
  }

  String get suggestedFileName {
    final extension = switch (entry.document.format) {
      DocumentFormat.pdf => 'pdf',
      DocumentFormat.epub => 'epub',
      _ => 'cbz',
    };
    final origin = entry.originLocations
        .where(
          (location) => p.extension(location).toLowerCase() == '.$extension',
        )
        .firstOrNull;
    final stem =
        (origin == null
                ? entry.document.title ??
                      '${entry.series.title} ${entry.publication.title}'
                : p.basenameWithoutExtension(origin))
            .replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_')
            .trim();
    // Leave space for the .mangatag.json extension on the companion.
    final clipped = String.fromCharCodes(stem.runes.take(54));
    return '${clipped.isEmpty ? 'comic' : clipped}-edited.$extension';
  }
}

/// Reading direction is carried by ComicPresentation, not ComicInfo itself.
/// A missing Manga tag has the reader's default LTR presentation, but does not
/// represent an explicitly authored left-to-right metadata value.
Map<EditorialField, String?> documentEditorialFields(ComicDocument document) {
  final info = document.embeddedComicInfo;
  return {
    ...comicInfoFields(info),
    if (info?.readingDirection == null &&
        document is ComicPresentation &&
        (document.prefersRightToLeft || info?.isManga == true))
      EditorialField.readingDirection: document.prefersRightToLeft
          ? 'rightToLeft'
          : 'leftToRight',
  };
}

String? _comicInfoComparableValue(String? value) {
  // XML readers normalize CR/CRLF text to LF; that is not lost metadata.
  final text = value?.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  return text == null || text.isEmpty ? null : text;
}

Map<EditorialField, String?> comicInfoFields(ComicInfo? info) => {
  if (info != null) ...{
    EditorialField.seriesTitle: info.series,
    EditorialField.translator: info.translator,
    EditorialField.imprint: info.imprint,
    EditorialField.genres: info.genres,
    EditorialField.tags: info.tags,
    EditorialField.issue: info.issue,
    EditorialField.comicInfoVolume: info.comicInfoVolume,
    if (info.readingDirection != null)
      EditorialField.readingDirection: info.readingDirection,
    for (final item in mangaTagFields.entries)
      if (info.extraMetadata.containsKey(item.value))
        item.key: info.extraMetadata[item.value],
    EditorialField.originalTitle: info.originalTitle,
    EditorialField.writer: info.writer,
    EditorialField.penciller: info.penciller,
    EditorialField.title: info.title,
    EditorialField.number: info.number,
    EditorialField.edition: info.edition,
    EditorialField.publisher: info.publisher,
    EditorialField.releaseDate: editorialDate(info.releaseDate),
    if (const {'ja', 'jpn', 'ja-JP'}.contains(info.originalLanguageIso) ||
        (info.mangaTag?['metadata'] is Map && info.originalReleaseDate != null))
      EditorialField.japaneseReleaseDate: editorialDate(
        info.originalReleaseDate,
      ),
    EditorialField.isbn: info.gtin,
    EditorialField.summary: info.summary,
    EditorialField.language: info.languageIso,
    EditorialField.originalLanguage: info.originalLanguageIso,
    EditorialField.sourceLinks: info.web,
  },
};

/// One merge path for imports and existing books. The raw file name remains
/// available as the full title and as evidence of a useful inferred subtitle.
bool fillComicSourceMetadata(
  SqliteLibraryCatalog catalog,
  DocumentId id,
  String fingerprint,
  ComicInfo info, {
  bool keepTitle = false,
  bool keepNumber = false,
  bool keepSeriesMetadata = false,
  String? sourceTitle,
}) {
  final entry = catalog.summaryForDocument(id);
  if (entry == null) return false;
  final numbered =
      entry.publication.type == PublicationType.volume ||
      entry.publication.type == PublicationType.chapter;
  final file = entry.document.originalFilename ?? entry.document.title ?? '';
  final guessed = ImportTitle.forScan(file, entry.series.title);
  final number = int.tryParse(info.number ?? '');
  final fallbackTitle = entry.publication.title;
  final inferredTitle =
      fallbackTitle == file ||
      fallbackTitle == ImportTitle.fileStem(file) ||
      fallbackTitle == guessed.publication ||
      fallbackTitle == guessed.withEdition(null).publication ||
      (entry.publication.number != null &&
          fallbackTitle == ImportTitle.volumeLabel(entry.publication.number!));
  final fields = comicInfoFields(info);
  if (keepSeriesMetadata || !numbered) {
    fields.remove(EditorialField.writer);
    fields.remove(EditorialField.originalTitle);
  }
  final storedEdition = entry.edition;
  final previous = catalog.editorialContent(id);
  final rawEdition = info.edition?.trim();
  final sourceEdition =
      rawEdition?.isNotEmpty == true && rawEdition!.length <= 80
      ? editionWithSourceTranslation(
          rawEdition,
          fileName: null,
          translator: info.translator,
        )
      : null;
  fields[EditorialField.edition] = sourceEdition;
  String? expectedSourceEdition;
  final priorSourceEdition = previous?.metadata[EditorialField.edition];
  if (!entry.editionIsManual &&
      priorSourceEdition != null &&
      (sourceEdition == null ||
          // l10n-ignore
          buildEditionLabels(sourceEdition).contains('民间'))) {
    // l10n-ignore
    // l10n-ignore
    final enriched = editionWithSourceTranslation(
      priorSourceEdition,
      fileName: null,
      translator: info.translator,
    );
    if (enriched != priorSourceEdition) {
      expectedSourceEdition = priorSourceEdition;
      fields[EditorialField.edition] = enriched;
    }
  }
  if (keepNumber || !numbered) fields.remove(EditorialField.number);
  if (info.title?.trim().isNotEmpty == true) {
    fields[EditorialField.title] =
        sourceTitle ??
        sourceVolumeTitle(
          info,
          series: info.series ?? entry.series.title,
          guessed: guessed,
          number: number ?? entry.publication.number,
          fallback: fallbackTitle,
        );
  }
  return catalog.commitOrganizationChanges(() {
    final changed = catalog.fillSourceEditorial(
      id,
      fields,
      fingerprint: fingerprint,
      replaceInferredTitle: numbered && inferredTitle && !keepTitle,
      expectedSourceEdition: expectedSourceEdition,
    );
    if (entry.editionIsManual) return changed;
    if (!changed &&
        (info.translator?.trim().isNotEmpty != true ||
            catalog.editorialState(id).hasConflicts ||
            catalog.editorialDraft(id) != null)) {
      return false;
    }
    final source = catalog.editorialContent(id)?.metadata ?? const {};
    final explicit = source[EditorialField.edition];
    final publisher = source[EditorialField.publisher];
    final translator = info.translator;
    if ((explicit == null && source.containsKey(EditorialField.edition)) ||
        (explicit == null && publisher == null && translator == null)) {
      return changed;
    }
    final effective = editionWithDirectoryHints(
      explicit,
      directories: [?storedEdition],
      fileName: file,
      publisher: publisher,
      translator: translator,
    );
    final projected = catalog.summaryForDocument(id)?.edition;
    if (effective != projected && (effective != null || publisher != null)) {
      catalog.saveDocumentEdition(id, effective, manual: false);
      return true;
    }
    return changed;
  }, notify: false);
}

String sourceVolumeTitle(
  ComicInfo? info, {
  required String series,
  required ImportTitle guessed,
  required int? number,
  required String fallback,
}) {
  final title = ImportTitle.publicationTitle(
    info?.title ?? fallback,
    series: series,
    number: number,
    fallback: fallback,
  );
  if (number != null &&
      guessed.number == number &&
      title == ImportTitle.volumeLabel(number) &&
      (' · ${guessed.publication}').contains(' · $title · ')) {
    final prefix = guessed.edition == null ? '' : '${guessed.edition} · ';
    return guessed.publication.startsWith(prefix)
        ? guessed.publication.substring(prefix.length)
        : guessed.publication;
  }
  return title;
}

String? editorialDate(DateTime? date) =>
    date?.toIso8601String().split('T').first;

Map<String, String?> comicInfoWriteFields(Map<EditorialField, String?> values) {
  const names = {
    EditorialField.title: 'Title',
    EditorialField.seriesTitle: 'Series',
    EditorialField.writer: 'Writer',
    EditorialField.penciller: 'Penciller',
    EditorialField.issue: 'Number',
    EditorialField.comicInfoVolume: 'Volume',
    EditorialField.translator: 'Translator',
    EditorialField.imprint: 'Imprint',
    EditorialField.genres: 'Genre',
    EditorialField.tags: 'Tags',
    EditorialField.publisher: 'Publisher',
    EditorialField.summary: 'Summary',
    EditorialField.isbn: 'GTIN',
    EditorialField.language: 'LanguageISO',
    EditorialField.sourceLinks: 'Web',
  };
  return {
    for (final item in names.entries)
      if (values.containsKey(item.key)) item.value: values[item.key],
    if (values.containsKey(EditorialField.releaseDate)) ...{
      'Year': values[EditorialField.releaseDate]?.split('-')[0],
      'Month': values[EditorialField.releaseDate]?.split('-')[1],
      'Day': values[EditorialField.releaseDate]?.split('-')[2],
    },
    if (values.containsKey(EditorialField.readingDirection))
      'Manga': switch (values[EditorialField.readingDirection]) {
        'rightToLeft' => 'YesAndRightToLeft',
        'leftToRight' => 'Yes',
        _ => null,
      },
  };
}
