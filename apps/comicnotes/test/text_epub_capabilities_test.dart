import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/kindle/kindle_epub.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'text EPUB metadata stays editable while image chapter and Kindle export stay blocked',
    () async {
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-text-capabilities-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final original = File('${workspace.path}/novel.epub');
      final bytes = _textBook();
      await original.writeAsBytes(bytes);
      final document = await EpubDocument.openSource(
        await LocalFileDataSource.open(original.path),
        id: const DocumentId('novel'),
      );
      addTearDown(document.close);
      expect(document, isA<EpubTextDocument>());
      expect(document.epubPublication!.title, '原书名');

      final series = Series(id: const SeriesId('series'), title: '文字系列');
      catalog.add(
        LibraryEntry(
          series: series,
          publication: Publication(
            id: const PublicationId('volume'),
            seriesId: series.id,
            title: '书库旧名',
          ),
          document: Document(
            id: document.id,
            format: DocumentFormat.epub,
            fingerprint: document.fingerprint,
            pageCount: document.pageCount,
            pages: document.documentPages,
          ),
        ),
      );
      final native = _GuardNative();
      final editing = EditorialSession(
        catalog: catalog,
        document: document,
        native: native,
        localPath: original.path,
      );
      expect(editing.readable, isTrue);
      expect(editing.isReflowableEpub, isTrue);
      expect(editing.canReadImages, isFalse);
      expect(editing.canAnchorPages, isFalse);
      expect(editing.history.current.chapters, isEmpty);

      editing.setField(EditorialField.title, '校订书名');
      editing.setField(EditorialField.publisher, '已核对的出版社');
      await editing.save();
      expect(catalog.browseDocument(document.id)!.publication.title, '校订书名');
      expect(
        catalog
            .editorialContent(document.id)!
            .metadata[EditorialField.publisher],
        '已核对的出版社',
      );
      expect(editing.dirty, isFalse);
      expect(document.epubPublication!.title, '原书名');
      expect(document.epubPublication!.navigation.single.title, '第一章');
      expect((await editing.readEmbeddedEpubChapters()).single.title, '第一章');

      // Metadata proposals remain useful, but a real spine section must never
      // become a fixed image-page anchor through a direct call or JSON import.
      editing.loadProposal(editing.exportJSON());
      final page = document.pageAt(0);
      final chapter = EditorialChapter(
        id: 'wrong-image-anchor',
        title: '按图片页码覆盖',
        pageIndex: 0,
        pageId: page.id.value,
        resource: page.sourceName,
      );
      expect(() => editing.replaceChapters([chapter]), throwsStateError);
      expect(editing.useFileChapters, throwsStateError);
      for (final chapters in [
        <Object?>[],
        [chapter.toJson()],
      ]) {
        final proposal =
            jsonDecode(editing.exportJSON()) as Map<String, dynamic>;
        final content = proposal['content'] as Map<String, dynamic>;
        content['overridesChapters'] = true;
        content['chapters'] = chapters;
        final encoded = jsonEncode(proposal);
        expect(() => editing.reviewProposal(encoded), throwsFormatException);
        expect(() => editing.loadProposal(encoded), throwsFormatException);
      }
      expect(editing.history.current.overridesChapters, isFalse);
      expect(editing.history.current.chapters, isEmpty);
      expect(editing.displayedFields[EditorialField.title], '校订书名');

      final exported = Directory('${workspace.path}/export');
      await expectLater(
        editing.publishCopyPair(exported.path),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('文字 EPUB'),
          ),
        ),
      );
      expect(native.digests, 0);
      expect(native.stages, 0);
      expect(exported.existsSync(), isFalse);

      final kindleOutput = File('${workspace.path}/kindle.epub');
      var pageCallbacks = 0;
      var renderCalls = 0;
      await expectLater(
        writeKindleEpub(
          document: document,
          output: kindleOutput,
          title: '校订书名',
          byteLimit: 1000000,
          cancellation: CancellationController().token,
          onPage: (_, _) => pageCallbacks++,
          render:
              (
                _,
                _,
                _, {
                required isCover,
                required quality,
                required scale,
                required enhanceContrast,
              }) async {
                renderCalls++;
                return [];
              },
        ),
        throwsA(
          isA<KindleEpubException>().having(
            (error) => error.message,
            'message',
            contains('文字 EPUB'),
          ),
        ),
      );
      expect(pageCallbacks, 0);
      expect(renderCalls, 0);
      expect(kindleOutput.existsSync(), isFalse);
      expect(await original.readAsBytes(), bytes);
    },
  );
}

class _GuardNative extends NativeEditorial {
  var digests = 0, stages = 0;

  @override
  Future<String> installationId({String namespace = ''}) async => 'test-device';

  @override
  Future<String> fileDigest(String path) async {
    digests++;
    throw StateError('Unexpected image EPUB digest');
  }

  @override
  Future<StagedComicCopy> stageEPUB({
    required String source,
    required String sha256,
    required Map<String, Uint8List> updates,
  }) async {
    stages++;
    throw StateError('Unexpected image EPUB staging');
  }
}

List<int> _textBook() {
  final entries = {
    'mimetype': 'application/epub+zip',
    'META-INF/container.xml': '''
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
<rootfile full-path="OPS/package.opf" media-type="application/oebps-package+xml"/>
</rootfiles></container>''',
    'OPS/package.opf': '''
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="uid">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:identifier id="uid">text-book</dc:identifier><dc:title>原书名</dc:title>
<dc:language>zh</dc:language><meta property="rendition:layout">reflowable</meta>
</metadata><manifest>
<item id="text" href="chapter.xhtml" media-type="application/xhtml+xml"/>
<item id="toc" href="toc.xhtml" media-type="application/xhtml+xml" properties="nav"/>
</manifest><spine><itemref idref="text"/></spine></package>''',
    'OPS/chapter.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第一章</title></head>
<body><h1>第一章</h1><p>这是可重排正文，不存在可用于 OCR 或漫画导出的图片页面。</p></body></html>''',
    'OPS/toc.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<head><title>目录</title></head><body><nav epub:type="toc"><ol>
<li><a href="chapter.xhtml">第一章</a></li></ol></nav></body></html>''',
  };
  final archive = Archive();
  for (final entry in entries.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(archive);
}
