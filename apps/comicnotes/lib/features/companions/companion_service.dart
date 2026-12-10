import 'dart:convert';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../platform/local_file_access.dart';
import '../editorial/editorial_session.dart';
import 'bounded_companion_source.dart';
import 'companion_evidence_store.dart';
import 'companion_journal.dart';
import 'companion_model.dart';
import 'companion_probe.dart';
import 'companion_storage.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// One library owns the workflow; probes, serialization and persistence have
/// separate modules. Registration does not start timers or background IO.
class CompanionEnvironment {
  CompanionEnvironment({
    required this.database,
    required this.catalog,
    required this.registry,
    required this.documents,
    required this.factory,
    this.storage = const DefaultCompanionStorage(),
  });

  final Database database;
  final SqliteLibraryCatalog catalog;
  final SourceRegistry registry;
  final SqliteDocumentStore documents;
  final DocumentFactory factory;
  final CompanionStorage storage;
  late final journal = CompanionJournal(database);
  late final _evidence = CompanionEvidenceStore(database);
  late final _probe = CompanionFileProbe(factory: factory, storage: storage);
  final _active = <String>{};
  static final _libraries = Expando<CompanionEnvironment>();
  static void attach(CompanionEnvironment environment) =>
      _libraries[environment.catalog] = environment;
  static CompanionEnvironment? forCatalog(SqliteLibraryCatalog catalog) =>
      _libraries[catalog];

  /// Restore a new remote volume from a single verified sidecar revision.
  /// The import's series assignment and explicit organization take precedence.
  Future<void> restoreOnImport(
    LibraryEntry entry,
    SourceBinding binding,
    SourceLocator locator,
    SourceStat stat,
    CancellationToken cancellation,
  ) async {
    final book = entry.document;
    if (book.format != DocumentFormat.cbz &&
        book.format != DocumentFormat.epub) {
      return;
    }
    if (book.isReflowableEpub) return;
    final target = CompanionTarget(
      source: binding.source,
      locator: locator,
      label: binding.source.displayName,
    );
    if (!storage.supports(target) ||
        !binding.source.capabilities.randomAccess) {
      return;
    }
    binding.check(cancellation);
    final state = catalog.editorialState(book.id);
    if (state.heads.isNotEmpty || catalog.editorialDraft(book.id) != null) {
      return;
    }
    final fields = catalog.libraryEditorialFields(book.id);
    final location = await storage.locate(target, cancellation);
    if (location.stamp != companionSourceStamp(stat)) return;
    final bundle = await storage.read(location, cancellation);
    final head = bundle.heads.singleOrNull;
    if (head == null || !head.identity.isSampled) return;

    final pages = catalog.pagesForDocument(book.id);
    final CompanionProbeResult verified;
    try {
      verified = await _probe.inspect(
        registry: registry,
        target: target,
        document: book,
        pages: pages,
        cancellation: cancellation,
      );
    } on CompanionProbeLimitException {
      return;
    }
    binding.check(cancellation);
    if (verified.location.stamp != location.stamp) return;
    bundle.verify(verified.identity);
    final snapshot = head.forPages(pages);
    final current = catalog.findRemote(binding.source.id, locator);
    if (current == null ||
        current.document.id != book.id ||
        current.document.fingerprint != book.fingerprint ||
        current.replica?.id != entry.replica?.id ||
        current.publication.id != entry.publication.id ||
        current.series.id != entry.series.id ||
        catalog.editorialState(book.id).revision != state.revision ||
        catalog.editorialDraft(book.id) != null) {
      return;
    }
    final currentFields = catalog.libraryEditorialFields(book.id);
    if (fields.entries.any(
      (field) => currentFields[field.key] != field.value,
    )) {
      return;
    }
    final metadata = {
      for (final field in snapshot.metadata.entries)
        if (switch (field.key) {
          EditorialField.seriesTitle ||
          EditorialField.originalTitle ||
          EditorialField.writer ||
          EditorialField.seriesSummary => field.value == fields[field.key],
          EditorialField.title =>
            field.value != null && !current.publication.hasDisplayTitle,
          EditorialField.number =>
            fields[field.key] == null || field.value == fields[field.key],
          EditorialField.edition => !current.editionIsManual,
          _ => true,
        })
          field.key: field.value,
    };
    if (metadata.isEmpty && !snapshot.overridesChapters) return;
    catalog.saveEditorial(
      book.id,
      snapshot.copyWith(
        metadata: metadata,
        provenance: {
          for (final field in metadata.keys)
            field:
                snapshot.provenance[field] ??
                'manjian-sidecar:${head.revision}',
        },
      ),
      actor: 'manjian-sidecar-${generateUuidV4()}',
      expectedRevision: state.revision,
      expectedLibraryFields: fields,
      libraryChanges: {
        for (final field in metadata.entries)
          if (field.key.hasLibraryField && field.value != fields[field.key])
            field.key: field.value,
      },
      automaticMetadata: true,
    );
  }

