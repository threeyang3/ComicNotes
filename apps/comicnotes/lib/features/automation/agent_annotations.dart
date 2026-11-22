part of 'agent_library_service.dart';

extension _AgentAnnotations on AgentLibraryService {
  _Json _listAnnotations(_Json args) {
    final documentId = DocumentId(_requiredText(args, 'documentId', max: 256));
    final limit = _integer(args, 'limit', min: 1, max: 100) ?? 30;
    final offset = _integer(args, 'offset', min: 0, max: 1000000) ?? 0;
    _checkLibrary(args);
    if (_publicDocument(documentId) == null) throw _missing('document');
    final notes = annotations.query(
      AnnotationQuery(
        visibility: _annotationVisibility,
        documentIds: [documentId],
        limit: limit + 1,
        offset: offset,
      ),
    );
    return {
      'libraryId': _libraryId,
      'documentId': documentId.value,
      'items': notes.take(limit).map(_describeAnnotation).toList(),
      'nextOffset': notes.length > limit ? offset + limit : null,
    };
  }

  _Json _describeAnnotation(Annotation note) {
    final title = _annotationExcerpt(note.title);
    final summary = title.isEmpty ? _annotationExcerpt(note.body) : '';
    return {
      'documentId': note.documentId.value,
      'annotationId': note.id.value,
      'pageId': note.pageId.value,
      'kind': note.kind.name,
      if (note.point case final point?) 'point': point.toJson(),
      if (note.pageIndex case final index? when index >= 0) 'pageIndex': index,
      if (title.isNotEmpty) 'title': title,
      if (summary.isNotEmpty) 'summary': summary,
      'link': NoteSourceLink.fromAnnotation(note).uri.toString(),
    };
  }

  String _annotationExcerpt(String text) {
    const maxLength = 160;
    final excerpt = text.trim().runes.take(maxLength + 1).toList();
    return excerpt.length > maxLength
        ? '${String.fromCharCodes(excerpt.take(maxLength - 1))}…'
        : String.fromCharCodes(excerpt);
  }

  _Json _searchNotes(_Json args) {
    _checkLibrary(args);
    final (offset, limit) = _page(args);
    final documentId = _text(args, 'documentId', max: 256);
    final notes = annotations.query(
      AnnotationQuery(
        visibility: _annotationVisibility,
        text: _text(args, 'query', max: 300, allowEmpty: true) ?? '',
        documentIds: documentId == null ? null : [DocumentId(documentId)],
        deletion:
            _enumArg(args, 'deletion', AnnotationDeletion.values) ??
            AnnotationDeletion.active,
        reviewStatus: _enumArg(
          args,
          'reviewStatus',
          AnnotationReviewStatus.values,
        ),
        kinds: [?_enumArg(args, 'kind', AnnotationKind.values)],
        tags: _noteTags(args) ?? const [],
        tagMatch:
            _enumArg(args, 'tagMatch', AnnotationTagMatch.values) ??
            AnnotationTagMatch.all,
        sort:
            _enumArg(args, 'sort', AnnotationSort.values) ??
            AnnotationSort.updatedAt,
        offset: offset,
        limit: limit + 1,
      ),
    );
    return {
      'libraryId': _libraryId,
      'items': [
        for (final note in notes.take(limit))
          {
            ..._describeAnnotation(note),
            'tags': note.tags,
            'reviewStatus': note.reviewStatus.name,
            'deletedAt': note.deletedAt?.toUtc().toIso8601String(),
          },
      ],
      'nextOffset': notes.length > limit ? offset + limit : null,
    };
  }

  Annotation _noteById(AnnotationId id) =>
      annotations
          .query(
            AnnotationQuery(
              visibility: _annotationVisibility,
              annotationIds: [id],
              deletion: AnnotationDeletion.all,
              limit: 1,
            ),
          )
          .firstOrNull ??
      (throw _missing('annotation'));

  _Json _noteResult(Annotation note) {
    final payload = note.toJson();
    return {
      'libraryId': _libraryId,
      'revision': _digest(payload),
      'link': NoteSourceLink.fromAnnotation(note).uri.toString(),
      'annotation': payload,
    };
  }

  _Json _getNote(_Json args) {
    _checkLibrary(args);
    return _noteResult(
      _noteById(AnnotationId(_requiredText(args, 'annotationId', max: 256))),
    );
  }

