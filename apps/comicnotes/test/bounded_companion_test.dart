import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes/features/companions/bounded_companion_source.dart';
import 'package:comicnotes/features/companions/companion_model.dart';
import 'package:comicnotes/features/companions/companion_probe.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter_test/flutter_test.dart';

import 'companion_fixture.dart';
import 'editorial_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CancellationToken token() => CancellationController().token;

  test('budget is fixed and cannot expand to read a complete small source', () {
    final small = CompanionProbeBudget(4096);
    expect(small.byteLimit, 1024);
    expect(
      () => small.reserve(0, 4096),
      throwsA(isA<CompanionProbeLimitException>()),
    );
    expect(small.reservedBytes, 0);
    expect(small.exhausted, isTrue);
    expect(
      () => small.reserve(0, 1),
      throwsA(isA<CompanionProbeLimitException>()),
    );
    expect(CompanionProbeBudget(1 << 30).byteLimit, 8 * 1024 * 1024);
  });

  test(
    'repeated ranges and failed requests consume the same global budget',
    () async {
      final raw = _RangeSource(1000000)..fail = true;
      final budget = CompanionProbeBudget(raw.size);
      final bounded = BoundedCompanionSource(raw, budget, token());
      addTearDown(bounded.close);
      await expectLater(bounded.read(1, 1000), throwsStateError);
      expect(budget.reservedBytes, 1000);
      raw.fail = false;
      await bounded.read(1, 1000);
      expect(budget.reservedBytes, 2000);
      for (var i = 2; i < 64; i++) {
        await bounded.read(1, 1);
      }
      final before = raw.calls;
      await expectLater(
        bounded.read(1, 1),
        throwsA(isA<CompanionProbeLimitException>()),
      );
      expect(raw.calls, before); // Limit checked BEFORE issuing another read.
    },
  );

  test(
    'a cancellation or source over-return cannot silently continue',
    () async {
      final raw = _RangeSource(1000000);
      final cancellation = CancellationController()..cancel();
      final bounded = BoundedCompanionSource(
        raw,
        CompanionProbeBudget(raw.size),
        cancellation.token,
      );
      addTearDown(bounded.close);
      await expectLater(bounded.read(0, 32), throwsA(isA<SourceException>()));
      expect(raw.calls, 0);
      final hostile = _RangeSource(1000000)..overReturn = true;
      final other = BoundedCompanionSource(
        hostile,
        CompanionProbeBudget(hostile.size),
        token(),
      );
      addTearDown(other.close);
      await expectLater(other.read(0, 32), throwsA(isA<SourceException>()));
    },
  );

  test(
    'remote preview uses a strict fraction, confirmation performs no body reads',
    () async {
      final f = await CompanionFixture.create();
      addTearDown(f.close);
      final review = await f.env.previewLink(
        f.session,
        f.remoteTarget,
        token(),
      );
      final size = await f.file.length();
      expect(review.file.identity.fileSize, size);
      expect(review.file.identity.firstPageDigests, hasLength(2));
      expect(review.file.identity.fileSha256, isNull);
      expect(review.file.identity.verificationKind, 'sampled-v1');
      expect(f.remote.bytesRead, lessThanOrEqualTo(size ~/ 4));
      expect(f.remote.bytesRead, lessThanOrEqualTo(8 * 1024 * 1024));
      expect(f.remote.requestCount, lessThanOrEqualTo(64));
      expect(f.env.documents.replicasForDocument(editorialBook), hasLength(1));
      final reads = f.remote.requestCount;
      await f.env.confirmLink(f.session, review, token());
      expect(f.remote.requestCount, reads);
      expect(f.env.documents.replicasForDocument(editorialBook), hasLength(2));
    },
  );

  test(
    'a changed draft invalidates a reviewed link without repeating the probe',
    () async {
      final f = await CompanionFixture.create();
      addTearDown(f.close);
      final review = await f.env.previewLink(
        f.session,
        f.remoteTarget,
        token(),
      );
      final reads = f.remote.requestCount;
      f.session.setField(EditorialField.publisher, 'changed');
      await expectLater(
        f.env.confirmLink(f.session, review, token()),
        throwsStateError,
      );
      expect(f.remote.requestCount, reads);
      expect(f.env.documents.replicasForDocument(editorialBook), hasLength(1));
    },
  );

  test(
    'formats that may require whole-file preparation are refused before IO',
    () async {
      final f = await CompanionFixture.create();
      addTearDown(f.close);
      final probe = CompanionFileProbe(
        factory: const DefaultDocumentFactory(),
        storage: f.storage,
      );
      for (final format in [DocumentFormat.pdf, DocumentFormat.mobi]) {
        await expectLater(
          probe.inspect(
            registry: f.env.registry,
            target: f.remoteTarget,
            document: Document(
              id: editorialBook,
              format: format,
              pageCount: 2,
              fingerprint: f.session.document.fingerprint,
            ),
            pages: f.session.document.documentPages,
            cancellation: token(),
          ),
          throwsStateError,
        );
      }
      await expectLater(
        probe.inspect(
          registry: f.env.registry,
          target: f.remoteTarget,
          document: Document(
            id: editorialBook,
            format: DocumentFormat.epub,
            pageCount: 2,
            fingerprint: 'epub-text-v1:novel',
          ),
          pages: f.session.document.documentPages,
          cancellation: token(),
        ),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('文字 EPUB'),
          ),
        ),
      );
      expect(f.remote.requestCount, 0);
    },
  );

  test(
    'v2 sampled identity never advertises a full hash and does not upgrade v1',
    () {
      final full = CompanionIdentity(
        format: 'cbz',
        fingerprint: 'f' * 64,
        pageCount: 2,
        pageMapDigest: 'b' * 64,
        fileSha256: 'a' * 64,
      );
      final sample = CompanionIdentity(
        format: 'cbz',
        fingerprint: 'f' * 64,
        pageCount: 2,
        pageMapDigest: 'b' * 64,
        fileSize: 1000000,
        firstPageDigests: ['c' * 64, 'd' * 64],
      );
      final old = ManjianCompanion.create(
        identity: full,
        documentHint: 'book',
        content: EditorialContent(),
      );
      final fresh = ManjianCompanion.create(
        identity: sample,
        documentHint: 'book',
        content: EditorialContent(),
      );
      expect(jsonDecode(old.encode())['version'], 1);
      expect(jsonDecode(fresh.encode())['version'], 2);
      expect(
        ManjianCompanion.decode(old.encode()).identity.fileSha256,
        'a' * 64,
      );
      expect(
        ManjianCompanion.decode(fresh.encode()).identity.fileSha256,
        isNull,
      );
      expect(() => CompanionBundle([old]).verify(sample), throwsStateError);
      expect(
        () => CompanionIdentity(
          format: 'cbz',
          fingerprint: 'f' * 64,
          pageCount: 2,
          pageMapDigest: 'b' * 64,
          fileSha256: 'a' * 64,
          fileSize: 1000000,
          firstPageDigests: ['c' * 64, 'd' * 64],
        ),
        throwsFormatException,
      );
    },
  );

  test('sample agreement is not proof for unobserved bytes', () {
    CompanionIdentity sample() => CompanionIdentity(
      format: 'cbz',
      fingerprint: 'a' * 64,
      pageCount: 30,
      pageMapDigest: 'b' * 64,
      fileSize: 10000000,
      firstPageDigests: ['c' * 64, 'd' * 64],
    );
    // Deliberately identical evidence says nothing about bytes not in it.
    expect(sample().sameContent(sample()), isTrue);
    expect(sample().fileSha256, isNull);
  });
}

class _RangeSource implements RandomAccessDataSource {
  _RangeSource(this.size);
  final int size;
  int calls = 0;
  bool fail = false, overReturn = false;
  @override
  String get identifier => 'test-range';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => size;
  @override
  Future<void> close() async {}
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    calls++;
    if (fail) throw StateError('injected failure');
    return Uint8List(maxLength + (overReturn ? 1 : 0));
  }
}
