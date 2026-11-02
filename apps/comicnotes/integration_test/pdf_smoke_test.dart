import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show debugPrint;
import '../test/remote_fixture.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('remote PDF opens and renders first page without full body', (
    tester,
  ) async {
    final remote = RemoteFixture(Uint8List.fromList(_pdf(large: true)));
    final streamed = await const LocalDocumentFactory().inspect(
      id: const DocumentId('streamed'),
      format: DocumentFormat.pdf,
      source: await remote.openRandomAccess(SourceLocator('pdf')),
    );
    expect(streamed.pageCount, 2);
    final first = img.decodePng(await streamed.readPage(0))!;
    expect(
      first.getPixel(first.width ~/ 2, first.height ~/ 2).r,
      greaterThan(200),
    );
    debugPrint(
      'PDF range first-page bytes: ${remote.transferred}/${remote.bytes.length}',
    );
    expect(remote.transferred, lessThan(remote.bytes.length ~/ 4));
    final second = img.decodePng(await streamed.readPage(1))!;
    expect(second.width, greaterThan(second.height));
    expect(
      second.getPixel(second.width ~/ 2, second.height ~/ 2).b,
      greaterThan(200),
    );
    final reads = remote.reads;
    await streamed.readPage(1);
    expect(remote.reads, reads);
    final fingerprint = streamed.fingerprint;
    final pages = streamed.documentPages;
    await streamed.close();
    final reopened = await const LocalDocumentFactory().inspect(
      id: const DocumentId('streamed'),
      format: DocumentFormat.pdf,
      source: await remote.openRandomAccess(SourceLocator('pdf')),
      pageMap: pages,
      expectedFingerprint: fingerprint,
    );
    expect(reopened.pages.map((p) => p.id), pages.map((p) => p.id));
    remote.readError = StateError('network unavailable');
    await expectLater(
      reopened.readPage(1),
      throwsA(isA<ComicDocumentException>()),
    );
    await reopened.close();
    expect(remote.opens, remote.closes);
  });
  testWidgets(
    'PDFKit renders rotated pages and preserves identities on reopen',
    (tester) async {
      final directory = await Directory.systemTemp.createTemp(
        'manjian-native-pdf-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = await File(
        '${directory.path}/source.pdf',
      ).writeAsBytes(_pdf());
      const id = DocumentId('native-pdf-fixture');
      final imported = await LocalDocumentFactory.importCopy(
        source.path,
        '${directory.path}/managed',
        id,
      );
      final document = imported.document;
      expect(document.pageCount, 2);
      final first = img.decodePng(await document.readPage(0))!;
      final second = img.decodePng(await document.readPage(1))!;
      expect(first.height, greaterThan(first.width));
      expect(second.width, greaterThan(second.height));
      final red = first.getPixel(first.width ~/ 2, first.height ~/ 2);
      final blue = second.getPixel(second.width ~/ 2, second.height ~/ 2);
      expect(red.r, greaterThan(200));
      expect(red.b, lessThan(50));
      expect(blue.b, greaterThan(200));
      expect(blue.r, lessThan(50));
      final pageMap = document.documentPages;
      final fingerprint = document.fingerprint;
      await document.close();
      final reopened = await const LocalDocumentFactory().open(
        document: Document(
          id: id,
          title: 'PDF fixture',
          format: DocumentFormat.pdf,
          fingerprint: fingerprint,
          pageCount: 2,
          createdAt: DateTime.utc(2026),
        ),
        source: await LocalFileDataSource.open(imported.replicaLocation),
        pageMap: pageMap,
      );
      expect(
        reopened.pages.map((page) => page.id),
        pageMap.map((page) => page.id),
      );
      expect(img.decodePng(await reopened.readPage(1)), isNotNull);
      await reopened.close();
      expect(await source.readAsBytes(), _pdf());
      final remote = RemoteFixture(Uint8List.fromList(_pdf()));
      final factory = LocalDocumentFactory(
        pdfCacheDirectory: '${directory.path}/cache',
      );
      final streamed = await factory.inspect(
        id: id,
        format: DocumentFormat.pdf,
        source: await remote.openRandomAccess(SourceLocator('pdf')),
        pageMap: pageMap,
        expectedFingerprint: fingerprint,
      );
      final remotePage = img.decodePng(await streamed.readPage(1))!;
      expect(remotePage.width, greaterThan(remotePage.height));
      expect(
        remotePage.getPixel(remotePage.width ~/ 2, remotePage.height ~/ 2).b,
        greaterThan(200),
      );
      await streamed.close();
      final reads = remote.reads;
      final cached = await factory.inspect(
        id: id,
        format: DocumentFormat.pdf,
        source: await remote.openRandomAccess(SourceLocator('pdf')),
        pageMap: pageMap,
        expectedFingerprint: fingerprint,
      );
      expect(remote.reads, reads);
      await cached.close();
      expect(remote.opens, remote.closes);
    },
  );
}

List<int> _pdf({bool large = false}) {
  const red = '1 0 0 rg 0 0 200 300 re f';
  final blue =
      '${large ? ' ' * (8 * 1024 * 1024) : ''}0 0 1 rg 0 0 200 300 re f';
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Resources << >> /Contents 4 0 R >>',
    '<< /Length ${red.length} >>\nstream\n$red\nendstream',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Rotate 90 /Resources << >> /Contents 6 0 R >>',
    '<< /Length ${blue.length} >>\nstream\n$blue\nendstream',
  ];
  var text = '%PDF-1.4\n';
  final offsets = <int>[0];
  for (var index = 0; index < objects.length; index++) {
    offsets.add(text.length);
    text += '${index + 1} 0 obj\n${objects[index]}\nendobj\n';
  }
  final xref = text.length;
  text += 'xref\n0 ${offsets.length}\n0000000000 65535 f \n';
  for (final offset in offsets.skip(1)) {
    text += '${offset.toString().padLeft(10, '0')} 00000 n \n';
  }
  text +=
      'trailer\n<< /Size ${offsets.length} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n';
  return ascii.encode(text);
}