  List<CompanionTarget> targets(EditorialSession session) {
    if (!session.documentIsCurrent) return const [];
    final result = <String, CompanionTarget>{};
    for (final replica in documents.replicasForDocument(session.id)) {
      if (!registry.contains(replica.sourceId)) continue;
      final source = registry.require(replica.sourceId);
      final target = CompanionTarget(
        source: source,
        locator: replica.locator,
        label: replica.kind == DocumentReplicaKind.managedLocal
            ? tr('漫笺本机副本')
            : source.displayName,
      );
      if (storage.supports(target)) result[target.key] = target;
    }
    if (registry.contains(const SourceId('local'))) {
      final source = registry.require(const SourceId('local'));
      for (final path in session.entry.originLocations) {
        if (!p.isAbsolute(path) ||
            p.isRootRelative(path) ||
            path.contains('\u0000') ||
            LocalFileAccess.isAndroidSelection(path)) {
          continue;
        }
        final target = CompanionTarget(
          source: source,
          locator: SourceLocator(path),
          label: tr('本地原始位置'),
          origin: true,
        );
        result.putIfAbsent(target.key, () => target);
      }
    }
    return result.values.toList();
  }

  String _libraryFields(EditorialSession session) => companionCanonical({
    for (final entry in catalog.libraryEditorialFields(session.id).entries)
      entry.key.name: entry.value,
  });

  void _check(
    EditorialSession session, {
    String? fields,
    String? draft,
    String? revision,
    bool saved = false,
  }) {
    if (!identical(session.catalog, catalog) ||
        !session.documentIsCurrent ||
        (revision != null && session.state.revision != revision) ||
        catalog.editorialState(session.id).revision != session.state.revision ||
        (draft != null &&
            draft != companionCanonical(session.history.current.toJson())) ||
        (saved && (session.dirty || session.state.hasConflicts))) {
      throw StateError(tr('书库或草稿已变化；请保存并重新打开整理器，未写入旧资料。'));
    }
    final current = _libraryFields(session);
    final expected = companionCanonical({
      for (final entry in session.expectedLibraryFields.entries)
        entry.key.name: entry.value,
    });
    if (current != expected || (fields != null && fields != current)) {
      throw StateError(tr('共享系列或卷册资料已变化，请重新载入。'));
    }
  }

  Future<T> _exclusive<T>(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken cancellation,
    Future<T> Function(CancellationToken) operation,
  ) async {
    // A location is exclusive even when two different book windows select it.
    if (!_active.add(target.key)) throw StateError(tr('此文件位置已有任务。'));
    final linked = CancellationController();
    final removeUser = cancellation.onCancel(linked.cancel);
    final source = target.source;
    final removeSession = source is SessionBoundSource
        ? (source as SessionBoundSource).session.cancellation.onCancel(
            linked.cancel,
          )
        : () {};
    final changes = registry.changes.listen((_) {
      if (!registry.contains(source.id) ||
          !identical(registry.require(source.id), source)) {
        linked.cancel();
      }
    });
    try {
      SourceBinding(registry, source).check(linked.token);
      return await operation(linked.token);
    } finally {
      removeUser();
      removeSession();
      _active.remove(target.key);
      await changes.cancel();
    }
  }

