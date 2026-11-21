import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

import 'chapter_source_version.dart';
import 'replica_usage.dart';
import 'source_registry.dart';

/// A foreground reader can use the verified archive immediately. The optional
/// companion is owned by this handle and never publishes an empty TOC cache.
final class DeferredRemoteCompanion extends LeasedDocument {
  DeferredRemoteCompanion(
    ComicDocument document, {
    required SourceRegistry registry,
    required StorageSource source,
    required SourceLocator locator,
    required DocumentFormat format,
    RandomAccessDataSource? archive,
    required bool Function() isCurrent,
    CancellationToken? cancellation,
    SourceStat? verifiedStat,
    void Function(ComicInfo, String? sourceVersion)? onMetadata,
  }) : _bodyStat = verifiedStat,
       super(document, _noop) {
    _active = () =>
        registry.contains(source.id) &&
        identical(registry.require(source.id), source) &&
        isCurrent();
    _stopCaller = cancellation?.onCancel(_lifetime.cancel);
    if (source is SessionBoundSource) {
      _stopSession = (source as SessionBoundSource).session.cancellation
          .onCancel(_lifetime.cancel);
    }
    _registryChanges = registry.changes.listen((_) {
      if (!_active()) _lifetime.cancel();
    });
    _readCompanion = () => _read(source, locator, format, archive, onMetadata);
    unawaited(loadComicInfoResult());
  }

  static void _noop() {}
  final _lifetime = CancellationController();
  late final bool Function() _active;
  late final Future<ComicInfoLoadStatus> Function() _readCompanion;
  Future<ComicInfoLoadResult>? _pending;
  ComicInfoLoadResult? _last;
  SourceStat? _bodyStat;
  StreamSubscription<void>? _registryChanges;
  void Function()? _stopCaller, _stopSession;
  ComicInfo? _companionInfo;

  @override
  ComicInfo? get embeddedComicInfo => _companionInfo ?? super.embeddedComicInfo;

  @override
  Future<ComicInfo?> loadComicInfo() async =>
      (await loadComicInfoResult()).info;

  @override
  Future<ComicInfoLoadResult> loadComicInfoResult({bool retry = false}) {
    if (_lifetime.token.isCancelled) {
      return Future.value(_result(ComicInfoLoadStatus.cancelled));
    }
    if (_pending case final pending?) return pending;
    if (_last case final last?
        when !retry || last.status != ComicInfoLoadStatus.failed) {
      return Future.value(last);
    }
    return _pending = _attempt().then((result) {
      _pending = null;
      if (result.status != ComicInfoLoadStatus.failed) _detach();
      return _last = result;
    });
  }

  @override
  bool get hasDeferredComicInfo => true;

  ComicInfoLoadResult _result(ComicInfoLoadStatus status) =>
      (info: embeddedComicInfo, status: status);

  Future<ComicInfoLoadResult> _attempt() async {
    final ComicInfoLoadStatus status;
    try {
      if (!_active()) return _result(ComicInfoLoadStatus.cancelled);
      final outcome = await _readCompanion();
      status = _lifetime.token.isCancelled || !_active()
          ? ComicInfoLoadStatus.cancelled
          : outcome;
    } catch (error) {
      // A transient failure leaves the verified archive and embedded metadata
      // usable. Only a manual retry starts another companion lookup.
      return _result(
        _lifetime.token.isCancelled ||
                (error is SourceException &&
                    error.kind == SourceErrorKind.cancelled)
            ? ComicInfoLoadStatus.cancelled
            : ComicInfoLoadStatus.failed,
      );
    }
    return _result(status);
  }

