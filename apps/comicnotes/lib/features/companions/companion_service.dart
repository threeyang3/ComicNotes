import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../editorial/editorial_session.dart';
import 'companion_journal.dart';
import 'companion_model.dart';
import 'companion_storage.dart';

/// A per-library composition attachment, not a process-wide account or DB.
/// No timers, network tasks or credential copies are created at registration.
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
  final _active = <String>{};
  static final _libraries = Expando<CompanionEnvironment>();
  static void attach(CompanionEnvironment environment) =>
      _libraries[environment.catalog] = environment;
  static CompanionEnvironment? forCatalog(SqliteLibraryCatalog catalog) =>
      _libraries[catalog];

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
            ? '漫笺本机副本'
            : source.displayName,
      );
      if (storage.supports(target)) result[target.key] = target;
    }
    if (registry.contains(const SourceId('local'))) {
      final source = registry.require(const SourceId('local'));
      for (final path in session.entry.originLocations) {
        if (!path.startsWith('/')) continue;
        final target = CompanionTarget(
          source: source,
          locator: SourceLocator(path),
          label: '本地原始位置',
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
        (fields != null && fields != _libraryFields(session)) ||
        (draft != null &&
            draft != companionCanonical(session.history.current.toJson())) ||
        (saved && (session.dirty || session.state.hasConflicts))) {
      throw StateError('书库或草稿已变化；请保存并重新打开整理器，未写入旧资料。');
    }
    final currentFields = catalog.libraryEditorialFields(session.id);
    if (companionCanonical({
          for (final f in currentFields.entries) f.key.name: f.value,
        }) !=
        companionCanonical({
          for (final f in session.expectedLibraryFields.entries)
            f.key.name: f.value,
        })) {
      throw StateError('共享系列或卷册资料已变化，请重新载入。');
    }
  }

  Future<T> _exclusive<T>(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken cancellation,
    Future<T> Function(CancellationToken) operation,
  ) async {
    final key = '${session.id.value}\n${target.key}';
    if (!_active.add(key)) throw StateError('此文件位置已有任务。');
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
      _active.remove(key);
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
    if (!session.canAnchorPages) {
      throw StateError('请先打开漫画，验证完整页面映射。');
    }
    final binding = SourceBinding(registry, target.source);
    binding.check(token);
    final location = await storage.locate(target, token);
    binding.check(token);
    final input = await target.source.openRandomAccess(
      target.locator,
      cancellation: token,
    );
    var ownsInput = true;
    ComicDocument? opened;
    try {
      if (input is VersionedRandomAccessDataSource) {
        await input.contentRevision();
      }
      final size = await input.length();
      if (size != location.bookStat.size || size <= 0) {
        throw StateError('漫画文件长度无法核实。');
      }
      final digest = _DigestSink();
      final hasher = sha256.startChunkedConversion(digest);
      for (var offset = 0; offset < size;) {
        binding.check(token);
        final bytes = await input.readExact(
          offset,
          math.min(1024 * 1024, size - offset),
          cancellation: token,
        );
        hasher.add(bytes);
        offset += bytes.length;
        progress?.call('正在核验文件内容 · ${(100 * offset / size).floor()}%');
        await Future<void>.delayed(Duration.zero);
      }
      hasher.close();
      binding.check(token);
      ownsInput = false; // DocumentFactory owns the source, including failure.
      opened = await factory.open(
        document: session.entry.document,
        source: input,
        pageMap: session.document.documentPages,
      );
      binding.check(token);
      if (opened.fingerprint != session.document.fingerprint ||
          opened.pageCount != session.document.pageCount ||
          companionDigest(companionPageMap(opened.documentPages)) !=
              companionDigest(
                companionPageMap(session.document.documentPages),
              )) {
        throw StateError('候选文件的内容或页面映射与书库不一致。');
      }
      String? pageDigest;
      final known = _knownIdentity(session);
      if (session.entry.document.format == DocumentFormat.cbz &&
          known?.fileSha256 == digest.value.toString()) {
        pageDigest = known?.pageContentDigest;
      } else if (session.entry.document.format == DocumentFormat.cbz) {
        final pages = _DigestSink();
        final pageHash = sha256.startChunkedConversion(pages);
        for (var index = 0; index < opened.pageCount; index++) {
          binding.check(token);
          final bytes = await opened.readPage(index);
          pageHash.add(
            utf8.encode('$index:${bytes.length}:${sha256.convert(bytes)}\n'),
          );
          progress?.call('正在核验页面 · ${index + 1}/${opened.pageCount}');
          await Future<void>.delayed(Duration.zero);
        }
        pageHash.close();
        pageDigest = pages.value.toString();
      }
      final after = await storage.locate(target, token);
      binding.check(token);
      if (after.stamp != location.stamp || after.path != location.path) {
        throw StateError('漫画在内容核验期间发生变化。');
      }
      _check(session);
      return VerifiedCompanionFile(
        location,
        CompanionIdentity(
          format: session.entry.document.format.name,
          fingerprint: opened.fingerprint,
          pageCount: opened.pageCount,
          pageMapDigest: companionDigest(
            companionPageMap(opened.documentPages),
          ),
          fileSha256: digest.value.toString(),
          pageContentDigest: pageDigest,
        ),
      );
    } finally {
      if (opened != null) {
        await opened.close();
      } else if (ownsInput) {
        await input.close();
      }
    }
  }

  CompanionIdentity? _knownIdentity(EditorialSession session) {
    final rows = database.select(
      '''SELECT identity_json
      FROM document_companion_identities WHERE document_id=? AND fingerprint=?''',
      [session.id.value, session.document.fingerprint],
    );
    return rows.isEmpty
        ? null
        : CompanionIdentity.fromJson(
            jsonDecode(rows.single['identity_json'] as String),
          );
  }

  void _rememberIdentity(EditorialSession session, CompanionIdentity identity) {
    _check(session);
    final existing = _knownIdentity(session);
    if (existing != null && !existing.sameContent(identity)) {
      throw StateError('既有强校验档案与当前文件不同，不能把新内容当作原漫画。');
    }
    // Never overwrite established proof. A missing old replica can later be
    // replaced by a candidate verified against this library-owned identity.
    database.execute(
      '''INSERT OR IGNORE INTO document_companion_identities
      (document_id,fingerprint,identity_json,verified_at) VALUES (?,?,?,?)''',
      [
        session.id.value,
        session.document.fingerprint,
        companionCanonical(identity.toJson()),
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
  }

  Future<VerifiedCompanionFile> _anchor(
    EditorialSession session,
    CancellationToken token,
    void Function(String)? progress,
  ) async {
    final registered = targets(
      session,
    ).where((target) => !target.origin).toList();
    registered.sort((a, b) => (a.local ? 0 : 1).compareTo(b.local ? 0 : 1));
    for (final target in registered) {
      try {
        final inspected = await _inspect(session, target, token, progress);
        _rememberIdentity(session, inspected.identity);
        return inspected;
      } on SourceException catch (error) {
        if (error.kind != SourceErrorKind.notFound) rethrow;
      }
    }
    throw StateError('没有可核验的既有漫画副本；不能只凭文件名建立关联。');
  }

  Future<VerifiedCompanionFile> _verifiedTarget(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token,
    void Function(String)? progress,
  ) async {
    final known = _knownIdentity(session);
    final original = known == null
        ? await _anchor(session, token, progress)
        : null;
    final candidate = original?.location.target.key == target.key
        ? original!
        : await _inspect(session, target, token, progress);
    if (!(known ?? original!.identity).sameContent(candidate.identity)) {
      throw StateError('候选与既有副本不是同一内容，禁止关联或写入外挂资料。');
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
    final bundle = CompanionBundle([snapshot]);
    bundle.verify(anchor.identity);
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
      throw StateError('请选择当前修订，不会载入已过期的外挂版本。');
    }
    _check(
      session,
      fields: read.libraryFields,
      draft: read.draft,
      revision: read.libraryRevision,
    );
    if (read.detached) {
      final current = await previewLocation(
        session,
        read.file.location.target,
        token,
      );
      if (current.stamp != read.file.location.stamp) {
        throw StateError('漫画在审核期间变化，请重新核对。');
      }
    } else {
      final latest = await storage.read(read.file.location, token);
      SourceBinding(registry, read.file.location.target.source).check(token);
      latest.verify(read.file.identity);
      if (!_sameSet(latest.headIds, read.bundle.headIds)) {
        throw StateError('外挂资料在审核期间变化，请重新读取。');
      }
    }
    final proposed = chosen.forPages(session.document.documentPages);
    if (fields.any((f) => !proposed.metadata.containsKey(f))) {
      throw StateError('选择了不属于此快照的字段。');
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

  /// A snapshot contains public metadata, including inherited file values,
  /// but has no private reading state. Null overrides are deliberate clears.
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
      throw StateError('漫画位置已与确认时不同，请重新预览。');
    }
    final bundle = await storage.read(verified.location, token);
    bundle.verify(verified.identity);
    final reviewed =
        resolutionHeads != null && _sameSet(bundle.headIds, resolutionHeads);
    if (bundle.hasConflicts && !reviewed) {
      throw StateError('外挂资料有并发修订。请先比较并保存选定结果，再明确确认解决分叉。');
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
      throw StateError('此位置有尚未确认的新外挂修订。请先读取比较，再明确确认使用已保存书库内容更新。');
    }
    if (!unchanged && bundle.records.length >= companionMaxRevisions) {
      throw StateError('外挂修订已达 64 个，未创建超限文件。请保留全部文件并人工归档旧修订。');
    }
    if (!unchanged &&
        utf8.encode(snapshot.encode()).length +
                bundle.records.fold<int>(
                  0,
                  (sum, record) => sum + utf8.encode(record.encode()).length,
                ) >
            companionBundleMaxBytes) {
      throw StateError('外挂修订总量将超过 32 MiB，未写入。请先人工归档旧修订。');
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
      return '外挂资料已包含当前内容，无需重复写入。';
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
      throw StateError('发布任务不属于当前文件位置。');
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
    final target = verified.location.target;
    final binding = SourceBinding(registry, target.source);
    try {
      _check(
        session,
        saved: true,
        fields: operation.data['library_fields'] as String,
        revision: operation.libraryRevision,
      );
      if (session.state.revision != operation.libraryRevision ||
          verified.identity.fileSha256 != operation.data['file_sha256'] ||
          verified.location.stamp != operation.data['source_stamp'] ||
          verified.location.path != operation.data['comic_path']) {
        throw StateError('上次发布后漫画或书库已变化，请核对后写入新修订。');
      }
      final latest = await storage.read(verified.location, token);
      binding.check(token);
      latest.verify(verified.identity);
      _check(
        session,
        saved: true,
        fields: operation.data['library_fields'] as String,
        revision: operation.libraryRevision,
      );
      if (latest.records.any((r) => r.revision == operation.revision)) {
        final current =
            latest.headIds.length == 1 &&
            latest.headIds.contains(operation.revision);
        journal.mark(operation.operation, current ? 'verified' : 'conflict');
        return current ? '已核对上次发布成功，无需重新上传。' : '上次已发布，但有后续或并发修订，请比较。';
      }
      if (!_sameSet(latest.headIds, operation.parents)) {
        journal.mark(operation.operation, 'conflict', '远端修订已变化。');
        throw StateError('另一处已经修改外挂资料，未用旧快照覆盖。');
      }
      _check(
        session,
        saved: true,
        fields: operation.data['library_fields'] as String,
        revision: operation.libraryRevision,
      );
      journal.mark(operation.operation, 'publishing');
      progress?.call('正在写入并回读外挂资料…');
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
      _check(
        session,
        saved: true,
        fields: operation.data['library_fields'] as String,
        revision: operation.libraryRevision,
      );
      final soleHead =
          confirmed.headIds.length == 1 &&
          confirmed.headIds.contains(operation.revision);
      journal.mark(operation.operation, soleHead ? 'verified' : 'conflict');
      return soleHead
          ? '已写入并回读验证：${operation.filename}'
          : '新修订已保留，但检测到并发修改，请比较；没有覆盖旧文件。';
    } catch (_) {
      if (journal.find(operation.operation)?.state != 'conflict') {
        journal.mark(
          operation.operation,
          'failed',
          '任务未完成或结果待核对；原漫画与已有外挂文件未被覆盖。',
        );
      }
      rethrow;
    }
  }

  /// Explicitly attach a selected, externally uploaded file to the SAME book.
  /// New sources are replicas, never new document/page/annotation identities.
  Future<void> link(
    EditorialSession session,
    CompanionTarget target,
    CancellationToken token, {
    void Function(String)? progress,
  }) => _exclusive(session, target, token, (token) async {
    final revision = session.state.revision;
    final fields = _libraryFields(session);
    final verified = await _verifiedTarget(session, target, token, progress);
    final binding = SourceBinding(registry, target.source);
    binding.check(token);
    final after = await storage.locate(target, token);
    binding.check(token);
    if (after.stamp != verified.location.stamp) {
      throw StateError('候选文件已变化，未关联。');
    }
    database.execute('SAVEPOINT companion_link');
    var changed = false;
    try {
      _check(session, fields: fields, revision: revision);
      final current = catalog.pagesForDocument(session.id);
      if (companionDigest(companionPageMap(current)) !=
          verified.identity.pageMapDigest) {
        throw StateError('书库页面映射已变化，未迁移批注。');
      }
      final existing = database.select(
        '''SELECT document_id FROM document_replicas
        WHERE source_id=? AND location=?''',
        [target.source.id.value, target.locator.value],
      );
      if (existing.any((row) => row['document_id'] != session.id.value)) {
        throw StateError('此位置已有独立书库记录；不会自动合并或删除其笔记。');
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
}

final class VerifiedCompanionFile {
  const VerifiedCompanionFile(this.location, this.identity);
  final CompanionLocation location;
  final CompanionIdentity identity;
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

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

bool _sameSet(Set<String> a, Set<String> b) =>
    a.length == b.length && a.containsAll(b);