  Future<VerifiedCompanionFile> _inspect(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token,
    void Function(String)? progress,
  ) async {
    _check(session);
    if (!session.canAnchorPages) throw StateError(tr('请先打开漫画，验证页面映射。'));
    final result = await _probe.inspect(
      registry: registry,
      target: target,
      document: session.entry.document,
      pages: session.document.documentPages,
      cancellation: token,
      onProgress: progress,
    );
    _check(session);
    return VerifiedCompanionFile(
      result.location,
      result.identity,
      sampledBytes: result.reservedBytes,
      sampleRequests: result.requests,
    );
  }

  Future<VerifiedCompanionFile> _anchor(
    EditorialSession session,
    CancellationToken token,
    void Function(String)? progress,
  ) async {
    final registered =
        targets(session).where((target) => !target.origin).toList()
          ..sort((a, b) => (a.local ? 0 : 1).compareTo(b.local ? 0 : 1));
    for (final target in registered) {
      try {
        final inspected = await _inspect(session, target, token, progress);
        _check(session);
        _evidence.remember(session.id, inspected.identity);
        return inspected;
      } on SourceException catch (error) {
        if (error.kind != SourceErrorKind.notFound) rethrow;
      }
    }
    throw StateError(tr('没有可抽样的既有副本；不能只凭书名或页数建立关联。'));
  }

  Future<VerifiedCompanionFile> _verifiedTarget(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token,
    void Function(String)? progress,
  ) async {
    final known = _evidence.sample(session.id, session.document.fingerprint);
    final original = known == null
        ? await _anchor(session, token, progress)
        : null;
    final baseline = known ?? original!.identity;
    if (original?.location.target.key != target.key) {
      final location = await previewLocation(session, target, token);
      if (location.bookStat.size != baseline.fileSize) {
        throw StateError(tr('文件体积与已有样本不同，未读取候选内容。'));
      }
    }
    final candidate = original?.location.target.key == target.key
        ? original!
        : await _inspect(session, target, token, progress);
    if (!baseline.sameContent(candidate.identity)) {
      throw StateError(tr('文件大小、页面索引或前两页与已有记录不符，未关联或写入。'));
    }
    return candidate;
  }

  Future<CompanionLocation> previewLocation(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token,
  ) async {
    _check(session);
    final binding = SourceBinding(registry, target.source);
    binding.check(token);
    final location = await storage.locate(target, token);
    binding.check(token);
    return location;
  }

  Future<VerifiedCompanionRead> readDetached(
    EditorialSession session,
    String text,
    CancellationToken token, {
    void Function(String)? progress,
  }) async {
    final revision = session.state.revision;
    final fields = _libraryFields(session);
    final draft = companionCanonical(session.history.current.toJson());
    final snapshot = ManjianCompanion.decode(text);
    final anchor = await _anchor(session, token, progress);
    final bundle = CompanionBundle([snapshot])..verify(anchor.identity);
    _check(session, fields: fields, draft: draft, revision: revision);
    return VerifiedCompanionRead(
      anchor,
      bundle,
      fields,
      draft,
      revision,
      detached: true,
    );
  }

  Future<VerifiedCompanionRead> read(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token, {
    void Function(String)? progress,
  }) => _exclusive(session, target, token, (token) async {
    final revision = session.state.revision;
    final fields = _libraryFields(session);
    final draft = companionCanonical(session.history.current.toJson());
    final verified = await _verifiedTarget(session, target, token, progress);
    final bundle = await storage.read(verified.location, token);
    SourceBinding(registry, target.source).check(token);
    bundle.verify(verified.identity);
    _check(session, fields: fields, draft: draft, revision: revision);
    return VerifiedCompanionRead(verified, bundle, fields, draft, revision);
  });

