import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../accounts/cloud_accounts.dart' show quarkEnabled;
import '../settings/remote_folder_picker.dart';
import '../sources/source_errors.dart';
import '../sources/sources_controller.dart';

typedef RemoteFileRelocationAction = ({String label, VoidCallback run});

List<BrowseSourceInfo> localQuarkVolumeRecoveryChoices(
  LibraryEntry entry,
  SqliteLibraryCatalog catalog,
  SourcesController sources, {
  bool afterUnauthorized = false,
}) {
  final previous = entry.replica;
  if (!quarkEnabled ||
      previous == null ||
      previous.kind != DocumentReplicaKind.remote ||
      QuarkLocator.fileId(previous.locator) == null ||
      !_canRecoverQuarkVolume(entry.document) ||
      (!afterUnauthorized && sources.registry.contains(previous.sourceId))) {
    return const [];
  }
  final eligible = catalog.localQuarkRecoverySources(previous.sourceId).toSet();
  return [
    for (final source in sources.sources)
      if (eligible.contains(source.id) &&
          sources.registry.contains(source.id) &&
          sources.registry.require(source.id) is QuarkStorageSource)
        source,
  ];
}

Future<bool> offerLocalQuarkVolumeRecovery(
  BuildContext context, {
  required LibraryEntry entry,
  required SqliteLibraryCatalog catalog,
  required SourcesController sources,
  required List<BrowseSourceInfo> choices,
  required bool Function() isCurrent,
}) async {
  final selected = await showDialog<SourceId>(
    context: context,
    builder: (context) => CNDialog(
      title: Text(tr('从夸克恢复此卷')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(tr('请选择重新登录的来源。核对原卷册后即可从原进度继续阅读。')),
          const SizedBox(height: 12),
          for (final (index, source) in choices.indexed)
            ListTile(
              leading: const Icon(CupertinoIcons.cloud),
              title: Text(
                choices.length == 1
                    ? trf('核对 {name}', {'name': source.name})
                    : trf('核对 {name} · 来源 {index}', {
                        'name': source.name,
                        'index': index + 1,
                      }),
              ),
              onTap: () => Navigator.pop(context, source.id),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
      ],
    ),
  );
  if (selected == null || !context.mounted || !isCurrent()) return false;
  final previous = entry.replica!;
  if (!sources.registry.contains(selected)) return false;
  final binding = SourceBinding(
    sources.registry,
    sources.registry.require(selected),
  );
  final result = await showDialog<_IndexedRelocationResult>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => _IndexedRelocationDialog(
      route: ModalRoute.of(dialogContext)!,
      title: tr('正在恢复夸克卷册'),
      message: tr('正在核对原卷册的页数和文件版本…'),
      verify: (cancellation, dialogIsCurrent) async =>
          await verifyLocalQuarkVolumeRecovery(
            catalog: catalog,
            inspector: sources.importer.inspector,
            binding: binding,
            document: entry.document,
            previous: previous,
            cancellation: cancellation,
            isCurrent: () =>
                context.mounted && dialogIsCurrent() && isCurrent(),
          )
          ? _IndexedRelocationResult.applied
          : _IndexedRelocationResult.fallback,
    ),
  );
  if (result == _IndexedRelocationResult.fallback &&
      context.mounted &&
      isCurrent()) {
    cnShowNotice(
      context,
      CNNotice(
        title: tr('未能核验到原卷册，请检查选中的夸克来源和原文件。'),
        kind: CNNoticeKind.warning,
      ),
      replaceCurrent: true,
    );
  }
  return result == _IndexedRelocationResult.applied;
}

bool _canRecoverQuarkVolume(Document document) =>
    (document.format == DocumentFormat.cbz ||
        document.format == DocumentFormat.epub) &&
    _canVerify(document);

