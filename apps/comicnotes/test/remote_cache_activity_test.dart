import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/settings/local_storage_service.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'remote_fixture.dart';
import 'remote_format_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory workspace, cache;
  late DiskCacheActivity activity;
  late LocalDocumentFactory factory;

  setUp(() async {
    workspace = await Directory.systemTemp.createTemp('remote-cache-lease-');
    addTearDown(() => workspace.delete(recursive: true));
    cache = Directory('${workspace.path}/remote-pdf-cache');
    activity = DiskCacheActivity();
    factory = LocalDocumentFactory(
      pdfCacheDirectory: cache.path,
      remoteCacheActivity: activity,
    );
  });

  Future<ComicDocument> open(
    RemoteFixture remote,
    DocumentFormat format, {
    String? fingerprint,
  }) async => factory.inspect(
    id: const DocumentId('cached-remote'),
    format: format,
    source: await remote.openRandomAccess(SourceLocator('volume')),
    expectedFingerprint: fingerprint,
  );

  test('remote MOBI holds the cache during staging and until close', () async {
    final remote = RemoteFixture(Uint8List.fromList(mobiFixture()));
    final reading = Completer<void>();
    final finishRead = Completer<void>();
    remote.beforeRead = () {
      if (!reading.isCompleted) reading.complete();
      return finishRead.future;
    };

    final opening = open(remote, DocumentFormat.mobi);
    await reading.future;
    try {
      expect(activity.beginCleanup(), isNull);
    } finally {
      finishRead.complete();
    }
    final first = await opening;
    final fingerprint = first.fingerprint;
    expect(activity.beginCleanup(), isNull);
    await first.close();

    final cleaning = activity.beginCleanup()!;
    cleaning();
    final cached = await open(
      remote,
      DocumentFormat.mobi,
      fingerprint: fingerprint,
    );
    expect(activity.beginCleanup(), isNull);
    await cached.close();
    expect(remote.opens, remote.closes);
    activity.beginCleanup()!();
  });

  test('oversized MOBI opens temporarily without growing the cache', () async {
    final temporary = await Directory('${workspace.path}/temporary').create();
    final bytes = Uint8List.fromList(mobiFixture());
    final budget = DiskCacheBudget(
      directory: workspace,
      cacheDirectories: ['remote-pdf-cache'],
      maxBytes: bytes.length - 1,
    );
    factory = LocalDocumentFactory(
      pdfCacheDirectory: cache.path,
      remoteCacheActivity: activity,
      cacheBudget: budget,
      temporaryDirectory: temporary,
    );
    final source = RemoteFixture(bytes);
    final document = await open(source, DocumentFormat.mobi);
    addTearDown(document.close);
    expect(document.pageCount, greaterThan(0));
    expect(await cache.exists(), isFalse);
    expect(await temporary.list().length, 1);
    expect(await document.readPage(0), isNotEmpty);
    await document.close();
    expect(await temporary.list().isEmpty, isTrue);
    expect(source.opens, source.closes);
  });

  test('shared eviction cannot remove a MOBI while it is being read', () async {
    final bytes = Uint8List.fromList(mobiFixture());
    final budget = DiskCacheBudget(
      directory: workspace,
      cacheDirectories: ['remote-pdf-cache', 'covers'],
      maxBytes: bytes.length,
    );
    factory = LocalDocumentFactory(
      pdfCacheDirectory: cache.path,
      remoteCacheActivity: activity,
      cacheBudget: budget,
    );
    final covers = Directory('${workspace.path}/covers');
    final reading = await open(RemoteFixture(bytes), DocumentFormat.mobi);
    addTearDown(reading.close);
    final cached = await Directory('${cache.path}/mobi').list().single as File;
    expect(await cached.length(), bytes.length);
    expect(await budget.reserve(covers, 1), isNull);
    expect(await reading.readPage(0), isNotEmpty);
    await reading.close();
    final reservation = await budget.reserve(covers, 1);
    expect(reservation, isNotNull);
    expect(await cached.exists(), isFalse);
    await reservation!.finish();
  });

  test('legacy PDF releases its cache after a source close failure', () async {
    final remote = RemoteFixture(Uint8List.fromList([1, 2, 3]));
    final fingerprint = 'pdf-sha256:${sha256.convert(remote.bytes)}';
    const channel = MethodChannel('comicnotes/pdf');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var nativeCloses = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'close') {
        nativeCloses++;
        return null;
      }
      return {'handle': 'test', 'pageCount': 1};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final first = await open(
      remote,
      DocumentFormat.pdf,
      fingerprint: fingerprint,
    );
    expect(activity.beginCleanup(), isNull);
    await first.close();
    final earlierCloses = nativeCloses;
    remote.closeError = StateError('source close failed');
    await expectLater(
      open(remote, DocumentFormat.pdf, fingerprint: fingerprint),
      throwsStateError,
    );
    expect(nativeCloses, earlierCloses + 1);
    expect(remote.opens, remote.closes);
    final cleaning = activity.beginCleanup()!;
    try {
      remote.closeError = null;
      // Streamed PDF does not wait for disk cache cleanup.
      final streamed = await open(remote, DocumentFormat.pdf);
      await streamed.close();
    } finally {
      cleaning();
    }
  });
}
