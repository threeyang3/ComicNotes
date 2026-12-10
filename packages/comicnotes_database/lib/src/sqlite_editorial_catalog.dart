part of 'sqlite_library_catalog.dart';

/// Editing uses the established catalog transaction and chapter/sync paths.
extension EditorialCatalog on SqliteLibraryCatalog {
  static const _maximumPayloadBytes = 8 * 1024 * 1024;

  EditorialState editorialState(DocumentId id) {
    final entry = summaryForDocument(id);
    final fingerprint = entry?.document.fingerprint;
    if (entry == null ||
        fingerprint == null ||
        fingerprint.isEmpty ||
        entry.document.pageCount < 1) {
      throw StateError(tr('请先打开并验证这份漫画，再整理资料与目录。'));
    }
    return _editorialStateForIdentity(
      id,
      fingerprint,
      entry.document.pageCount,
    );
  }

  EditorialState _editorialStateForIdentity(
    DocumentId id,
    String fingerprint,
    int pageCount,
  ) {
    final row = _database.select(
      'SELECT state FROM document_editorial_state WHERE document_id=? AND fingerprint=?',
      [id.value, fingerprint],
    ).firstOrNull;
    return _decodeEditorialState(
      row?['state'] as String?,
      fingerprint,
      pageCount,
    );
  }

  EditorialState _decodeEditorialState(
    String? json,
    String fingerprint,
    int pageCount,
  ) {
    if (json == null)
      return EditorialState(fingerprint: fingerprint, pageCount: pageCount);
    final state = EditorialState.fromJson(jsonDecode(json));
    if (state.fingerprint != fingerprint || state.pageCount != pageCount) {
      throw StateError(tr('保存的目录页数不匹配，已保留原修订，请核对文件版本。'));
    }
    return state;
  }

  EditorialContent? editorialContent(DocumentId id) {
    final state = editorialState(id);
    final selected =
        _database.select(
              'SELECT selected_head FROM document_editorial_state WHERE document_id=? AND fingerprint=?',
              [id.value, state.fingerprint],
            ).firstOrNull?['selected_head']
            as String?;
    return state.selected(selected)?.content;
  }

  /// Previous content revisions are retained, never rebound by title or page count.
  List<EditorialState> unmatchedEditorialStates(DocumentId id) => [
    for (final row in _database.select(
      'SELECT state FROM document_editorial_state WHERE document_id=? AND fingerprint<>?',
      [id.value, summaryForDocument(id)?.document.fingerprint ?? ''],
    ))
      EditorialState.fromJson(jsonDecode(row['state'] as String)),
  ];

  Map<EditorialField, String?> libraryEditorialFields(DocumentId id) {
    final entry = summaryForDocument(id);
    if (entry == null) throw StateError(tr('作品已移除。'));
    final source =
        !entry.editionIsManual &&
            !entry.document.needsPreparation &&
            entry.document.fingerprint?.isNotEmpty == true
        ? editorialContent(id)
        : null;
    return {
      EditorialField.seriesTitle: entry.series.title,
      EditorialField.originalTitle: entry.series.originalTitle,
      EditorialField.writer: entry.series.author,
      EditorialField.seriesSummary: entry.series.description,
      EditorialField.title: entry.publication.title,
      EditorialField.number: entry.publication.number?.toString(),
      // The directory-backed catalog label can be more specific than the
      // edition actually supplied by the file.
      EditorialField.edition:
          source?.provenance[EditorialField.edition] == tr('文件资料')
          ? source!.metadata[EditorialField.edition]
          : entry.edition,
    };
  }