Future<bool> verifyLocalQuarkVolumeRecovery({
  required SqliteLibraryCatalog catalog,
  required DocumentInspector inspector,
  required SourceBinding binding,
  required Document document,
  required DocumentReplica previous,
  required CancellationToken cancellation,
  required bool Function() isCurrent,
}) async {
  if (!quarkEnabled ||
      !isCurrent() ||
      !_canRecoverQuarkVolume(document) ||
      previous.kind != DocumentReplicaKind.remote ||
      previous.documentId != document.id ||
      QuarkLocator.fileId(previous.locator) == null ||
      binding.source is! QuarkStorageSource ||
      !catalog
          .localQuarkRecoverySources(previous.sourceId)
          .contains(binding.source.id)) {
    return false;
  }
  final before = await _statOrMissing(binding, previous.locator, cancellation);
  if (before == null ||
      before.locator != previous.locator ||
      before.kind != SourceEntryKind.file ||
      remoteDocumentFormat(before.name ?? '') != document.format ||
      !_hasVersionEvidence(before)) {
    return false;
  }
  if (!await _matchesOriginal(
    inspector: inspector,
    binding: binding,
    document: document,
    before: before,
    cancellation: cancellation,
  )) {
    return false;
  }
  final after = await _statOrMissing(binding, previous.locator, cancellation);
  if (after == null || !_sameEvidence(before, after) || !isCurrent()) {
    return false;
  }
  return catalog.recoverLocalQuarkReplica(
    previous: previous,
    verified: document,
    destinationSourceId: binding.source.id,
    destination: after,
    beforeCommit: () => binding.check(cancellation),
  );
}

bool canRelocateMissingRemote(
  LibraryEntry entry,
  LibraryCatalog catalog,
  SourcesController? sources,
) => _canRelocateReplica(entry.replica, catalog, sources);

bool canManuallyRelocateRemote(
  LibraryEntry entry,
  LibraryCatalog catalog,
  SourcesController? sources, {
  DocumentReplica? replica,
}) {
  final candidate = replica ?? entry.replica;
  return candidate?.documentId == entry.document.id &&
      _canVerify(entry.document) &&
      _canRelocateReplica(candidate, catalog, sources);
}

bool _canRelocateReplica(
  DocumentReplica? replica,
  LibraryCatalog catalog,
  SourcesController? sources,
) {
  if (catalog is! SqliteLibraryCatalog ||
      sources == null ||
      replica == null ||
      replica.kind != DocumentReplicaKind.remote ||
      !sources.registry.contains(replica.sourceId)) {
    return false;
  }
  final source = sources.registry.require(replica.sourceId);
  final inner = source is SessionStorageSource ? source.inner : source;
  return inner is BaiduNetdiskStorageSource || inner is QuarkStorageSource;
}

/// Returns null if the failure is unrelated to a missing supported cloud file.
Future<bool?> offerRemoteFileRelocation(
  BuildContext context, {
  required LibraryEntry entry,
  required SqliteLibraryCatalog catalog,
  required SourcesController sources,
  required Object error,
  required bool Function() isCurrent,
  List<SourceEntry> Function()? indexedCandidates,
}) async {
  if (error is! SourceException ||
      error.kind != SourceErrorKind.notFound ||
      !_canRelocateReplica(entry.replica, catalog, sources)) {
    return null;
  }
  final previous = entry.replica!;
  final binding = SourceBinding(
    sources.registry,
    sources.registry.require(previous.sourceId),
  );
  final provider = binding.source is QuarkStorageSource
      ? tr('夸克网盘')
      : tr('百度网盘');
  // Even a replica saved as missing may have since been restored.
  try {
    if (await _statOrMissing(binding, previous.locator) != null) return null;
  } on SourceException {
    return null;
  }
  if (!context.mounted || !isCurrent()) return false;
  final document = entry.document;
  if (!_canVerify(document)) {
    await showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(trf('找不到{provider}原文件', {'provider': provider})),
        content: Text(tr('这条书库记录缺少可核对的原文件版本，暂时无法恢复阅读。原有阅读记录和笔记仍保留。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('完成')),
          ),
        ],
      ),
    );
    return false;
  }
  var indexedFiles = const <SourceEntry>[];
  try {
    indexedFiles = indexedCandidates?.call() ?? indexedFiles;
  } catch (_) {
    // A directory index read failure still permits choosing a file directly.
  }
  if (indexedFiles.isNotEmpty) {
    final result = await showDialog<_IndexedRelocationResult>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _IndexedRelocationDialog(
        route: ModalRoute.of(dialogContext)!,
        verify: (cancellation, dialogIsCurrent) => _relocateFromIndex(
          catalog: catalog,
          inspector: sources.importer.inspector,
          binding: binding,
          document: document,
          previous: previous,
          indexedFiles: indexedFiles,
          cancellation: cancellation,
          isCurrent: () => context.mounted && dialogIsCurrent() && isCurrent(),
        ),
      ),
    );
    if (result == _IndexedRelocationResult.applied) return true;
    if (result == _IndexedRelocationResult.restored) {
      return previous.availability == DocumentAvailability.available
          ? true
          : null;
    }
    if (result != _IndexedRelocationResult.fallback ||
        !context.mounted ||
        !isCurrent()) {
      return false;
    }
  }
  final choose = await showDialog<bool>(
    context: context,
    builder: (context) => CNDialog(
      title: Text(trf('找不到{provider}原文件', {'provider': provider})),
      content: Text(tr('如果漫画移到了别处，请选择它现在所在的文件夹。核对原文件后即可继续阅读。')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr('选择新文件夹…')),
        ),
      ],
    ),
  );
  if (choose != true || !context.mounted || !isCurrent()) return false;
  return _chooseRemoteFileRelocation(
    context,
    catalog: catalog,
    sources: sources,
    document: document,
    previous: previous,
    binding: binding,
    isCurrent: isCurrent,
  );
}

