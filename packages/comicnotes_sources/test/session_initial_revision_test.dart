import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test(
    'session forwards strong initial revisions without a weak fallback',
    () async {
      for (final raw in [
        _VersionedData(),
        _InitialData(Future.value('strong')),
      ]) {
        final session = SourceSession();
        addTearDown(session.revoke);
        final source = SessionStorageSource(_Source(raw), session);
        final opened = await source.openRandomAccess(SourceLocator('file'));
        addTearDown(opened.close);
        final initial = opened as InitialSourceRevision;
        expect(
          await initial.initialContentRevision(),
          raw is _InitialData ? 'strong' : null,
        );
        expect(raw.revisionReads, 0);
        expect(opened.identifier, raw.identifier);
        session.revoke();
        await expectLater(initial.initialContentRevision(), _cancelled);
      }
    },
  );

  for (final revoke in [false, true]) {
    test(
      'initial revision cannot escape ${revoke ? 'logout' : 'close'} while pending',
      () async {
        final session = SourceSession();
        addTearDown(session.revoke);
        final result = Completer<String?>();
        final raw = _InitialData(result.future);
        final opened = await SessionStorageSource(
          _Source(raw),
          session,
        ).openRandomAccess(SourceLocator('file'));
        addTearDown(opened.close);
        final initial = opened as InitialSourceRevision;
        final pending = expectLater(
          initial.initialContentRevision(),
          revoke ? _cancelled : throwsStateError,
        );
        if (revoke) {
          session.revoke();
        } else {
          await opened.close();
        }
        result.complete('strong');
        await pending;
        await expectLater(
          initial.initialContentRevision(),
          revoke ? _cancelled : throwsStateError,
        );
      },
    );
  }
}

final _cancelled = throwsA(
  isA<SourceException>().having(
    (error) => error.kind,
    'kind',
    SourceErrorKind.cancelled,
  ),
);

class _VersionedData implements VersionedRandomAccessDataSource {
  int revisionReads = 0;
  @override
  String get identifier => 'stable-file';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<String?> contentRevision() async {
    revisionReads++;
    return 'mtime:123';
  }

  @override
  Future<int> length() async => 4;
  @override
  Future<Uint8List> read(int offset, int maxLength) async =>
      Uint8List(maxLength);
  @override
  Future<void> close() async {}
}

class _InitialData extends _VersionedData implements InitialSourceRevision {
  _InitialData(this.revision);
  final Future<String?> revision;
  @override
  Future<String?> initialContentRevision() => revision;
}

class _Source implements StorageSource {
  _Source(this.data);
  final RandomAccessDataSource data;
  @override
  SourceId get id => const SourceId('source');
  @override
  String get displayName => 'Test';
  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(randomAccess: true);
  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => [];
  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => SourceStat(locator: locator, kind: SourceEntryKind.file, size: 4);
  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async => data;
}
