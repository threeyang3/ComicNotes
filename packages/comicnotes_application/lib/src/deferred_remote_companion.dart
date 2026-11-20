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
  }) : super(document, _noop) {
    bool active() =>
        registry.contains(source.id) &&
        identical(registry.require(source.id), source) &&
        isCurrent();
    _stopCaller = cancellation?.onCancel(_lifetime.cancel);
    if (source is SessionBoundSource) {
      _stopSession = (source as SessionBoundSource).session.cancellation
          .onCancel(_lifetime.cancel);
    }
    _registryChanges = registry.changes.listen((_) {
      if (!active()) _lifetime.cancel();
    });
    _metadata = _read(
      source,
      locator,
      format,
      archive,
      verifiedStat,
      active,
      onMetadata,
    );
  }

  static void _noop() {}
  final _lifetime = CancellationController();
  late final Future<ComicInfo?> _metadata;
  StreamSubscription<void>? _registryChanges;
  void Function()? _stopCaller, _stopSession;
  ComicInfo? _companionInfo;

  @override
  ComicInfo? get embeddedComicInfo => _companionInfo ?? super.embeddedComicInfo;

  @override
  Future<ComicInfo?> loadComicInfo() => _metadata;

  @override
  bool get hasDeferredComicInfo => true;

  Future<ComicInfo?> _read(
    StorageSource source,
    SourceLocator locator,
    DocumentFormat format,
    RandomAccessDataSource? archive,
    SourceStat? verifiedStat,
    bool Function() active,
    void Function(ComicInfo, String? sourceVersion)? onMetadata,
  ) async {
    final token = _lifetime.token;
    try {
      token.throwIfCancelled();
      if (source is! SiblingStorageSource || !active())
        return embeddedComicInfo;
      // Bind the sidecar to the same archive revision the reader opened.
      // The two probes run after handoff, outside the first-page path.
      final size =
          verifiedStat?.size ??
          (archive == null ? null : await token.wait(archive.length()));
      final revision =
          verifiedStat?.revision ??
          (archive is VersionedRandomAccessDataSource
              ? await token.wait(archive.contentRevision())
              : null);
      SourceStat? before;
      if (source.capabilities.stat) {
        before = await source.stat(locator, cancellation: token);
        if (before.kind != SourceEntryKind.file ||
            (size != null && before.size != null && before.size != size) ||
            (revision != null && before.revision != revision) ||
            (verifiedStat != null && !_sameStat(verifiedStat, before))) {
          return embeddedComicInfo;
        }
      }
      final siblings = source as SiblingStorageSource;
      final companion = await siblings.siblingWithSuffix(
        locator,
        mangaTagSidecarSuffix,
        cancellation: token,
      );
      if (companion == null) return embeddedComicInfo;
      final companionStat = source.capabilities.stat
          ? await source.stat(companion, cancellation: token)
          : null;
      if (companionStat != null && companionStat.kind != SourceEntryKind.file) {
        return embeddedComicInfo;
      }
      final json = await readRemoteMangaTagSidecar(
        source,
        locator,
        cancellation: token,
        requireRead: true,
        locatedCompanion: (locator: companion),
      );
      if (json == null) return embeddedComicInfo;
      if (before != null) {
        final after = await Future.wait([
          source.stat(locator, cancellation: token),
          source.stat(companion, cancellation: token),
        ]);
        if (!_sameStat(before, after[0]) ||
            !_sameStat(companionStat!, after[1])) {
          return embeddedComicInfo;
        }
      }
      final info = parseMangaTagSidecar(json, inner, format: format.name);
      if (info == null) return embeddedComicInfo;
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
        // Recheck the association before persisting. The original locator
        // may still point to a valid file after the sibling name is replaced.
        final current = await siblings.siblingWithSuffix(
          locator,
          mangaTagSidecarSuffix,
          cancellation: token,
        );
        if (current != companion) return embeddedComicInfo;
      }
      token.throwIfCancelled();
      if (!active()) return embeddedComicInfo;
      _companionInfo = info;
      onMetadata?.call(info, version);
    } catch (_) {
      // An optional companion failure cannot invalidate opened reading pages.
      // Nothing from a failed probe is written to the library or TOC cache.
    } finally {
      _detach();
    }
    return embeddedComicInfo;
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