/// Lets the user select a replacement even when the original still opens.
Future<bool> chooseRemoteFileRelocation(
  BuildContext context, {
  required LibraryEntry entry,
  required SqliteLibraryCatalog catalog,
  required SourcesController sources,
  required bool Function() isCurrent,
  DocumentReplica? replica,
}) async {
  if (!context.mounted ||
      !isCurrent() ||
      !canManuallyRelocateRemote(entry, catalog, sources, replica: replica)) {
    return false;
  }
  final previous = (replica ?? entry.replica)!;
  return _chooseRemoteFileRelocation(
    context,
    catalog: catalog,
    sources: sources,
    document: entry.document,
    previous: previous,
    binding: SourceBinding(
      sources.registry,
      sources.registry.require(previous.sourceId),
    ),
    isCurrent: isCurrent,
  );
}

Future<bool> _chooseRemoteFileRelocation(
  BuildContext context, {
  required SqliteLibraryCatalog catalog,
  required SourcesController sources,
  required Document document,
  required DocumentReplica previous,
  required SourceBinding binding,
  required bool Function() isCurrent,
}) async {
  final provider = binding.source is QuarkStorageSource
      ? tr('夸克网盘')
      : tr('百度网盘');
  final folder = await chooseRemoteFolder(
    context,
    sources: sources,
    title: tr('选择漫画所在文件夹'),
    provider: provider,
    accepts: (sourceId) => sourceId == previous.sourceId,
  );
  if (folder == null || !context.mounted || !isCurrent()) return false;
  if (!identical(folder.binding.source, binding.source)) {
    cnShowNotice(
      context,
      CNNotice(
        title: trf('{provider}连接已更新，请重试。', {'provider': provider}),
        kind: CNNoticeKind.warning,
      ),
      replaceCurrent: true,
    );
    return false;
  }
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => _RemoteRelocationDialog(
          folder: folder,
          document: document,
          originalLocator: previous.locator,
          onSelect: (file, cancellation) => _verifyAndRelocate(
            catalog: catalog,
            inspector: sources.importer.inspector,
            binding: folder.binding,
            document: document,
            previous: previous,
            file: file,
            cancellation: cancellation,
            isCurrent: () =>
                context.mounted &&
                dialogContext.mounted &&
                ModalRoute.of(dialogContext)?.isCurrent == true &&
                isCurrent(),
          ),
        ),
      ) ??
      false;
}

bool _canVerify(Document document) => canSyncReadingProgress((
  format: document.format.name,
  fingerprint: document.fingerprint ?? '',
  pageCount: document.pageCount,
));

const _maxIndexedCandidates = 12;

enum _IndexedRelocationResult { applied, restored, fallback }

