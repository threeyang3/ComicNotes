import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes/features/reader/epub_reader_screen.dart';
import 'package:comicnotes/features/reader/epub_reader_state.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes/features/translation/vocabulary_dialog.dart';
import 'package:comicnotes/features/translation/vocabulary_source.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _source = VocabularyTextSource(
  fingerprint: 'epub-text-v1:study',
  href: 'OPS/chapter.xhtml',
  cfi: 'epubcfi(/6/2!/4/2,/1:0,/1:7)',
  quote: '彼女は気が利く。',
  prefix: '前文。',
  suffix: '続き。',
  chapterTitle: '第一章',
  bookTitle: '合成小説 第一巻',
);
const _resume = EpubReaderLocation(
  cfi: 'epubcfi(/6/2!/4/2/1:100)',
  href: 'OPS/chapter.xhtml',
  spineIndex: 0,
  page: 7,
  pageCount: 12,
);

void main() {
  test('source resolution rejects another edition and a missing original', () {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final vocabulary = SqliteVocabularyStore(
      database,
    ).add(term: '気が利く', documentId: 'study-epub', textSource: _source);
    final original = _entry();
    final target = resolveVocabularyTextSource(
      MemoryLibraryCatalog([original]),
      vocabulary,
    );
    expect(target.anchor.documentId, original.document.id);
    expect(target.anchor.cfi, _source.cfi);
    expect(target.anchor.quote, _source.quote);
    expect(
      () => resolveVocabularyTextSource(
        MemoryLibraryCatalog([_entry(fingerprint: 'epub-text-v1:changed')]),
        vocabulary,
      ),
      throwsA(isA<VocabularySourceUnavailable>()),
    );
    expect(
      () => resolveVocabularyTextSource(
        MemoryLibraryCatalog([_entry(id: 'other-edition')]),
        vocabulary,
      ),
      throwsA(isA<VocabularySourceUnavailable>()),
    );
  });

  testWidgets(
    'vocabulary opens an exact EPUB lookup with shared settings and preserves resume',
    (tester) async {
      final root = Directory.systemTemp.createTempSync(
        'epub-study-navigation-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = SqliteLibraryCatalog(database)..add(_entry());
      final preferences =
          ReaderPreferencesStore(
              file: File('${root.path}/reader-preferences.json'),
            )
            ..epub.saveLocation('study-epub', _source.fingerprint, _resume)
            ..rememberLastRead('continued-book');
      addTearDown(preferences.dispose);
      final settings = TranslationSettingsStore.forPreferencesFile(
        preferences.file,
      );
      settings.save(
        const TranslationSettings(
          provider: ReadingTranslationProvider.online,
          endpoint: 'https://example.test/v1/chat/completions',
          model: 'shared-model',
          translationPrompt: '保留人物语气的自定义提示词',
          explanationPrompt: '沿用已有语法解释提示词',
        ),
      );
      final phrase = catalog.vocabulary.add(
        term: '気が利く',
        translation: '体贴',
        documentId: 'study-epub',
        textSource: _source,
      );
      final document = _TextDocument();
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        openDocument: (_) async => document,
        preferences: preferences,
      );
      await _mountVocabulary(tester, catalog.vocabulary, launcher);
      await tester.tap(find.byKey(ValueKey('vocabulary-source-${phrase.id}')));
      await tester.pumpAndSettle();
      final reader = tester.widget<EpubReaderScreen>(
        find.byType(EpubReaderScreen),
      );
      expect(reader.lookupOnly, isTrue);
      expect(
        reader.translationSettings!.value.toJson(),
        settings.value.toJson(),
      );
      expect(reader.vocabulary, same(catalog.vocabulary));
      expect(reader.lightNovels, isNull);
      final surface = tester.widget<NativeEpubView>(
        find.byType(NativeEpubView),
      );
      expect(surface.initialLocation!['cfi'], _source.cfi);
      surface.onReady!();
      surface.onLocation!({..._resume.toJson(), 'page': 1, 'cfi': _source.cfi});
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        preferences.epub.locationFor('study-epub', _source.fingerprint),
        _resume,
      );
      expect(preferences.lastReadDocumentId, 'continued-book');
      expect(catalog.browseDocument(document.id)!.progress, isNull);

      // The production host guard must stay valid while its own study modal is
      // visible. Opening that modal performs no OCR, key reads, or translation.
      await tester.tap(find.byTooltip('文字与排版'));
      await tester.pumpAndSettle();
      final toggle = find.byKey(const ValueKey('epub-study-enable'));
      await tester.scrollUntilVisible(
        toggle,
        220,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(toggle), alignment: .5);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pump();
      await tester.tap(find.byTooltip('关闭文字与排版'));
      await tester.pumpAndSettle();
      surface.onSelection!({
        'href': _source.href,
        'cfi': _source.cfi,
        'text': _source.quote,
        'prefix': _source.prefix,
        'suffix': _source.suffix,
        'spineIndex': 0,
      });
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('epub-study-selection')));
      await tester.pumpAndSettle();
      expect(reader.isCurrent!(), isTrue);
      await tester.ensureVisible(
        find.byKey(const ValueKey('japanese-query-save')),
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      expect(catalog.vocabulary.list(), hasLength(2));
      expect(catalog.vocabulary.list().first.textSource!.cfi, _source.cfi);
      await tester.tap(find.widgetWithText(TextButton, '关闭'));
      await tester.pumpAndSettle();
      expect(document.imageReads, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(document.closes, 1);
      expect(
        preferences.epub.locationFor('study-epub', _source.fingerprint),
        _resume,
      );
      expect(preferences.lastReadDocumentId, 'continued-book');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'returning from a vocabulary lookup restores the already-open reader',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = SqliteLibraryCatalog(database)..add(_entry());
      final preferences = ReaderPreferencesStore()
        ..epub.saveLocation('study-epub', _source.fingerprint, _resume);
      addTearDown(preferences.dispose);
      final phrase = catalog.vocabulary.add(
        term: '気が利く',
        documentId: 'study-epub',
        textSource: _source,
      );
      final documents = <_TextDocument>[];
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        preferences: preferences,
        openDocument: (_) async {
          final document = _TextDocument();
          documents.add(document);
          return document;
        },
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    launcher.open(context, const DocumentId('study-epub')),
                child: const Text('打开原书'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开原书'));
      await tester.pumpAndSettle();
      final original = tester.widget<EpubReaderScreen>(
        find.byType(EpubReaderScreen),
      );
      final originalSurface = tester.widget<NativeEpubView>(
        find.byType(NativeEpubView),
      );
      originalSurface.onReady!();
      originalSurface.onLocation!(_resume.toJson());
      await tester.pump(const Duration(milliseconds: 400));
      final originalProgress = catalog
          .browseDocument(documents.first.id)!
          .progress;
      final vocabularyClosed = original.onOpenVocabulary!();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('vocabulary-source-${phrase.id}')));
      await tester.pumpAndSettle();
      expect(documents, hasLength(2));
      final lookup = tester.widget<EpubReaderScreen>(
        find.byType(EpubReaderScreen),
      );
      expect(lookup.lookupOnly, isTrue);
      expect(lookup.document, same(documents.last));
      final lookupSurface = tester.widget<NativeEpubView>(
        find.byType(NativeEpubView),
      );
      expect(lookupSurface.initialLocation!['cfi'], _source.cfi);
      lookupSurface.onReady!();
      lookupSurface.onLocation!({
        ..._resume.toJson(),
        'cfi': _source.cfi,
        'page': 1,
      });
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pageBack();
      await tester.pumpAndSettle();
      await vocabularyClosed;
      expect(
        tester.widget<EpubReaderScreen>(find.byType(EpubReaderScreen)).document,
        same(documents.first),
      );
      expect(documents.first.closes, 0);
      expect(documents.last.closes, 1);
      expect(
        preferences.epub.locationFor('study-epub', _source.fingerprint),
        _resume,
      );
      expect(
        catalog.browseDocument(documents.first.id)!.progress!.updatedAt,
        originalProgress!.updatedAt,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(documents.first.closes, 1);
      expect(documents.every((document) => document.imageReads == 0), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'opening bytes from a changed EPUB rejects the saved source without losing vocabulary',
    (tester) async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      final catalog = SqliteLibraryCatalog(database)..add(_entry());
      final saved = catalog.vocabulary.add(
        term: '気が利く',
        documentId: 'study-epub',
        notes: '保留我自己的解释',
        textSource: _source,
      );
      final document = _TextDocument(fingerprint: 'epub-text-v1:changed-bytes');
      final launcher = ReaderLauncher(
        catalog: catalog,
        annotationStore: MemoryAnnotationStore(),
        openDocument: (_) async => document,
      );
      await _mountVocabulary(tester, catalog.vocabulary, launcher);
      await tester.tap(find.byKey(ValueKey('vocabulary-source-${saved.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(EpubReaderScreen), findsNothing);
      expect(find.textContaining('原文件版本已变化'), findsOneWidget);
      expect(document.closes, 1);
      expect(catalog.vocabulary.get(saved.id)!.notes, '保留我自己的解释');
      expect(catalog.browseDocument(document.id)!.progress, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

Future<void> _mountVocabulary(
  WidgetTester tester,
  SqliteVocabularyStore vocabulary,
  ReaderLauncher launcher,
) async {
  tester.view.physicalSize = const Size(1100, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showVocabularyDialog(
              context,
              store: vocabulary,
              onOpenSource: (entry) =>
                  launcher.openVocabularySource(context, entry),
            ),
            child: const Text('打开生词本'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开生词本'));
  await tester.pumpAndSettle();
}

LibraryEntry _entry({
  String id = 'study-epub',
  String fingerprint = 'epub-text-v1:study',
}) => LibraryEntry(
  series: Series(id: const SeriesId('study-series'), title: '合成小説'),
  publication: Publication(
    id: const PublicationId('study-volume'),
    seriesId: const SeriesId('study-series'),
    title: '第一巻',
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.epub,
    fingerprint: fingerprint,
    pageCount: 1,
  ),
);

class _TextDocument extends ComicDocument implements EpubResourceDocument {
  _TextDocument({this.fingerprint = 'epub-text-v1:study'});
  int imageReads = 0, closes = 0;
  @override
  DocumentId get id => const DocumentId('study-epub');
  @override
  final String fingerprint;
  @override
  final EpubPublication epubPublication = EpubPublication(
    packagePath: 'OPS/package.opf',
    title: '合成小説',
    rightToLeft: false,
    navigation: const [
      EpubNavigationItem(
        title: '第一章',
        href: 'OPS/chapter.xhtml',
        spineIndex: 0,
      ),
    ],
    spine: const [
      EpubSpineItem(
        index: 0,
        path: 'OPS/chapter.xhtml',
        mediaType: 'application/xhtml+xml',
        title: '第一章',
      ),
    ],
  );
  @override
  List<ComicPage> get pages => const [
    ComicPage(
      id: PageId('study-epub/chapter'),
      index: 0,
      name: '第一章',
      size: 40,
      chapterResource: 'OPS/chapter.xhtml',
      locator: SourcePageLocator(
        entryName: 'OPS/chapter.xhtml',
        entryOccurrence: 0,
        archiveOrder: 0,
        uncompressedSize: 40,
        crc32: 0,
      ),
    ),
  ];
  @override
  List<DocumentPage> get documentPages => [
    DocumentPage(
      id: pages.single.id,
      pageIndex: 0,
      sourceName: '第一章',
      locator: pages.single.locator,
      fingerprint: fingerprint,
    ),
  ];
  @override
  Future<Uint8List> readPage(int index) async {
    imageReads++;
    throw StateError('EPUB study must read text directly');
  }

  @override
  Future<EpubResource> readEpubResource(String path) async => EpubResource(
    bytes: Uint8List.fromList([60, 112, 62, 60, 47, 112, 62]),
    mediaType: 'application/xhtml+xml',
  );
  @override
  void close() => closes++;
}
