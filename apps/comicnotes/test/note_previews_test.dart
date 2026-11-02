import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_export_service.dart';
import 'package:comicnotes/features/notes/note_previews.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'offline thumbnail shrinks a durable crop; detail keeps all pixels',
    () async {
      final root = await Directory.systemTemp.createTemp('note-preview-');
      addTearDown(() => root.delete(recursive: true));
      final attachments = NoteAttachments(root.path);
      final item = _item('large', region: NormalizedRect(.1, 0, .9, 1));
      await attachments.save(
        item.note,
        ResolvedAnnotationImage(
          bytes: _png(1000, 1600),
          quality: AnnotationImageQuality.original,
        ),
      );
      final previews = NoteThumbnails(
        (_) async => throw StateError('source is offline'),
        attachments: NoteAttachments(root.path),
      );
      addTearDown(previews.dispose);

      final thumbnail = img.decodePng((await previews.load(item))!)!;
      expect([thumbnail.width, thumbnail.height], [400, 800]);
      final full = img.decodePng((await previews.loadFull(item))!)!;
      expect([full.width, full.height], [800, 1600]);
      final durable = img.decodePng(
        (await attachments.read(item.note))!.bytes,
      )!;
      expect([durable.width, durable.height], [800, 1600]);
    },
  );

  test(
    'tiny crops are not enlarged; editing text reuses the same cached image',
    () async {
      final attachments = _CountingAttachments(_png(30, 60));
      final previews = NoteThumbnails(
        (_) async => throw StateError('offline'),
        attachments: attachments,
      );
      addTearDown(previews.dispose);
      final item = _item('small');
      final first = await previews.load(item);
      final edited = NoteGalleryItem(
        item.entry,
        Annotation.fromJson({
          ...item.note.toJson(),
          'body': 'later thought',
          'tags': ['构图'],
          'updatedAt': DateTime.utc(2026, 11, 2).toIso8601String(),
        }),
      );
      expect(identical(await previews.load(edited), first), isTrue);
      expect(attachments.reads, {'small': 1});
      final tiny = img.decodePng(first!)!;
      expect([tiny.width, tiny.height], [30, 60]);
      expect(first, attachments.bytes);
    },
  );

  test(
    'byte budget evicts least recently used images, retaining recent ones',
    () async {
      final attachments = _CountingAttachments(_png(40, 80));
      final previews = NoteThumbnails(
        (_) async => throw StateError('offline'),
        attachments: attachments,
        maxCacheBytes: attachments.bytes.lengthInBytes * 2,
      );
      addTearDown(previews.dispose);
      final a = _item('a'), b = _item('b'), c = _item('c');
      await previews.load(a);
      await previews.load(b);
      await previews.load(a); // a is now most recently used.
      await previews.load(c); // b is evicted to stay within two images' bytes.
      await previews.load(a);
      expect(attachments.reads['a'], 1);
      await previews.load(b);
      expect(attachments.reads['b'], 2);
      expect(attachments.reads['c'], 1);
    },
  );

  test('cache never retains more than 60 thumbnails', () async {
    final attachments = _CountingAttachments(_png(4, 4));
    final previews = NoteThumbnails(
      (_) async => throw StateError('offline'),
      attachments: attachments,
    );
    addTearDown(previews.dispose);
    for (var i = 0; i < 61; i++) {
      await previews.load(_item('note-$i'));
    }
    await previews.load(_item('note-60'));
    expect(attachments.reads['note-60'], 1);
    await previews.load(_item('note-0'));
    expect(attachments.reads['note-0'], 2);
  });

  test('bookmarks and disposed previews never open an image source', () async {
    var opens = 0;
    final previews = NoteThumbnails((_) async {
      opens++;
      throw StateError('source must not open');
    });
    final bookmark = _item('bookmark', kind: AnnotationKind.bookmark);
    expect(await previews.load(bookmark), isNull);
    expect(await previews.loadFull(bookmark), isNull);
    previews.dispose();
    expect(await previews.load(_item('after-close')), isNull);
    expect(await previews.loadFull(_item('after-close')), isNull);
    expect(opens, 0);
  });

  test(
    'source fallback crops once, closes handles and serializes image work',
    () async {
      final gate = Completer<void>();
      final documents = <_ImageDocument>[];
      final previews = NoteThumbnails((_) async {
        final document = _ImageDocument(
          _png(100, 80),
          gate: documents.isEmpty ? gate : null,
        );
        documents.add(document);
        return document;
      });
      addTearDown(previews.dispose);
      final item = _item('source', region: NormalizedRect(.25, 0, .75, 1));
      final first = previews.load(item);
      final duplicate = previews.load(item);
      final full = previews.loadFull(item);
      await Future<void>.delayed(Duration.zero);
      expect(documents, hasLength(1));
      gate.complete();
      final thumbnail = img.decodePng((await first)!)!;
      expect([thumbnail.width, thumbnail.height], [50, 80]);
      expect(identical(await duplicate, await first), isTrue);
      final detail = img.decodePng((await full)!)!;
      expect([detail.width, detail.height], [50, 80]);
      expect(documents, hasLength(2));
      expect(documents.every((document) => document.closed), isTrue);
    },
  );
}