Future<_IndexedRelocationResult> _relocateFromIndex({
  required SqliteLibraryCatalog catalog,
  required DocumentInspector inspector,
  required SourceBinding binding,
  required Document document,
  required DocumentReplica previous,
  required List<SourceEntry> indexedFiles,
  required CancellationToken cancellation,
  required bool Function() isCurrent,
}) async {
  final files = <SourceLocator, SourceEntry>{};
  for (final file in indexedFiles) {
    if (!_isReplacement(file, document, previous.locator, binding.source)) {
      continue;
    }
    files.putIfAbsent(file.locator, () => file);
    if (files.length > _maxIndexedCandidates) {
      return _IndexedRelocationResult.fallback;
    }
  }
  final checked = <SourceLocator, SourceStat?>{};
  SourceStat? match;
  for (final file in files.values) {
    if (!isCurrent()) return _IndexedRelocationResult.fallback;
    final before = await _statOrMissing(binding, file.locator, cancellation);
    checked[file.locator] = before;
    if (before == null) continue;
    if (!_hasVersionEvidence(before)) return _IndexedRelocationResult.fallback;
    final ({bool matches, SourceStat stat}) proof;
    try {
      proof = await _proveRemoteFile(
        inspector: inspector,
        binding: binding,
        document: document,
        file: file,
        before: before,
        cancellation: cancellation,
      );
    } on SourceException catch (error) {
      if (error.kind != SourceErrorKind.notFound ||
          await _statOrMissing(binding, file.locator, cancellation) != null) {
        rethrow;
      }
      checked[file.locator] = null;
      continue;
    }
    checked[file.locator] = proof.stat;
    if (proof.matches) {
      if (match != null) return _IndexedRelocationResult.fallback;
      match = proof.stat;
    }
  }
  if (match == null) return _IndexedRelocationResult.fallback;

  // Recheck the complete set before committing the unique match. A previously
  // different or missing candidate may have changed during verification.
  for (final candidate in checked.entries) {
    if (!isCurrent()) return _IndexedRelocationResult.fallback;
    final current = await _statOrMissing(binding, candidate.key, cancellation);
    if (!_sameEvidence(candidate.value, current)) {
      return _IndexedRelocationResult.fallback;
    }
  }
  if (await _statOrMissing(binding, previous.locator, cancellation) != null) {
    return _IndexedRelocationResult.restored;
  }
  return _commitRemoteRelocation(
        catalog: catalog,
        binding: binding,
        document: document,
        previous: previous,
        proof: match,
        cancellation: cancellation,
        isCurrent: isCurrent,
      )
      ? _IndexedRelocationResult.applied
      : _IndexedRelocationResult.fallback;
}

Future<SourceStat?> _statOrMissing(
  SourceBinding binding,
  SourceLocator locator, [
  CancellationToken? cancellation,
]) async {
  binding.check(cancellation);
  try {
    return await binding.source.stat(locator, cancellation: cancellation);
  } on SourceException catch (error) {
    if (error.kind != SourceErrorKind.notFound) rethrow;
    return null;
  } finally {
    binding.check(cancellation);
  }
}

bool _isReplacement(
  SourceEntry file,
  Document document,
  SourceLocator originalLocator,
  StorageSource source,
) =>
    file.locator != originalLocator &&
    file.kind == SourceEntryKind.file &&
    remoteDocumentFormat(file.name) == document.format &&
    (source is QuarkStorageSource
        ? QuarkLocator.fileId(file.locator) != null
        : BaiduLocator.isFile(file.locator) &&
              LibraryRemoteReference.isFile(
                'baidu',
                file.locator.value.substring('file:'.length),
              ));

bool _hasVersionEvidence(SourceStat stat) =>
    stat.revision?.isNotEmpty == true ||
    (stat.modifiedAt != null && stat.size != null);

bool _sameEvidence(SourceStat? before, SourceStat? after) =>
    before == null || after == null
    ? before == after
    : before.locator == after.locator &&
          before.kind == after.kind &&
          before.revision == after.revision &&
          before.size == after.size &&
          before.modifiedAt == after.modifiedAt;

Future<bool> _verifyAndRelocate({
  required SqliteLibraryCatalog catalog,
  required DocumentInspector inspector,
  required SourceBinding binding,
  required Document document,
  required DocumentReplica previous,
  required SourceEntry file,
  required CancellationToken cancellation,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      !_canVerify(document) ||
      previous.kind != DocumentReplicaKind.remote ||
      previous.sourceId != binding.source.id ||
      !_isReplacement(file, document, previous.locator, binding.source)) {
    return false;
  }
  final before = await _statOrMissing(binding, file.locator, cancellation);
  if (before == null ||
      (binding.source is QuarkStorageSource && !_hasVersionEvidence(before))) {
    return false;
  }
  try {
    final proof = await _proveRemoteFile(
      inspector: inspector,
      binding: binding,
      document: document,
      file: file,
      before: before,
      cancellation: cancellation,
    );
    return proof.matches &&
        _commitRemoteRelocation(
          catalog: catalog,
          binding: binding,
          document: document,
          previous: previous,
          proof: proof.stat,
          cancellation: cancellation,
          isCurrent: isCurrent,
        );
  } on _CandidateChanged {
    return false;
  }
}

class _CandidateChanged implements Exception {
  const _CandidateChanged();
}

