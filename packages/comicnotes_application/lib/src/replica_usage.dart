import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

class ReplicaUsage {
  final Map<DocumentReplicaId, int> _readers = {};
  final Set<DocumentReplicaId> _deleting = {};
  final Set<DocumentReplicaId> _quarantined = {};
  void quarantine(DocumentReplicaId id) => _quarantined.add(id);
  void clearQuarantine(DocumentReplicaId id) => _quarantined.remove(id);
  void Function() acquire(DocumentReplicaId id) {
    if (_quarantined.contains(id))
      throw const OfflineException('localIntegrity');
    if (_deleting.contains(id)) throw const OfflineException('busy');
    _readers[id] = (_readers[id] ?? 0) + 1;
    var released = false;
    return () {
      if (!released) {
        released = true;
        _readers[id] = _readers[id]! - 1;
      }
    };
  }

  void Function() deleting(DocumentReplicaId id) {
    if ((_readers[id] ?? 0) != 0 || !_deleting.add(id))
      throw const OfflineException('inUse');
    return () => _deleting.remove(id);
  }
}

class LeasedDocument
    implements
        ComicDocument,
        ComicPresentation,
        ComicInfoDocument,
        DeferredComicInfoDocument,
        ComicReadShutdown,
        CancellableComicPageReads,
        ArchiveScreenDocument,
        RemoteReadThroughput,
        EpubResourceDocument {
  LeasedDocument(
    this.inner,
    this.release, {
    DocumentReplicaKind? replicaKind,
    SourceLocator? replicaLocator,
    RemoteReadThroughput? readThroughput,
    ArchiveScreenSource? screenSource,
  }) : _screens =
           screenSource ??
           (inner is LeasedDocument ? inner.archiveScreenSource : null),
       _readThroughput =
           readThroughput ?? (inner is LeasedDocument ? inner : null),
       replicaKind =
           replicaKind ?? (inner is LeasedDocument ? inner.replicaKind : null),
       replicaLocator =
           replicaLocator ??
           (inner is LeasedDocument ? inner.replicaLocator : null);
  final ComicDocument inner;
  final void Function() release;

  /// The replica that actually opened, including after a fallback.
  final DocumentReplicaKind? replicaKind;
  final SourceLocator? replicaLocator;
  final ArchiveScreenSource? _screens;
  @override
  ArchiveScreenSource? get archiveScreenSource =>
      replicaKind == DocumentReplicaKind.remote && _closing == null
      ? _screens
      : null;
  final RemoteReadThroughput? _readThroughput;
  Future<void>? _closing;
  @override
  int? get recentBytesPerSecond =>
      replicaKind == DocumentReplicaKind.remote && _closing == null
      ? _readThroughput?.recentBytesPerSecond
      : null;
  @override
  EpubPublication? get epubPublication => inner.epubPublication;
  @override
  Future<EpubResource> readEpubResource(String path) =>
      inner.readEpubResource(path);
  @override
  ComicInfo? get embeddedComicInfo => inner.embeddedComicInfo;
  @override
  Future<ComicInfo?> loadComicInfo() => inner.loadComicInfo();
  @override
  Future<ComicInfoLoadResult> loadComicInfoResult({bool retry = false}) =>
      inner.loadComicInfoResult(retry: retry);
  @override
  bool get hasDeferredComicInfo => inner.hasDeferredComicInfo;
  @override
  CancellableComicPageRead? get cancellablePageRead =>
      inner.cancellablePageRead;
  @override
  bool get rightToLeft => inner.prefersRightToLeft;
  @override
  Future<Uint8List> readCover() => inner.coverBytes();
  @override
  DocumentId get id => inner.id;
  @override
  String get fingerprint => inner.fingerprint;
  @override
  int get pageCount => inner.pageCount;
  @override
  List<ComicPage> get pages => inner.pages;
  @override
  ComicPage pageAt(int i) => inner.pageAt(i);
  @override
  List<DocumentPage> get documentPages => inner.documentPages;
  @override
  Future<Uint8List> readPage(int i) => inner.readPage(i);
  @override
  void stopPendingReads() => inner.stopPendingReads();
  @override
  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    try {
      try {
        stopPendingReads();
      } finally {
        await inner.close();
      }
    } finally {
      release();
    }
  }
}