  /// Fill source-backed fields without claiming manual ownership of them.
  /// Explicit clears, conflicts, and unpublished drafts remain authoritative.
  /// A caller can enrich an existing source edition by passing its exact
  /// previous label. The saved revision and catalog must both still match it.
  bool fillSourceEditorial(
    DocumentId id,
    Map<EditorialField, String?> source, {
    required String fingerprint,
    required bool replaceInferredTitle,
    String? expectedSourceEdition,
  }) {
    final entry = summaryForDocument(id);
    if (entry == null ||
        entry.document.fingerprint != fingerprint ||
        entry.document.needsPreparation) {
      throw StateError(tr('漫画文件已发生变化。'));
    }
    final state = editorialState(id);
    if (state.hasConflicts || editorialDraft(id) != null) return false;
    final current = editorialContent(id) ?? EditorialContent();
    final fields = libraryEditorialFields(id);
    final locks = _database
        .select('SELECT field FROM series_field_locks WHERE series_id=?', [
          entry.series.id.value,
        ])
        .map((row) => row['field'])
        .toSet();
    final inferredTitle =
        replaceInferredTitle &&
        !entry.publication.hasDisplayTitle &&
        !_hasEditorialPublicationField(
          entry.publication.id,
          EditorialField.title,
        );
    final sourceNumber = int.tryParse(source[EditorialField.number] ?? '');
    final sameNumber =
        sourceNumber == null ||
        entry.publication.number == null ||
        sourceNumber == entry.publication.number;
    final added = <EditorialField, String>{};
    for (final item in source.entries) {
      final field = item.key;
      final enrichSourceEdition =
          field == EditorialField.edition &&
          expectedSourceEdition != null &&
          fields[field] == expectedSourceEdition &&
          current.metadata[field] == expectedSourceEdition &&
          current.provenance[field] == tr('文件资料');
      if (current.metadata.containsKey(field) && !enrichSourceEdition) {
        continue;
      }
      final eligible = switch (field) {
        EditorialField.seriesTitle || EditorialField.seriesSummary => false,
        EditorialField.title => inferredTitle && sameNumber,
        EditorialField.number =>
          fields[field] == null &&
              !_hasEditorialPublicationField(entry.publication.id, field),
        EditorialField.edition => !entry.editionIsManual,
        EditorialField.writer =>
          fields[field] == null && !locks.contains('author'),
        EditorialField.originalTitle =>
          fields[field] == null && !locks.contains('original_title'),
        EditorialField.releaseDate =>
          entry.publication.releaseDate == null ||
              entry.publication.releaseDate!
                      .toIso8601String()
                      .split('T')
                      .first ==
                  item.value,
        _ => true,
      };
      if (!eligible) continue;
      try {
        final value = normalizeEditorialValue(field, item.value);
        if (value != null) added[field] = value;
      } on FormatException {
        // Optional fields from independent sources can use unsupported formats.
      } on ArgumentError {
        // For example, a third-party edition label over the catalog limit.
      }
    }
    if (added.isEmpty) return false;
    saveEditorial(
      id,
      current.copyWith(
        metadata: {
          ...current.metadata,
          for (final field in current.metadata.keys)
            if (field.hasLibraryField) field: fields[field],
          ...added,
        },
        provenance: {
          ...current.provenance,
          for (final field in added.keys) field: tr('文件资料'),
        },
      ),
      actor:
          state.heads.singleOrNull?.clock.keys
              .where((actor) => actor.startsWith('file-metadata-'))
              .firstOrNull ??
          _sourceMetadataActor,
      expectedRevision: state.revision,
      libraryChanges: {
        for (final item in added.entries)
          if (item.key.hasLibraryField && item.value != fields[item.key])
            item.key: item.value,
      },
      expectedLibraryFields: fields,
      automaticMetadata: true,
    );
    return true;
  }