  Future<void> adopt(
    EditorialSession session,
    VerifiedCompanionRead read,
    ManjianCompanion chosen,
    Set<EditorialField> fields,
    bool chapters,
    CancellationToken token,
  ) async {
    if (!read.bundle.headIds.contains(chosen.revision)) {
      throw StateError(tr('请选择当前修订，不会载入已过期的外挂版本。'));
    }
    _check(
      session,
      fields: read.libraryFields,
      draft: read.draft,
      revision: read.libraryRevision,
    );
    final currentLocation = await previewLocation(
      session,
      read.file.location.target,
      token,
    );
    if (currentLocation.stamp != read.file.location.stamp ||
        currentLocation.path != read.file.location.path) {
      throw StateError(tr('漫画在审核期间变化，请重新核对。'));
    }
    if (!read.detached) {
      final latest = await storage.read(read.file.location, token);
      SourceBinding(registry, read.file.location.target.source).check(token);
      latest.verify(read.file.identity);
      if (!_sameSet(latest.headIds, read.bundle.headIds)) {
        throw StateError(tr('外挂资料在审核期间变化，请重新读取。'));
      }
    }
    final proposed = chosen.forPages(session.document.documentPages);
    if (fields.any((field) => !proposed.metadata.containsKey(field))) {
      throw StateError(tr('选择了不属于此快照的字段。'));
    }
    _check(
      session,
      fields: read.libraryFields,
      draft: read.draft,
      revision: read.libraryRevision,
    );
    final current = session.history.current;
    session.history.push(
      current.copyWith(
        metadata: {
          ...current.metadata,
          for (final field in fields) field: proposed.metadata[field],
        },
        provenance: {
          ...current.provenance,
          for (final field in fields)
            field:
                proposed.provenance[field] ??
                'manjian-sidecar:${chosen.revision}',
        },
        overridesChapters: chapters ? proposed.overridesChapters : null,
        chapters: chapters ? proposed.chapters : null,
      ),
    );
  }

  EditorialContent _snapshot(EditorialSession session) =>
      session.history.current.copyWith(
        metadata: {
          for (final entry in session.displayedFields.entries)
            if (entry.value != null ||
                session.history.current.metadata.containsKey(entry.key))
              entry.key: entry.value,
        },
      );

  Future<String> publish(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token, {
    Set<String>? resolutionHeads,
    String? expectedPath,
    void Function(String)? progress,
  }) => _exclusive(session, target, token, (token) async {
    _check(session, saved: true);
    final revision = session.state.revision;
    final fields = _libraryFields(session);
    final draft = companionCanonical(session.history.current.toJson());
    final verified = await _verifiedTarget(session, target, token, progress);
    if (expectedPath != null && expectedPath != verified.location.path) {
      throw StateError(tr('漫画位置已与确认时不同，请重新预览。'));
    }
    final bundle = await storage.read(verified.location, token);
    bundle.verify(verified.identity);
    final reviewed =
        resolutionHeads != null && _sameSet(bundle.headIds, resolutionHeads);
    if (bundle.hasConflicts && !reviewed) {
      throw StateError(tr('外挂资料有并发修订。请先比较并保存，再明确确认解决分叉。'));
    }
    _check(
      session,
      saved: true,
      fields: fields,
      draft: draft,
      revision: revision,
    );
    final snapshot = ManjianCompanion.create(
      identity: verified.identity,
      documentHint: session.id.value,
      content: _snapshot(session),
      parents: bundle.headIds,
    );
    final unchanged =
        bundle.heads.length == 1 &&
        bundle.heads.single.dataDigest == snapshot.dataDigest;
    final previous = journal.latest(session.id, target);
    final knownHead =
        bundle.headIds.length == 1 &&
        previous != null &&
        bundle.headIds.contains(previous.revision);
    if (!unchanged && bundle.records.isNotEmpty && !knownHead && !reviewed) {
      throw StateError(tr('此位置有尚未确认的新修订，请先读取比较。'));
    }
    if (!unchanged && bundle.records.length >= companionMaxRevisions) {
      throw StateError(tr('外挂修订已达 64 个，请保留全部文件并人工归档旧修订。'));
    }
    if (!unchanged &&
        utf8.encode(snapshot.encode()).length +
                bundle.records.fold<int>(
                  0,
                  (sum, record) => sum + utf8.encode(record.encode()).length,
                ) >
            companionBundleMaxBytes) {
      throw StateError(tr('外挂修订总量将超过 32 MiB，未写入。'));
    }
    final output = unchanged ? bundle.heads.single : snapshot;
    final filename = unchanged
        ? (bundle.names[output.revision] ??
              companionRevisionName(verified.location.name, output.revision))
        : bundle.records.isEmpty
        ? '${verified.location.name}$companionSuffix'
        : companionRevisionName(verified.location.name, output.revision);
    final operation = journal.prepare(
      id: session.id,
      location: verified.location,
      snapshot: output,
      libraryRevision: session.state.revision,
      libraryFields: fields,
      filename: filename,
    );
    if (unchanged) {
      journal.mark(operation.operation, 'verified');
      return tr('外挂资料已包含当前内容，无需重复写入。');
    }
    return _send(session, verified, operation, token, progress);
  });

