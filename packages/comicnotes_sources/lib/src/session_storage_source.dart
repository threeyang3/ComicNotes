import 'dart:typed_data';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'storage_source.dart';
import 'random_access_data_source.dart';
import 'cancellation.dart';
import 'source_account.dart';

class SessionStorageSource
    implements StorageSource, SessionBoundSource, SiblingStorageSource {
  SessionStorageSource(this.inner, this.session);
  final StorageSource inner;
  @override
  final SourceSession session;
  @override
  SourceId get id => inner.id;
  @override
  String get displayName => inner.displayName;
  @override
  SourceCapabilities get capabilities => inner.capabilities;
  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => session.protect(
    () =>
        inner.list(locator, cancellation: cancellation ?? session.cancellation),
  );
  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => session.protect(
    () =>
        inner.stat(locator, cancellation: cancellation ?? session.cancellation),
  );
  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    final source = inner;
    if (source is! SiblingStorageSource) return null;
    return session.protect(
      () => (source as SiblingStorageSource).siblingWithSuffix(
        file,
        suffix,
        cancellation: cancellation ?? session.cancellation,
      ),
    );
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    session.check();
    final raw = await inner.openRandomAccess(
      locator,
      cancellation: cancellation ?? session.cancellation,
    );
    if (!session.active) {
      await raw.close();
      session.check();
    }
    return _SessionData(raw, session);
  }
}

class _SessionData
    implements
        CancellableRandomAccessDataSource,
        VersionedRandomAccessDataSource,
        InitialSourceRevision {
  _SessionData(this.inner, this.session);
  final RandomAccessDataSource inner;
  final SourceSession session;
  bool _closed = false;
  @override
  String get identifier => inner.identifier;
  @override
  Future<String?> contentRevision() => session.protect(() async {
    final input = inner;
    return input is VersionedRandomAccessDataSource
        ? input.contentRevision()
        : null;
  });
  @override
  Future<String?> initialContentRevision() => session.protect(() async {
    if (_closed) throw StateError('Data source is closed');
    final input = inner;
    final revision = input is InitialSourceRevision
        ? await input.initialContentRevision()
        : null;
    if (_closed) throw StateError('Data source is closed');
    return revision;
  });
  @override
  bool get supportsRandomAccess => inner.supportsRandomAccess;
  @override
  Future<int> length() async {
    session.check();
    final value = await inner.length();
    session.check();
    return value;
  }

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) async {
    session.check();
    cancellation?.throwIfCancelled();
    final data = inner;
    final operation =
        data is CancellableRandomAccessDataSource && cancellation != null
        ? CancellationController()
        : null;
    final stopOnSession = operation == null
        ? null
        : session.cancellation.onCancel(operation.cancel);
    final stopOnCaller = operation == null
        ? null
        : cancellation!.onCancel(operation.cancel);
    try {
      final bytes = data is CancellableRandomAccessDataSource
          ? await data.readCancellable(
              offset,
              maxLength,
              cancellation: operation?.token ?? session.cancellation,
            )
          : await data.read(offset, maxLength);
      session.check();
      cancellation?.throwIfCancelled();
      return bytes;
    } finally {
      stopOnSession?.call();
      stopOnCaller?.call();
    }
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      session.protect(() => inner.read(offset, maxLength));
  @override
  Future<void> close() {
    _closed = true;
    return inner.close();
  }
}
