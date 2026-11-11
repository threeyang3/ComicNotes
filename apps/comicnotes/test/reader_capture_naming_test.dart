import 'dart:io';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_capture_prompt.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

void main() {
  testWidgets(
    'bookmarks save defaults before naming and survive database reopen',
    (tester) async {
      final fixture = _Fixture();
      await fixture.mount(tester);
      await _captureMenu(tester, '页面书签');
      final note = fixture.notes.forDocument(fixture.first.id).single;
      expect(note.kind, AnnotationKind.bookmark);
      expect(note.title, '页面书签 · 第 1 页');
      expect(note.pageId, fixture.first.pageAt(0).id);
      expect(note.source!.seriesTitle, '测试系列');
      expect(find.byType(NoteCapturePromptHost), findsOneWidget);
      expect(_prompt, findsOneWidget);
      // The prompt does not take the reading keys until its editor is opened.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('2 / 3'), findsOneWidget);
      final reads = fixture.first.reads;
      await tester.tap(_name);
      await tester.pump();
      await tester.enterText(_title, '故事开始的地方');
      await tester.tap(_save);
      await tester.pumpAndSettle();
      final saved = fixture.notes.forDocument(fixture.first.id).single;
      expect(saved.id, note.id);
      expect(saved.pageId, note.pageId);
      expect(saved.title, '故事开始的地方');
      expect(saved.source!.toJson(), note.source!.toJson());
      expect(_prompt, findsNothing);
      expect(fixture.first.reads, reads);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      final reopened = sqlite3.open(fixture.databasePath);
      try {
        final restored = SqliteAnnotationStore(
          reopened,
        ).forDocument(fixture.first.id).single;
        expect(restored.toJson(), saved.toJson());
      } finally {
        reopened.dispose();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'region favorite renames without replacing or rereading its image',
    (tester) async {
      final fixture = _Fixture();
      await fixture.mount(tester);
      await _captureMenu(tester, '收藏画面');
      final canvas = find
          .byWidgetPredicate(
            (widget) => widget is AnnotationCanvas && widget.enabled,
          )
          .hitTestable()
          .first;
      final bounds = tester.getRect(canvas);
      await tester.timedDragFrom(
        bounds.topLeft + Offset(bounds.width * .1, bounds.height * .1),
        Offset(bounds.width * .3, bounds.height * .25),
        const Duration(milliseconds: 300),
      );
      await _pumpUntil(
        tester,
        () => fixture.notes.forDocument(fixture.first.id).isNotEmpty,
        'durable region capture',
      );
      await tester.pumpAndSettle();
      final note = fixture.notes.forDocument(fixture.first.id).single;
      expect(note.kind, AnnotationKind.region);
      expect(note.title, '画面收藏 · 第 1 页 · 左上');
      expect(note.region!.right, lessThan(.6));
      expect(_prompt, findsOneWidget);
      final image = await tester.runAsync(() => fixture.attachments.read(note));
      expect(image, isNotNull);
      final attachmentPath = fixture.attachments.managedPath(note);
      final reads = fixture.first.reads;

      await tester.tap(_name);
      await tester.pump();
      await tester.enterText(_title, '清晨的窗边');
      await tester.tap(_save);
      await tester.pumpAndSettle();
      final saved = fixture.notes.forDocument(fixture.first.id).single;
      expect(saved.title, '清晨的窗边');
      expect(saved.id, note.id);
      expect(saved.pageId, note.pageId);
      expect(saved.region!.toJson(), note.region!.toJson());
      expect(saved.source!.toJson(), note.source!.toJson());
      expect(fixture.attachments.managedPath(saved), attachmentPath);
      final renamedImage = await tester.runAsync(
        () => fixture.attachments.read(saved),
      );
      expect(renamedImage!.bytes, image!.bytes);
      expect(renamedImage.provenance, image.provenance);
      expect(fixture.first.reads, reads);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('renaming a capture preserves a newer note draft in the reader', (
    tester,
  ) async {
    final fixture = _Fixture();
    await fixture.mount(tester);
    await _captureMenu(tester, '页面书签');
    final bookmark = fixture.notes.forDocument(fixture.first.id).single;
    await _captureMenu(tester, '整页笔记');
    final body = find.byKey(const ValueKey('note-body'));
    await tester.enterText(body, '另一个尚未保存的想法');
    await tester.tap(_name);
    await tester.pump();
    await tester.enterText(_title, '先前的书签');
    await tester.tap(_save);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(body).controller!.text, '另一个尚未保存的想法');
    final saved = fixture.notes.forDocument(fixture.first.id).single;
    expect(saved.id, bookmark.id);
    expect(saved.title, '先前的书签');
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'changing volume disposes naming input and keeps the saved default',
    (tester) async {
      final fixture = _Fixture();
      await fixture.mount(tester);
      await _captureMenu(tester, '页面书签');
      final note = fixture.notes.forDocument(fixture.first.id).single;
      await tester.tap(_name);
      await tester.pump();
      await tester.enterText(_title, '未保存的输入');
      await tester.tap(find.byTooltip('下一卷'));
      await _pumpUntil(
        tester,
        () =>
            tester
                .widget<ComicReaderScreen>(find.byType(ComicReaderScreen))
                .document
                .id ==
            fixture.second.id,
        'second volume',
      );
      await tester.pumpAndSettle();
      expect(_prompt, findsNothing);
      expect(_title, findsNothing);
      expect(
        fixture.notes.forDocument(fixture.first.id).single.toJson(),
        note.toJson(),
      );
      await tester.pump(const Duration(seconds: 10));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}

final _prompt = find.byKey(const ValueKey('note-capture-prompt'));
final _name = find.byKey(const ValueKey('note-capture-name'));
final _title = find.byKey(const ValueKey('note-capture-title'));
final _save = find.byKey(const ValueKey('note-capture-save'));

Future<void> _captureMenu(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('添加笔记'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready,
  String label,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Timed out waiting for $label');
}

class _Fixture {
  _Fixture() {
    final temporary = Directory.systemTemp.createTempSync(
      'reader-note-naming-',
    );
    addTearDown(() => temporary.deleteSync(recursive: true));
    databasePath = '${temporary.path}/notes.sqlite';
    final database = sqlite3.open(databasePath);
    addTearDown(database.dispose);
    notes = SqliteAnnotationStore(database);
    attachments = NoteAttachments('${temporary.path}/images');
  }

  final first = _Document('first', 1);
  final second = _Document('second', 2);
  late final String databasePath;
  late final SqliteAnnotationStore notes;
  late final NoteAttachments attachments;

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final series = Series(id: const SeriesId('series'), title: '测试系列');
    final catalog = MemoryLibraryCatalog([
      for (final document in [first, second])
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId(document.id.value),
            seriesId: series.id,
            title: '第 ${document.number} 卷',
            number: document.number,
          ),
          document: Document(
            id: document.id,
            format: DocumentFormat.cbz,
            pageCount: document.pageCount,
          ),
        ),
    ]);
    final launcher = ReaderLauncher(
      catalog: catalog,
      annotationStore: notes,
      attachments: attachments,
      openDocument: (id) async => id == first.id ? first : second,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: TargetPlatform.linux),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => launcher.open(context, first.id),
              child: const Text('Open reader'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open reader'));
    await _pumpUntil(
      tester,
      () => tester
          .widgetList<RawImage>(find.byType(RawImage))
          .any((image) => image.image != null),
      'reader page',
    );
    await tester.pumpAndSettle();
  }
}

class _Document extends ComicDocument {
  _Document(String id, this.number) : id = DocumentId(id);

  @override
  final DocumentId id;
  final int number;
  int reads = 0;

  @override
  String get fingerprint => 'fingerprint-${id.value}';

  static final _image = Uint8List.fromList(
    img.encodePng(img.Image(width: 320, height: 480)),
  );

  @override
  late final List<ComicPage> pages = [
    for (var index = 0; index < 3; index++)
      ComicPage(
        id: PageId('${id.value}-$index'),
        index: index,
        name: '$index.png',
        size: _image.length,
        locator: SourcePageLocator(
          entryName: '$index.png',
          entryOccurrence: 0,
          archiveOrder: index,
          uncompressedSize: _image.length,
          crc32: 0,
        ),
      ),
  ];

  @override
  List<DocumentPage> get documentPages => [
    for (final page in pages)
      DocumentPage(
        id: page.id,
        pageIndex: page.index,
        sourceName: page.name,
        locator: page.locator,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    reads++;
    return _image;
  }

  @override
  void close() {}
}