  Future<String> retry(
    EditorialSession session,
    CompanionTarget target,
    CompanionPublication operation,
    CancellationToken token, {
    void Function(String)? progress,
  }) => _exclusive(session, target, token, (token) async {
    _check(session, saved: true);
    if (operation.data['document_id'] != session.id.value ||
        operation.data['source_id'] != target.source.id.value ||
        operation.data['locator'] != target.locator.value) {
      throw StateError(tr('发布任务不属于当前文件位置。'));
    }
    if (operation.verificationKind != 'sampled-v1') {
      throw StateError(tr('旧任务使用整文件校验，已保留记录；请重新核对并发布新修订。'));
    }
    final verified = await _verifiedTarget(session, target, token, progress);
    return _send(session, verified, operation, token, progress);
  });

  Future<String> _send(
    EditorialSession session,
    VerifiedCompanionFile verified,
    CompanionPublication operation,
    CancellationToken token,
    void Function(String)? progress,
  ) async {
    final binding = SourceBinding(registry, verified.location.target.source);
    void checkSaved() => _check(
      session,
      saved: true,
      fields: operation.data['library_fields'] as String,
      revision: operation.libraryRevision,
    );
    try {
      checkSaved();
      if (!operation.snapshot.identity.sameContent(verified.identity) ||
          verified.identity.evidenceDigest !=
              operation.data['evidence_digest'] ||
          verified.location.stamp != operation.data['source_stamp'] ||
          verified.location.path != operation.data['comic_path']) {
        throw StateError(tr('上次发布后漫画或书库已变化，请核对后写入新修订。'));
      }
      final latest = await storage.read(verified.location, token);
      binding.check(token);
      latest.verify(verified.identity);
      checkSaved();
      if (latest.records.any(
        (record) => record.revision == operation.revision,
      )) {
        final current =
            latest.headIds.length == 1 &&
            latest.headIds.contains(operation.revision);
        journal.mark(operation.operation, current ? 'verified' : 'conflict');
        return current ? tr('已核对上次发布成功，无需重新上传。') : tr('上次已发布，但有后续或并发修订，请比较。');
      }
      if (!_sameSet(latest.headIds, operation.parents)) {
        journal.mark(operation.operation, 'conflict', tr('远端修订已变化。'));
        throw StateError(tr('另一处已经修改外挂资料，未用旧快照覆盖。'));
      }
      checkSaved();
      journal.mark(operation.operation, 'publishing');
      progress?.call(tr('正在写入并回读外挂资料…'));
      await storage.create(
        verified.location,
        operation.filename,
        operation.data['payload'] as String,
        token,
      );
      binding.check(token);
      final confirmed = await storage.read(verified.location, token);
      binding.check(token);
      confirmed.verify(verified.identity);
      checkSaved();
      final soleHead =
          confirmed.headIds.length == 1 &&
          confirmed.headIds.contains(operation.revision);
      journal.mark(operation.operation, soleHead ? 'verified' : 'conflict');
      return soleHead
          ? trf('已写入并回读验证：{filename}', {'filename': operation.filename})
          : tr('新修订已保留，但有并发修改，请比较；没有覆盖旧文件。');
    } catch (_) {
      if (journal.find(operation.operation)?.state != 'conflict') {
        journal.mark(
          operation.operation,
          'failed',
          tr('任务未完成或结果待核对；原漫画与已有外挂文件未被覆盖。'),
        );
      }
      rethrow;
    }
  }