  EditorialState saveEditorial(
    DocumentId id,
    EditorialContent content, {
    required String actor,
    required String expectedRevision,
    Map<EditorialField, String?> libraryChanges = const {},
    Map<EditorialField, String?> expectedLibraryFields = const {},
    bool resolveConflicts = false,
    bool automaticMetadata = false,
  }) {
    final updated = commitOrganizationChanges(() {
      final current = editorialState(id);
      final fields = libraryEditorialFields(id);
      for (final change in libraryChanges.entries) {
        if (!change.key.hasLibraryField ||
            !expectedLibraryFields.containsKey(change.key) ||
            fields[change.key] != expectedLibraryFields[change.key]) {
          throw StateError(tr('系列或卷册资料已变化，草稿保留，请重新载入后比较。'));
        }
      }
      for (final field in content.metadata.keys.where(
        (field) => field.hasLibraryField,
      )) {
        final value = content.metadata[field];
        if (value != fields[field] &&
            (!libraryChanges.containsKey(field) ||
                libraryChanges[field] != value)) {
          throw StateError(tr('书库资料与编辑草稿不一致，请重新载入后比较。'));
        }
      }
      for (final change in libraryChanges.entries) {
        if (!content.metadata.containsKey(change.key) ||
            content.metadata[change.key] !=
                normalizeEditorialValue(change.key, change.value)) {
          throw StateError(tr('书库变更与编辑草稿不一致。'));
        }
      }
      final pages = pagesForDocument(id);
      final EditorialContent anchored;
      if (pages.isEmpty) {
        // A synchronized reader may not have downloaded its replica yet.
        // Metadata can change without re-authoring an already reviewed
        // directory, but an offline edit must preserve every chapter field.
        // A new document has only the implicit, non-overriding empty directory.
        final baseline =
            current.heads.singleOrNull?.content ?? EditorialContent();
        if (current.hasConflicts ||
            expectedRevision != current.revision ||
            content.overridesChapters != baseline.overridesChapters ||
            jsonEncode(
                  content.chapters.map((chapter) => chapter.toJson()).toList(),
                ) !=
                jsonEncode(
                  baseline.chapters.map((chapter) => chapter.toJson()).toList(),
                )) {
          throw StateError(tr('当前没有可核对的页面，只能保留已保存目录并修改资料。请先打开文件再整理章节。'));
        }
        anchored = content;
      } else {
        final resolver = EditorialPageResolver(pages);
        for (final chapter in content.chapters) {
          if (chapter.pageIndex >= current.pageCount ||
              resolver.resolve(chapter) == null) {
            throw StateError(
              trf('章节“{title}”的页面无法核对，请重新指定起始页。', {'title': chapter.title}),
            );
          }
        }
        anchored = content.copyWith(
          chapters: [
            for (final chapter in content.chapters)
              chapter.copyWith(pageIndex: resolver.resolve(chapter)!),
          ],
        );
      }
      final updated = current.edit(
        anchored,
        actor: actor,
        expectedRevision: expectedRevision,
        resolveConflicts: resolveConflicts,
      );
      _writeEditorialState(id, updated, updated.heads.single.id);
      _applyEditorialLibraryFields(
        id,
        libraryChanges,
        automaticMetadata: automaticMetadata,
      );
      final releaseDate = anchored.metadata[EditorialField.releaseDate];
      if (automaticMetadata && releaseDate != null) {
        _database.execute(
          'UPDATE publications SET release_date=? WHERE id=(SELECT publication_id FROM publication_documents WHERE document_id=? LIMIT 1) AND release_date IS NULL',
          ['${releaseDate}T00:00:00.000Z', id.value],
        );
      }
      _projectEditorial(id, updated);
      _database.execute(
        'DELETE FROM document_editorial_drafts WHERE document_id=? AND fingerprint=?',
        [id.value, updated.fingerprint],
      );
      return updated;
    });
    chapterDirectoryDidChange();
    return updated;
  }

