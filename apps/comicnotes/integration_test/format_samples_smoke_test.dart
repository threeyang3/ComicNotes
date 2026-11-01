import 'dart:io';
import 'dart:ui' as ui;
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const directory = String.fromEnvironment('MANJIAN_FORMAT_SAMPLES');
  for (final name in [
    'kaoru-141.pdf',
    'kaoru-150-152.epub',
    'kaoru-vol01.mobi',
  ]) {
    testWidgets(
      'real $name decodes all pages and reopens stable page IDs',
      (tester) async {
        final input = '$directory/$name';
        final root = await Directory.systemTemp.createTemp(
          'manjian-format-smoke-',
        );
        addTearDown(() => root.delete(recursive: true));
        final id = DocumentId('format-$name');
        final imported = await LocalDocumentFactory.importCopy(
          input,
          root.path,
          id,
        );
        final book = imported.document;
        final pages = book.documentPages;
        final fingerprint = book.fingerprint;
        await _decode(await book.coverBytes());
        for (var page = 0; page < book.pageCount; page++) {
          await _decode(await book.readPage(page));
        }
        expect(book.pageCount, greaterThan(1));
        if (name.endsWith('.epub')) expect(book.pageCount, 66);
        if (name.endsWith('.mobi')) expect(book.pageCount, 187);
        final count = book.pageCount;
        await book.close();
        final reopened = await const LocalDocumentFactory().open(
          document: Document(
            id: id,
            format: LocalDocumentFactory.formatForPath(input),
            title: name,
            pageCount: count,
            fingerprint: fingerprint,
            createdAt: DateTime.utc(2026),
          ),
          source: await LocalFileDataSource.open(imported.replicaLocation),
          pageMap: pages,
        );
        expect(reopened.pages.map((p) => p.id), pages.map((p) => p.id));
        await _decode(await reopened.readPage(count - 1));
        await reopened.close();
        // Original remains byte-identical to the managed original copy.
        expect(
          await File(input).readAsBytes(),
          await File(imported.replicaLocation).readAsBytes(),
        );
        debugPrint(
          'FORMAT_SAMPLE $name pages=$count allPagesDecoded=true stableIdentity=true',
        );
      },
      skip: directory.isEmpty,
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}

Future<void> _decode(List<int> bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(
    Uint8List.fromList(bytes),
  );
  final codec = await ui.instantiateImageCodecFromBuffer(
    buffer,
    targetWidth: 1000,
  );
  try {
    final frame = await codec.getNextFrame();
    expect(frame.image.width, greaterThan(0));
    expect(frame.image.height, greaterThan(0));
    frame.image.dispose();
  } finally {
    codec.dispose();
  }
}
