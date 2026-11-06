import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

final class RequestedRange {
  const RequestedRange(this.offset, this.length);
  final int offset;
  final int length;
}

/// Deterministic remote source used by integration tests.
///
/// It supports latency, short reads, offline failures, cancellation, and
/// request accounting without coupling tests to a real network protocol.
final class FakeRemoteStorageSource
    implements StorageSource, SiblingStorageSource {
  FakeRemoteStorageSource({
    this.id = const SourceId('fake-remote'),
    this.displayName = 'Fake Remote',
    this.latency = Duration.zero,
    this.maxBytesPerRead,
    this.offline = false,
  });

  @override
  final SourceId id;

  @override
  final String displayName;

  Duration latency;
  int? maxBytesPerRead;
  bool offline;

  final Map<SourceLocator, Uint8List> _files = {};
  final List<RequestedRange> requestedRanges = [];
  int requestCount = 0;
  int bytesRead = 0;
  int _activeReads = 0;
  int peakConcurrentReads = 0;

  @override
  SourceCapabilities get capabilities => const SourceCapabilities(
    browse: true,
    stat: true,
    randomAccess: true,
    download: true,
  );

  void addFile(SourceLocator locator, List<int> bytes) {
    _files[locator] = Uint8List.fromList(bytes);
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    _throwIfOffline();
    final prefix = locator.value.endsWith('/')
        ? locator.value
        : '${locator.value}/';
    final entries = <SourceEntry>[];
    for (final entry in _files.entries) {
      if (!entry.key.value.startsWith(prefix)) continue;
      final rest = entry.key.value.substring(prefix.length);
      if (rest.isEmpty || rest.contains('/')) continue;
      entries.add(
        SourceEntry(
          locator: entry.key,
          name: rest,
          kind: SourceEntryKind.file,
          size: entry.value.length,
        ),
      );
    }
    return entries;
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    _throwIfOffline();
    final bytes = _files[locator];
    if (bytes == null) {
      throw SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Fake remote file not found: $locator',
        retryable: false,
      );
    }
    return SourceStat(
      locator: locator,
      kind: SourceEntryKind.file,
      size: bytes.length,
    );
  }

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    _throwIfOffline();
    final sibling = SourceLocator('${file.value}$suffix');
    return _files.containsKey(sibling) ? sibling : null;
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    _throwIfOffline();
    final bytes = _files[locator];
    if (bytes == null) {
      throw SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Fake remote file not found: $locator',
        retryable: false,
      );
    }
    return _FakeRemoteDataSource(this, locator, bytes);
  }

  void _throwIfOffline() {
    if (offline) {
      throw const SourceException(
        kind: SourceErrorKind.offline,
        message: 'Fake remote source is offline',
        retryable: true,
      );
    }
  }
}

final class _FakeRemoteDataSource implements CancellableRandomAccessDataSource {
  _FakeRemoteDataSource(this._owner, this._locator, this._bytes);

  final FakeRemoteStorageSource _owner;
  final SourceLocator _locator;
  final Uint8List _bytes;
  bool _closed = false;

  @override
  String get identifier => '${_owner.id.value}:${_locator.value}';

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _ensureOpen();
    _owner._throwIfOffline();
    return _bytes.length;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    _ensureOpen();
    cancellation?.throwIfCancelled();
    _owner._throwIfOffline();
    if (offset < 0 || maxLength < 0 || offset > _bytes.length) {
      throw RangeError('Invalid fake remote read range');
    }
    if (offset == _bytes.length || maxLength == 0) return Uint8List(0);

    _owner.requestCount++;
    _owner._activeReads++;
    _owner.peakConcurrentReads = math.max(
      _owner.peakConcurrentReads,
      _owner._activeReads,
    );
    try {
      if (_owner.latency > Duration.zero) {
        final slices = math.max(1, _owner.latency.inMilliseconds ~/ 10);
        final slice = Duration(
          milliseconds: math.max(1, _owner.latency.inMilliseconds ~/ slices),
        );
        for (var i = 0; i < slices; i++) {
          await Future<void>.delayed(slice);
          cancellation?.throwIfCancelled();
          _owner._throwIfOffline();
        }
      }
      final configured = _owner.maxBytesPerRead ?? maxLength;
      final length = math.min(
        math.min(maxLength, configured),
        _bytes.length - offset,
      );
      final result = Uint8List.sublistView(_bytes, offset, offset + length);
      _owner.requestedRanges.add(RequestedRange(offset, length));
      _owner.bytesRead += length;
      return result;
    } finally {
      _owner._activeReads--;
    }
  }

  @override
  Future<void> close() async => _closed = true;

  void _ensureOpen() {
    if (_closed) throw StateError('Fake remote data source is closed');
  }
}