  void saveEditorialDraft(
    DocumentId id,
    EditorialContent content, {
    required String fingerprint,
    required String baseRevision,
  }) {
    final state = editorialState(id);
    if (state.fingerprint != fingerprint)
      throw StateError(tr('文档版本已变化，未覆盖原草稿。'));
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(baseRevision)) {
      throw FormatException(tr('草稿缺少有效的基础修订。'));
    }
    final text = _encodeEditorial(content.toJson());
    _database.execute(
      '''INSERT INTO document_editorial_drafts VALUES (?,?,?,?,?)
      ON CONFLICT(document_id,fingerprint) DO UPDATE SET
      base_revision=excluded.base_revision, content=excluded.content, updated_at=excluded.updated_at''',
      [
        id.value,
        fingerprint,
        baseRevision,
        text,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  ({String baseRevision, EditorialContent content})? editorialDraft(
    DocumentId id,
  ) {
    final state = editorialState(id);
    final row = _database.select(
      'SELECT base_revision,content FROM document_editorial_drafts WHERE document_id=? AND fingerprint=?',
      [id.value, state.fingerprint],
    ).firstOrNull;
    return row == null
        ? null
        : (
            baseRevision: row['base_revision'] as String,
            content: EditorialContent.fromJson(
              jsonDecode(row['content'] as String),
            ),
          );
  }

  void discardEditorialDraft(DocumentId id) => _database.execute(
    'DELETE FROM document_editorial_drafts WHERE document_id=? AND fingerprint=?',
    [id.value, editorialState(id).fingerprint],
  );

  static String _encodeEditorial(Object value) {
    final text = jsonEncode(value);
    if (utf8.encode(text).length > _maximumPayloadBytes) {
      throw FormatException(tr('资料修订超过 8 MiB，请精简候选证据。'));
    }
    return text;
  }

  void _writeEditorialState(
    DocumentId id,
    EditorialState state,
    String? selected,
  ) {
    _database.execute(
      '''INSERT INTO document_editorial_state VALUES (?,?,?,?)
      ON CONFLICT(document_id,fingerprint) DO UPDATE SET state=excluded.state, selected_head=excluded.selected_head''',
      [id.value, state.fingerprint, _encodeEditorial(state.toJson()), selected],
    );
  }

  void _applyEditorialLibraryFields(
    DocumentId id,
    Map<EditorialField, String?> changes, {
    required bool automaticMetadata,
  }) {
    if (changes.isEmpty) return;
    final entry = summaryForDocument(id)!;
    final old = entry.series;
    String? value(EditorialField field, String? fallback) =>
        changes.containsKey(field)
        ? normalizeEditorialValue(field, changes[field])
        : fallback;
    final seriesFields = {
      EditorialField.seriesTitle,
      EditorialField.originalTitle,
      EditorialField.writer,
      EditorialField.seriesSummary,
    };
    if (changes.keys.any(seriesFields.contains)) {
      final title = value(EditorialField.seriesTitle, old.title);
      if (title == null) throw FormatException(tr('系列名称不能为空。'));
      saveSeries(
        Series(
          id: old.id,
          title: title,
          sortTitle: old.sortTitle,
          originalTitle: value(EditorialField.originalTitle, old.originalTitle),
          author: value(EditorialField.writer, old.author),
          description: value(EditorialField.seriesSummary, old.description),
          coverUri: old.coverUri,
          publicationStatus: old.publicationStatus,
          createdAt: old.createdAt,
        ),
        lockFields: {
          if (changes.containsKey(EditorialField.seriesTitle)) 'title',
          if (changes.containsKey(EditorialField.originalTitle))
            'original_title',
          if (changes.containsKey(EditorialField.writer)) 'author',
          if (changes.containsKey(EditorialField.seriesSummary)) 'description',
        },
      );
    }
    if (changes.containsKey(EditorialField.title)) {
      final title = value(EditorialField.title, null);
      if (title == null) throw FormatException(tr('卷册名称不能为空。'));
      savePublicationTitle(entry.publication.id, title);
    }
    if (changes.containsKey(EditorialField.number)) {
      final number = int.tryParse(value(EditorialField.number, null) ?? '');
      _database.execute(
        'UPDATE publications SET number=?,sort_order=? WHERE id=?',
        [
          number,
          number ?? entry.publication.sortOrder,
          entry.publication.id.value,
        ],
      );
    }
    if (changes.containsKey(EditorialField.edition)) {
      saveDocumentEdition(
        id,
        value(EditorialField.edition, null),
        manual: !automaticMetadata,
      );
    }
  }

  bool _hasEditorialPublicationNumber(PublicationId id) =>
      _hasEditorialPublicationField(id, EditorialField.number);

  bool _hasEditorialPublicationField(PublicationId id, EditorialField field) {
    for (final row in _database.select(
      '''SELECT e.state,e.selected_head FROM document_editorial_state e
        JOIN publication_documents pd ON pd.document_id=e.document_id
        WHERE pd.publication_id=?''',
      [id.value],
    )) {
      final state = EditorialState.fromJson(jsonDecode(row['state'] as String));
      if (state
              .selected(row['selected_head'] as String?)
              ?.content
              .metadata
              .containsKey(field) ==
          true)
        return true;
    }
    return false;
  }

  DocumentChapterCacheEntry? _manualChapterCache(
    DocumentId id,
    DocumentChapterCacheEntry? base,
  ) {
    final entry = summaryForDocument(id);
    if (entry?.document.fingerprint == null || entry!.document.pageCount < 1)
      return null;
    final state = editorialState(id), content = editorialContent(id);
    if (content == null || !content.overridesChapters) return null;
    return DocumentChapterCacheEntry(
      sourceVersion: base?.sourceVersion ?? '',
      fingerprint: state.fingerprint,
      pageCount: state.pageCount,
      chapters: _editorialChapterProjection(
        content,
        pagesForDocument(id),
        allowPortableOrdinals: const {
          DocumentFormat.cbz,
          DocumentFormat.epub,
        }.contains(entry.document.format),
      ),
    );
  }

  void _reprojectEditorial(DocumentId id) {
    final book = summaryForDocument(id);
    if (book?.document.fingerprint == null || book!.document.pageCount < 1)
      return;
    final state = editorialState(id);
    if (state.heads.isNotEmpty) _projectEditorial(id, state);
  }

  void _projectEditorial(DocumentId id, EditorialState state) {
    final book = summaryForDocument(id);
    if (book == null ||
        !{
          DocumentFormat.cbz,
          DocumentFormat.epub,
        }.contains(book.document.format))
      return;
    final content = editorialContent(id);
    final priorDirectory = _sharedChapterDirectory(id);
    final native = _database.select(
      'SELECT chapters FROM document_chapter_cache WHERE document_id=? AND fingerprint=? AND page_count=?',
      [id.value, state.fingerprint, state.pageCount],
    ).firstOrNull;
    final pages = content?.overridesChapters == true
        ? pagesForDocument(id)
        : const <DocumentPage>[];
    final projected = content?.overridesChapters == true
        ? _editorialChapterProjection(
            content!,
            pages,
            allowPortableOrdinals: true,
          )
        : const <({String title, int pageIndex})>[];
    final unresolved =
        content?.overridesChapters == true &&
        pages.isNotEmpty &&
        projected.length != content!.chapters.length;
    final chapters = content?.overridesChapters == true
        ? unresolved
              // A broken local map is not an authored deletion. Keep portable
              // history for other devices while local navigation awaits repair.
              ? priorDirectory?.chapters ??
                    [
                      for (final chapter in content.chapters)
                        (
                          title: chapter.displayTitle,
                          pageIndex: chapter.pageIndex,
                        ),
                    ]
              : projected
        : native == null
        ? priorDirectory?.chapters ?? <({String title, int pageIndex})>[]
        : chaptersFromJson(jsonDecode(native['chapters'] as String));
    final chapterJson = jsonEncode(chaptersToJson(chapters));
    var updated = state.heads
        .map((h) => h.updatedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    // Causal heads govern edits. The legacy projection also needs a monotonic
    // stamp so a clock rollback cannot hide a reviewed chapter change from an
    // older reader. Unchanged projections do not acquire a new stamp on scans.
    if (priorDirectory != null && !updated.isAfter(priorDirectory.updatedAt)) {
      updated =
          chapterJson == jsonEncode(chaptersToJson(priorDirectory.chapters))
          ? priorDirectory.updatedAt
          : priorDirectory.updatedAt.add(const Duration(microseconds: 1));
    }
    _database.execute(
      '''INSERT INTO document_shared_chapters VALUES (?,?,?,?,?,?)
      ON CONFLICT(document_id) DO UPDATE SET format=excluded.format,fingerprint=excluded.fingerprint,
      page_count=excluded.page_count,updated_at=excluded.updated_at,chapters=excluded.chapters''',
      [
        id.value,
        book.document.format.name,
        state.fingerprint,
        state.pageCount,
        updated.toIso8601String(),
        chapterJson,
      ],
    );
  }

  static List<({String title, int pageIndex})> _editorialChapterProjection(
    EditorialContent content,
    List<DocumentPage> pages, {
    bool allowPortableOrdinals = false,
  }) {
    // A synchronized CBZ/EPUB may not have a local replica/page map yet. Its
    // exact ordered content fingerprint and page count were already checked.
    // Preserve the reviewed portable positions for navigation/relay until the
    // local replica is attached. A present-but-unresolvable map never falls
    // back to guessed ordinals, title matching or a neighbouring page.
    if (pages.isEmpty && allowPortableOrdinals) {
      return [
        for (final chapter in content.chapters)
          (title: chapter.displayTitle, pageIndex: chapter.pageIndex),
      ];
    }
    final resolver = EditorialPageResolver(pages);
    return [
      for (final chapter in content.chapters)
        if (resolver.resolve(chapter) case final index?)
          (title: chapter.displayTitle, pageIndex: index),
    ];
  }

  LibraryChapterDirectory _withEditorialState(
    LibraryChapterDirectory directory,
    String? json,
  ) {
    if (json == null) return directory;
    final state = _decodeEditorialState(
      json,
      directory.fingerprint,
      directory.pageCount,
    );
    if (state.heads.isEmpty) return directory;
    return LibraryChapterDirectory(
      documentId: directory.documentId,
      format: directory.format,
      fingerprint: directory.fingerprint,
      pageCount: directory.pageCount,
      updatedAt: directory.updatedAt,
      chapters: directory.chapters,
      editorial: state,
    );
  }

  bool _mergeEditorialDirectory(
    DocumentId id,
    EditorialState current,
    EditorialState incoming,
  ) {
    final merged = current.merge(incoming);
    if (merged.revision == current.revision) return false;
    final selected =
        _database.select(
              'SELECT selected_head FROM document_editorial_state WHERE document_id=? AND fingerprint=?',
              [id.value, current.fingerprint],
            ).firstOrNull?['selected_head']
            as String?;
    _writeEditorialState(id, merged, merged.selected(selected)?.id);
    // Shared product fields remain owned by the organization journal.
    _projectEditorial(id, merged);
    return true;
  }
}

/// Only use an ordinal fallback when the content fingerprint was already checked
/// and the resource at that exact position matches. A missing anchor never jumps
/// to a merely similar title or arbitrary nearest page.
int? resolveEditorialPage(EditorialChapter chapter, List<DocumentPage> pages) =>
    EditorialPageResolver(pages).resolve(chapter);

/// One index per directory, not one full page-map allocation per chapter.
final class EditorialPageResolver {
  EditorialPageResolver(this.pages)
    : _byId = {for (final page in pages) page.id.value: page.pageIndex};
  final List<DocumentPage> pages;
  final Map<String, int> _byId;

  int? resolve(EditorialChapter chapter) {
    final stable = _byId[chapter.pageId];
    if (stable != null) return stable;
    if (chapter.pageIndex >= 0 && chapter.pageIndex < pages.length) {
      final indexed = pages[chapter.pageIndex];
      if (chapter.resource != null && chapter.resource == indexed.sourceName) {
        return indexed.pageIndex;
      }
      if (chapter.pageId == null && chapter.resource == null)
        return indexed.pageIndex;
    }
    return null;
  }
}