  Future<CompanionLinkReview> previewLink(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token, {
    void Function(String)? progress,
  }) => _exclusive(session, target, token, (token) async {
    final revision = session.state.revision;
    final fields = _libraryFields(session);
    final draft = companionCanonical(session.history.current.toJson());
    final verified = await _verifiedTarget(session, target, token, progress);
    _check(session, revision: revision, fields: fields, draft: draft);
    return CompanionLinkReview._(session.id, verified, revision, fields, draft);
  });

  /// No repeated body reads after confirmation: recheck the source stamp and
  /// the exact library state that produced this review, then attach a replica.
  Future<void> confirmLink(
    EditorialSession session,
    CompanionLinkReview review,
    CancellationToken token,
  ) => _exclusive(session, review.file.location.target, token, (token) async {
    if (review.documentId != session.id) throw StateError(tr('关联审核不属于当前书目。'));
    final verified = review.file;
    final target = verified.location.target;
    final binding = SourceBinding(registry, target.source);
    final after = await storage.locate(target, token);
    binding.check(token);
    if (after.stamp != verified.location.stamp ||
        after.path != verified.location.path) {
      throw StateError(tr('候选文件已变化，未关联。'));
    }
    database.execute('SAVEPOINT companion_link');
    var changed = false;
    try {
      _check(
        session,
        fields: review.fields,
        revision: review.revision,
        draft: review.draft,
      );
      if (companionDigest(
            companionPageMap(catalog.pagesForDocument(session.id)),
          ) !=
          verified.identity.pageMapDigest) {
        throw StateError(tr('书库页面映射已变化，未迁移批注。'));
      }
      final existing = database.select(
        '''SELECT document_id FROM document_replicas
        WHERE source_id=? AND location=?''',
        [target.source.id.value, target.locator.value],
      );
      if (existing.any((row) => row['document_id'] != session.id.value)) {
        throw StateError(tr('此位置已有独立书库记录；不会自动合并或删除其笔记。'));
      }
      if (existing.isEmpty) {
        binding.check(token);
        documents.saveReplica(
          DocumentReplica(
            id: DocumentReplicaId(generateUuidV4()),
            documentId: session.id,
            sourceId: target.source.id,
            locator: target.locator,
            kind: target.local
                ? DocumentReplicaKind.local
                : DocumentReplicaKind.remote,
            fingerprint: session.document.fingerprint,
          ),
        );
        changed = true;
      }
      database.execute('RELEASE companion_link');
    } catch (_) {
      database.execute('ROLLBACK TO companion_link');
      database.execute('RELEASE companion_link');
      rethrow;
    }
    if (changed) catalog.organizationDidChange();
  });

  /// Retained for explicit programmatic operations/tests. UI uses previewLink
  /// and confirmLink separately so the actual evidence is shown before saving.
  Future<void> link(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token, {
    void Function(String)? progress,
  }) async {
    final review = await previewLink(
      session,
      target,
      token,
      progress: progress,
    );
    await confirmLink(session, review, token);
  }
}

final class VerifiedCompanionFile {
  const VerifiedCompanionFile(
    this.location,
    this.identity, {
    this.sampledBytes = 0,
    this.sampleRequests = 0,
  });
  final CompanionLocation location;
  final CompanionIdentity identity;
  final int sampledBytes, sampleRequests;
}

final class CompanionLinkReview {
  const CompanionLinkReview._(
    this.documentId,
    this.file,
    this.revision,
    this.fields,
    this.draft,
  );
  final DocumentId documentId;
  final VerifiedCompanionFile file;
  final String revision, fields, draft;
}

final class VerifiedCompanionRead {
  const VerifiedCompanionRead(
    this.file,
    this.bundle,
    this.libraryFields,
    this.draft,
    this.libraryRevision, {
    this.detached = false,
  });
  final VerifiedCompanionFile file;
  final CompanionBundle bundle;
  final String libraryFields, draft, libraryRevision;
  final bool detached;
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);