  Future<ComicInfoLoadStatus> _read(
    StorageSource source,
    SourceLocator locator,
    DocumentFormat format,
    RandomAccessDataSource? archive,
    void Function(ComicInfo, String? sourceVersion)? onMetadata,
  ) async {
    final token = _lifetime.token;
    token.throwIfCancelled();
    if (source is! SiblingStorageSource) return ComicInfoLoadStatus.absent;
    // Bind every attempt to the archive revision seen at handoff or at the
    // first successful stat. These probes never read the archive body.
    final expected = _bodyStat;
    final size =
        expected?.size ??
        (archive == null ? null : await token.wait(archive.length()));
    final revision =
        expected?.revision ??
        (archive is VersionedRandomAccessDataSource
            ? await token.wait(archive.contentRevision())
            : null);
    SourceStat? before;
    if (source.capabilities.stat) {
      try {
        before = await source.stat(locator, cancellation: token);
      } on SourceException catch (error) {
        if (error.kind == SourceErrorKind.notFound) {
          return ComicInfoLoadStatus.cancelled;
        }
        rethrow;
      }
      if (before.kind != SourceEntryKind.file ||
          (size != null && before.size != null && before.size != size) ||
          (revision != null && before.revision != revision) ||
          (expected != null && !_sameStat(expected, before))) {
        return ComicInfoLoadStatus.cancelled;
      }
      _bodyStat ??= before;
    }
    final siblings = source as SiblingStorageSource;
    final companion = await siblings.siblingWithSuffix(
      locator,
      mangaTagSidecarSuffix,
      cancellation: token,
    );
    if (companion == null) return ComicInfoLoadStatus.absent;
    SourceStat? companionStat;
    if (before != null) {
      try {
        companionStat = await source.stat(companion, cancellation: token);
      } on SourceException catch (error) {
        if (error.kind == SourceErrorKind.notFound) {
          return ComicInfoLoadStatus.absent;
        }
        rethrow;
      }
      if (companionStat.kind != SourceEntryKind.file) {
        return ComicInfoLoadStatus.absent;
      }
    }
    final json = await readRemoteMangaTagSidecar(
      source,
      locator,
      cancellation: token,
      requireRead: true,
      locatedCompanion: (locator: companion),
    );
    if (json == null) return ComicInfoLoadStatus.failed;
    if (before != null) {
      final after = await Future.wait([
        source.stat(locator, cancellation: token),
        source.stat(companion, cancellation: token),
      ]);
      if (!_sameStat(before, after[0]) ||
          !_sameStat(companionStat!, after[1])) {
        return ComicInfoLoadStatus.cancelled;
      }
    }
    final info = parseMangaTagSidecar(json, inner, format: format.name);
    if (info == null) return ComicInfoLoadStatus.failed;
    final version = before == null
        ? null
        : remoteChapterSourceVersion(
            source.id,
            locator,
            format,
            before,
            companionStat,
          );
    if (version != null && onMetadata != null) {
      // Recheck the association before persisting. The original locator may
      // still point to a valid file after the sibling name is replaced.
      final current = await siblings.siblingWithSuffix(
        locator,
        mangaTagSidecarSuffix,
        cancellation: token,
      );
      if (current != companion) return ComicInfoLoadStatus.cancelled;
    }
    token.throwIfCancelled();
    if (!_active()) return ComicInfoLoadStatus.cancelled;
    _companionInfo = info;
    try {
      onMetadata?.call(info, version);
    } catch (_) {
      // Metadata is already usable even if the library cache write failed.
    }
    return ComicInfoLoadStatus.loaded;
  }

  static bool _sameStat(SourceStat a, SourceStat b) =>
      a.locator == b.locator &&
      a.kind == b.kind &&
      a.size == b.size &&
      a.revision == b.revision &&
      a.modifiedAt == b.modifiedAt;

  void _detach() {
    _stopCaller?.call();
    _stopCaller = null;
    _stopSession?.call();
    _stopSession = null;
    unawaited(_registryChanges?.cancel());
    _registryChanges = null;
  }

  @override
  void stopPendingReads() {
    try {
      _lifetime.cancel();
    } finally {
      _detach();
      super.stopPendingReads();
    }
  }
}
