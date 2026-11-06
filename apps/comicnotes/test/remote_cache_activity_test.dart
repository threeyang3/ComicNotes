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

  late Directory cache;
  late DiskCacheActivity activity;
  late LocalDocumentFactory factory;

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('remote-cache-lease-');
    addTearDown(() => root.delete(recursive: true));
    cache = Directory('${root.path}/remote-pdf-cache');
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