Uint8List _png(int width, int height) =>
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: height)));

NoteGalleryItem _item(
  String id, {
  AnnotationKind kind = AnnotationKind.region,
  NormalizedRect? region,
}) {
  final entry = LibraryEntry(
    series: Series(id: const SeriesId('series'), title: '漫画'),
    publication: Publication(
      id: const PublicationId('volume'),
      seriesId: const SeriesId('series'),
      title: '第一卷',
    ),
    document: Document(
      id: const DocumentId('doc'),
      format: DocumentFormat.cbz,
      pageCount: 1,
      fingerprint: 'fingerprint',
    ),
  );
  return NoteGalleryItem(
    entry,
    Annotation(
      id: id,
      documentId: entry.document.id,
      pageId: 'page',
      pageIndex: 0,
      kind: kind,
      region: kind == AnnotationKind.region
          ? region ?? NormalizedRect(0, 0, 1, 1)
          : null,
      body: '',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    ),
  );
}

class _CountingAttachments extends NoteAttachments {
  _CountingAttachments(this.bytes) : super('/unused-preview-fixture');
  final Uint8List bytes;
  final reads = <String, int>{};

  @override
  Future<ResolvedAnnotationImage?> read(Annotation note) async {
    reads.update(note.id.value, (count) => count + 1, ifAbsent: () => 1);
    return ResolvedAnnotationImage(
      bytes: bytes,
      quality: AnnotationImageQuality.original,
      alreadyCropped: true,
    );
  }
}

class _ImageDocument extends ComicDocument {
  _ImageDocument(this.bytes, {this.gate});
  final Uint8List bytes;
  final Completer<void>? gate;
  bool closed = false;

  @override
  DocumentId get id => const DocumentId('doc');
  @override
  String get fingerprint => 'fingerprint';
  @override
  List<ComicPage> get pages => [
    ComicPage(
      id: const PageId('page'),
      index: 0,
      locator: _locator,
      size: bytes.length,
    ),
  ];
  @override
  List<DocumentPage> get documentPages => const [
    DocumentPage(
      id: PageId('page'),
      pageIndex: 0,
      sourceName: 'page.png',
      locator: _locator,
    ),
  ];
  @override
  Future<Uint8List> readPage(int index) async {
    await gate?.future;
    return bytes;
  }

  @override
  void close() => closed = true;
}

const _locator = SourcePageLocator(
  entryName: 'page.png',
  entryOccurrence: 0,
  archiveOrder: 0,
  uncompressedSize: 4,
  crc32: 0,
);