Future<({bool matches, SourceStat stat})> _proveRemoteFile({
  required DocumentInspector inspector,
  required SourceBinding binding,
  required Document document,
  required SourceEntry file,
  required SourceStat before,
  required CancellationToken cancellation,
}) async {
  if (before.locator != file.locator ||
      before.kind != SourceEntryKind.file ||
      (file.size != null && before.size != file.size) ||
      (file.revision != null && before.revision != file.revision)) {
    throw const _CandidateChanged();
  }
  final matches = await _matchesOriginal(
    inspector: inspector,
    binding: binding,
    document: document,
    before: before,
    cancellation: cancellation,
  );
  final after = await _statOrMissing(binding, file.locator, cancellation);
  if (after == null) {
    throw const SourceException(
      kind: SourceErrorKind.notFound,
      message: 'Candidate file disappeared during verification',
      retryable: false,
    );
  }
  if (!_sameEvidence(before, after)) throw const _CandidateChanged();
  return (matches: matches, stat: after);
}

bool _commitRemoteRelocation({
  required SqliteLibraryCatalog catalog,
  required SourceBinding binding,
  required Document document,
  required DocumentReplica previous,
  required SourceStat proof,
  required CancellationToken cancellation,
  required bool Function() isCurrent,
}) {
  binding.check(cancellation);
  if (!isCurrent()) return false;
  if (binding.source is QuarkStorageSource) {
    return catalog.relocateQuarkReplica(
      previous: previous,
      verified: document,
      destination: proof,
      beforeCommit: () => binding.check(cancellation),
    );
  }
  return catalog.relocateBaiduReplica(
    previous: previous,
    verified: document,
    location: proof.locator,
    size: proof.size,
    revision: proof.revision,
  );
}

Future<bool> _matchesOriginal({
  required DocumentInspector inspector,
  required SourceBinding binding,
  required Document document,
  required SourceStat before,
  required CancellationToken cancellation,
}) async {
  binding.check(cancellation);
  final source = await binding.source.openRandomAccess(
    before.locator,
    cancellation: cancellation,
  );
  try {
    await refreshChapterReadSource(source, cancellation: cancellation);
    binding.check(cancellation);
  } catch (_) {
    await source.close();
    rethrow;
  }
  if (document.format == DocumentFormat.pdf) {
    try {
      // The PDF reader can reuse its cache given a known hash. Hash the
      // selected source directly so a cached copy cannot validate another file.
      final digest = await sha256.bind(_fileChunks(source, cancellation)).first;
      return document.fingerprint == 'pdf-sha256:$digest';
    } finally {
      await source.close();
    }
  }
  final candidate = await inspector.inspect(
    id: document.id,
    format: document.format,
    source: CachedRandomAccessDataSource(
      _VerificationReadSource(source, cancellation),
    ),
  );
  try {
    return candidate.fingerprint == document.fingerprint &&
        candidate.pageCount == document.pageCount;
  } finally {
    await candidate.close();
  }
}

Stream<List<int>> _fileChunks(
  RandomAccessDataSource source,
  CancellationToken cancellation,
) async* {
  final size = await source.length();
  for (var offset = 0; offset < size;) {
    cancellation.throwIfCancelled();
    final length = math.min(512 * 1024, size - offset);
    final bytes = await source.readExact(
      offset,
      length,
      cancellation: cancellation,
    );
    yield bytes;
    offset += bytes.length;
  }
}

/// Carries cancellation through archive inspectors that use plain reads.
class _VerificationReadSource implements RandomAccessDataSource {
  const _VerificationReadSource(this.source, this.cancellation);

  final RandomAccessDataSource source;
  final CancellationToken cancellation;

  @override
  String get identifier => source.identifier;

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() {
    cancellation.throwIfCancelled();
    return source.length();
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) {
    cancellation.throwIfCancelled();
    final input = source;
    return input is CancellableRandomAccessDataSource
        ? input.readCancellable(offset, maxLength, cancellation: cancellation)
        : cancellation.wait(input.read(offset, maxLength));
  }

  @override
  Future<void> close() => source.close();
}

class _IndexedRelocationDialog extends StatefulWidget {
  const _IndexedRelocationDialog({
    required this.route,
    required this.verify,
    this.title,
    this.message,
  });

  final ModalRoute<_IndexedRelocationResult> route;
  final String? title, message;
  final Future<_IndexedRelocationResult> Function(
    CancellationToken,
    bool Function(),
  )
  verify;

  @override
  State<_IndexedRelocationDialog> createState() =>
      _IndexedRelocationDialogState();
}