  List<String>? _noteTags(_Json args) {
    if (!args.containsKey('tags')) return null;
    return _array(args, 'tags', max: 32).map((tag) {
      if (tag is! String ||
          tag.trim().isEmpty ||
          tag.runes.length > 64 ||
          tag.contains('\u0000')) {
        throw _invalid('Use non-empty tags of at most 64 characters.');
      }
      return tag;
    }).toList();
  }

  _Json _createNote(_Json args) {
    _checkLibrary(args);
    final entry = _document(args);
    final pageId = PageId(_requiredText(args, 'pageId', max: 256));
    final page = catalog
        .pagesForDocument(entry.document.id)
        .where((page) => page.id == pageId)
        .firstOrNull;
    if (page == null) throw _missing('page');
    final kind =
        _enumArg(args, 'kind', AnnotationKind.values) ??
        AnnotationKind.pageNote;
    if (kind == AnnotationKind.region) {
      throw _invalid('Capture images in the reader.');
    }
    final now = DateTime.now().toUtc();
    final note = Annotation(
      id: generateUuidV4(),
      documentId: entry.document.id,
      publicationId: entry.publication.id,
      pageId: pageId,
      pageIndex: page.pageIndex,
      kind: kind,
      title: (_text(args, 'title', max: 300, allowEmpty: true) ?? '').trim(),
      body: (_text(args, 'body', max: 20000, allowEmpty: true) ?? '').trim(),
      tags: _noteTags(args) ?? const [],
      reviewStatus:
          _enumArg(args, 'reviewStatus', AnnotationReviewStatus.values) ??
          AnnotationReviewStatus.inbox,
      source: AnnotationSourceSnapshot(
        seriesId: entry.series.id,
        seriesTitle: entry.series.title,
        publicationTitle: entry.publication.title,
        fingerprint: entry.document.fingerprint,
        format: entry.document.format.name,
      ),
      createdAt: now,
      updatedAt: now,
    );
    annotations.save(note);
    onAnnotationsChanged?.call();
    return _noteResult(note);
  }

  _Json _changeNote(_Json args) {
    _checkLibrary(args);
    final note = _noteById(
      AnnotationId(_requiredText(args, 'annotationId', max: 256)),
    );
    if (_requiredText(args, 'expectedRevision', max: 64) !=
        _digest(note.toJson())) {
      throw _stale('The note changed. Read it again before editing.');
    }
    final service = NoteService(annotations);
    final action = _requiredText(args, 'action', max: 16);
    try {
      switch (action) {
        case 'edit':
          if (note.deletedAt != null) {
            throw _stale('Restore the note before editing.');
          }
          service.update(
            note,
            title: _text(args, 'title', max: 300, allowEmpty: true),
            body:
                _text(args, 'body', max: 20000, allowEmpty: true) ?? note.body,
            tags: _noteTags(args) ?? note.tags,
            reviewStatus: _enumArg(
              args,
              'reviewStatus',
              AnnotationReviewStatus.values,
            ),
          );
        case 'trash':
          service.delete(note);
        case 'restore':
          service.restore(note);
        default:
          throw _invalid('Unknown annotation action.');
      }
    } on ArgumentError {
      throw _invalid('Invalid annotation fields.');
    }
    onAnnotationsChanged?.call();
    return _noteResult(_noteById(note.id));
  }

  _Json _listAnnotationTags(_Json args) {
    _checkLibrary(args);
    final (offset, limit) = _page(args);
    final counts = NoteService(annotations).tagCounts(
      kinds: [?_enumArg(args, 'kind', AnnotationKind.values)],
      visibility: _annotationVisibility,
    );
    final names = counts.keys.toList()..sort();
    return {
      'items': [
        for (final name in names.skip(offset).take(limit))
          {'name': name, 'annotationCount': counts[name]},
      ],
      'nextOffset': names.length > offset + limit ? offset + limit : null,
    };
  }

  _Json _mergeAnnotationTags(_Json args) {
    _checkLibrary(args);
    final sources = _distinctStringArguments(
      args,
      'sources',
      50,
    ).map((tag) => tag.trim()).toList();
    final target = _requiredText(args, 'target', max: 128).trim();
    if ([...sources, target].any((tag) => tag.runes.length > 64)) {
      throw _invalid('Tags must be at most 64 characters.');
    }
    final notes = NoteService(annotations).mergeTags(
      sources,
      target,
      kinds: [?_enumArg(args, 'kind', AnnotationKind.values)],
      visibility: _annotationVisibility,
    );
    if (notes.isNotEmpty) onAnnotationsChanged?.call();
    return {'target': target, 'changedCount': notes.length};
  }
}