class _IndexedRelocationDialogState extends State<_IndexedRelocationDialog> {
  final _lifetime = CancellationController();

  @override
  void initState() {
    super.initState();
    unawaited(_verify());
  }

  Future<void> _verify() async {
    var result = _IndexedRelocationResult.fallback;
    try {
      result = await widget.verify(
        _lifetime.token,
        () => mounted && widget.route.isCurrent,
      );
    } catch (_) {
      // An uncertain result requires the user to choose the replacement.
    }
    if (!mounted || _lifetime.token.isCancelled) return;
    final navigator = Navigator.of(context);
    if (widget.route.isCurrent) {
      navigator.pop(result);
    } else if (widget.route.isActive) {
      navigator.removeRoute(widget.route);
    }
  }

  @override
  void dispose() {
    _lifetime.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _lifetime.cancel();
    },
    child: CNDialog(
      title: Text(widget.title ?? tr('正在查找原漫画文件')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LinearProgressIndicator(),
          const SizedBox(height: 8),
          Text(widget.message ?? tr('正在核对索引中的候选文件…')),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            _lifetime.cancel();
            Navigator.pop(context);
          },
          child: Text(tr('取消')),
        ),
      ],
    ),
  );
}

class _RemoteRelocationDialog extends StatefulWidget {
  const _RemoteRelocationDialog({
    required this.folder,
    required this.document,
    required this.originalLocator,
    required this.onSelect,
  });

  final RemoteFolder folder;
  final Document document;
  final SourceLocator originalLocator;
  final Future<bool> Function(SourceEntry, CancellationToken) onSelect;

  @override
  State<_RemoteRelocationDialog> createState() =>
      _RemoteRelocationDialogState();
}

class _RemoteRelocationDialogState extends State<_RemoteRelocationDialog> {
  final _lifetime = CancellationController();
  List<SourceEntry>? _files;
  String? _error;
  bool _verifying = false;

  @override
  void initState() {
    super.initState();
    unawaited(_list());
  }

  Future<void> _list() async {
    try {
      final files = await const BrowseDirectory().execute(
        widget.folder.binding,
        widget.folder.folder.locator,
        cancellation: _lifetime.token,
      );
      if (!mounted) return;
      final compatible = [
        for (final file in files)
          if (_isReplacement(
            file,
            widget.document,
            widget.originalLocator,
            widget.folder.binding.source,
          ))
            file,
      ];
      setState(() => _files = compatible);
    } catch (error) {
      if (!mounted || _lifetime.token.isCancelled) return;
      setState(() {
        _files = const [];
        _error = sourceMessage(error);
      });
    }
  }

  Future<void> _select(SourceEntry file) async {
    if (_verifying) return;
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final verified = await widget.onSelect(file, _lifetime.token);
      if (!mounted || _lifetime.token.isCancelled) return;
      if (verified) {
        Navigator.pop(context, true);
        return;
      }
      setState(() => _error = tr('无法确认所选文件与原作一致，原来的书库记录已保留。'));
    } catch (error) {
      if (!mounted || _lifetime.token.isCancelled) return;
      setState(() => _error = sourceMessage(error));
    } finally {
      if (mounted && !_lifetime.token.isCancelled) {
        setState(() => _verifying = false);
      }
    }
  }

  @override
  void dispose() {
    _lifetime.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _lifetime.cancel();
    },
    child: CNDialog(
      title: Text(tr('选择原漫画文件')),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.folder.displayPath),
            const SizedBox(height: 8),
            if (_files == null || _verifying) ...[
              const LinearProgressIndicator(),
              Text(_verifying ? tr('正在核对原文件…') : tr('正在读取文件夹…')),
            ],
            if (_error case final error?) Text(error),
            if (_files?.isEmpty == true && _error == null)
              Text(tr('此文件夹没有相同格式的漫画。')),
            if (_files?.isNotEmpty == true)
              SizedBox(
                height: math.min(_files!.length * 48.0, 240),
                child: ListView.builder(
                  primary: false,
                  itemCount: _files!.length,
                  itemExtent: 48,
                  itemBuilder: (context, index) {
                    final file = _files![index];
                    return ListTile(
                      dense: true,
                      leading: const Icon(CupertinoIcons.doc_text, size: 18),
                      title: Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      enabled: !_verifying,
                      onTap: () => _select(file),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _lifetime.cancel();
            Navigator.pop(context);
          },
          child: Text(tr('取消')),
        ),
      ],
    ),
  );
}
