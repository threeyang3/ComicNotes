import 'dart:async';
import 'dart:convert';

import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/reader/epub_reader_screen.dart';
import 'package:comicnotes/features/translation/japanese_lookup_dialog.dart';
import 'package:comicnotes/features/translation/translation_settings.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _selected = '彼女は気が利く人だ。';
const _selectionCfi = 'epubcfi(/6/2[first]!/4/2,/1:0,/1:10)';

void main() {
  testWidgets(
    'EPUB study is opt-in and saves a source snapshot with the novel module off',
    (tester) async {
      final harness = await _mount(tester);
      harness.select();
      await tester.pump();
      expect(find.text('翻译 / 查词'), findsNothing);
      expect(find.text('保存摘录'), findsNothing);
      expect(harness.platformCalls, isEmpty);

      await _enable(tester);
      harness.select();
      await tester.pump();
      expect(find.text('翻译 / 查词'), findsOneWidget);
      expect(find.text('保存摘录'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('epub-study-selection')));
      await tester.pumpAndSettle();
      expect(find.byType(JapaneseLookupDialog), findsOneWidget);
      expect(_field(tester, 'japanese-query-term').text, _selected);
      expect(
        find.byKey(const ValueKey('japanese-query-save-note')),
        findsNothing,
      );
      expect(harness.platformCalls, isEmpty);

      // WebKit clears selection when the modal receives focus. A subsequent
      // native event must not change the saved source of an already-open query.
      harness.surface.onSelection!(null);
      harness.select(
        text: '別の文章。',
        cfi: 'epubcfi(/6/4[second]!/4/2,/1:0,/1:5)',
        href: 'OPS/second.xhtml',
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-term')),
        '気が利く',
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-translation')),
        '很周到',
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      final entry = harness.vocabulary.list().single;
      expect(entry.term, '気が利く');
      expect(entry.translation, '很周到');
      expect(entry.documentId, harness.document.id.value);
      expect(entry.pageId, isNull);
      expect(entry.pageIndex, isNull);
      expect(entry.region, isNull);
      expect(entry.textSource!.quote, _selected);
      expect(entry.textSource!.cfi, _selectionCfi);
      expect(entry.textSource!.href, 'OPS/first.xhtml');
      expect(entry.textSource!.fingerprint, harness.document.fingerprint);
      expect(entry.textSource!.chapterTitle, '第一章');
      expect(entry.textSource!.bookTitle, '合成日语小说');
      expect(entry.textSource!.prefix, '前文。');
      expect(entry.textSource!.suffix, '後文。');
      expect(harness.document.imageReads, 0);
      expect(harness.platformCalls, isEmpty);
      expect(harness.paused.last, isTrue);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(harness.paused.last, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'turning study off retains note actions and enabling notes is independent',
    (tester) async {
      final harness = await _mount(tester, notesEnabled: true);
      await _enable(tester);
      harness.select();
      await tester.pump();
      expect(find.text('翻译 / 查词'), findsOneWidget);
      expect(find.text('保存摘录'), findsOneWidget);

      harness.novels.disable();
      await tester.pump();
      expect(find.text('翻译 / 查词'), findsOneWidget);
      expect(find.text('保存摘录'), findsNothing);
      harness.novels.enable();
      await tester.pump();
      await _toggle(tester);
      expect(find.text('翻译 / 查词'), findsNothing);
      expect(find.text('保存摘录'), findsOneWidget);
      await tester.tap(find.text('保存摘录'));
      await tester.pumpAndSettle();
      expect(harness.novels.notes().single.anchor.quote, _selected);
      expect(harness.platformCalls, isEmpty);
    },
  );

  testWidgets(
    'study note review can be cancelled and then saves the original anchor',
    (tester) async {
      final harness = await _mount(tester, notesEnabled: true);
      await _enable(tester);
      harness.select();
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('epub-study-selection')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-term')),
        '気が利く',
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-translation')),
        '能体贴周到地照顾别人。',
      );
      await tester.enterText(
        find.byKey(const ValueKey('japanese-query-reading')),
        'きがきく',
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(find.text('保存日语阅读笔记'), findsOneWidget);
      expect(find.byType(SelectableText), findsWidgets);
      final draft = _field(tester, 'novel-note-body').text;
      expect(draft, contains('查询词句\n気が利く'));
      expect(draft, contains('译文\n能体贴周到地照顾别人。'));
      expect(draft, contains('读音\nきがきく'));
      expect(_field(tester, 'novel-note-tags').text, '日语学习');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(harness.novels.notes(), isEmpty);
      expect(_field(tester, 'japanese-query-translation').text, '能体贴周到地照顾别人。');

      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('novel-note-body')),
        '$draft\n\n我的记忆方法：注意他人的需要。',
      );
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      final note = harness.novels.notes().single;
      expect(note.anchor.quote, _selected);
      expect(note.anchor.cfi, _selectionCfi);
      expect(note.anchor.documentId, harness.document.id);
      expect(note.anchor.fingerprint, harness.document.fingerprint);
      expect(note.body, contains('我的记忆方法'));
      expect(note.kind, LightNovelNoteKind.note);
      expect(note.tags, ['日语学习']);
      expect(harness.vocabulary.list(), isEmpty);
      expect(harness.platformCalls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a paragraph is kept complete and long vocabulary collection is rejected',
    (tester) async {
      final harness = await _mount(tester, notesEnabled: true);
      await _enable(tester);
      final paragraph = List.filled(2100, 'あ').join();
      harness.select(text: paragraph);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('epub-study-selection')));
      await tester.pumpAndSettle();
      expect(_field(tester, 'japanese-query-term').text, paragraph);
      expect(
        tester
            .widget<JapaneseLookupDialog>(find.byType(JapaneseLookupDialog))
            .allowParagraph,
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      expect(harness.vocabulary.list(), isEmpty);
      expect(_field(tester, 'japanese-query-term').text, paragraph);
      await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
      await tester.pumpAndSettle();
      expect(find.text('保存日语阅读笔记'), findsOneWidget);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(harness.novels.notes().single.anchor.quote, paragraph);
      expect(harness.platformCalls, isEmpty);
    },
  );

  testWidgets('stale reader callbacks cannot save a word or a study note', (
    tester,
  ) async {
    final harness = await _mount(tester, notesEnabled: true);
    await _enable(tester);
    harness.select();
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('epub-study-selection')));
    await tester.pumpAndSettle();
    harness.current = false;
    await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
    await tester.pumpAndSettle();
    expect(harness.vocabulary.list(), isEmpty);
    await tester.tap(find.byKey(const ValueKey('japanese-query-save-note')));
    await tester.pumpAndSettle();
    expect(find.text('保存日语阅读笔记'), findsNothing);
    expect(harness.novels.notes(), isEmpty);
    expect(_field(tester, 'japanese-query-term').text, _selected);
    expect(harness.platformCalls, isEmpty);
  });

  testWidgets('selection study and note actions wrap in a narrow reader', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final harness = await _mount(tester, notesEnabled: true);
    await _enable(tester);
    harness.select();
    await tester.pumpAndSettle();
    expect(find.text('翻译 / 查词'), findsOneWidget);
    expect(find.text('加入生词本'), findsOneWidget);
    expect(find.text('保存摘录'), findsOneWidget);
    expect(find.text('写笔记'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'vocabulary is reachable from secondary settings without enabling study',
    (tester) async {
      var opens = 0;
      final pending = Completer<void>();
      final harness = await _mount(
        tester,
        onOpenVocabulary: () {
          opens++;
          return pending.future;
        },
      );
      await tester.tap(find.byTooltip('文字与排版'));
      await tester.pumpAndSettle();
      await _scrollSettingsTo(
        tester,
        find.byKey(const ValueKey('epub-study-vocabulary')),
      );
      await tester.tap(find.byKey(const ValueKey('epub-study-vocabulary')));
      await tester.pump();
      expect(opens, 1);
      expect(harness.paused.last, isTrue);
      expect(harness.platformCalls, isEmpty);
      pending.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭文字与排版'));
      await tester.pumpAndSettle();
      expect(harness.paused.last, isFalse);
      harness.select();
      await tester.pump();
      expect(find.text('翻译 / 查词'), findsNothing);
    },
  );

  testWidgets(
    'an invalid native selection cannot reuse a previously selected phrase',
    (tester) async {
      final harness = await _mount(tester);
      await _enable(tester);
      harness.select();
      await tester.pump();
      expect(find.text('翻译 / 查词'), findsOneWidget);
      harness.select(href: 'https://example.invalid/chapter.xhtml');
      await tester.pump();
      expect(find.text('翻译 / 查词'), findsNothing);
      expect(harness.vocabulary.list(), isEmpty);
      expect(harness.platformCalls, isEmpty);
    },
  );
}

TextEditingController _field(WidgetTester tester, String key) =>
    tester.widget<TextField>(find.byKey(ValueKey(key))).controller!;

Future<void> _enable(WidgetTester tester) => _toggle(tester);

Future<void> _toggle(WidgetTester tester) async {
  await tester.tap(find.byTooltip('文字与排版'));
  await tester.pumpAndSettle();
  final control = find.byKey(const ValueKey('epub-study-enable'));
  await _scrollSettingsTo(tester, control);
  await tester.tap(control);
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('关闭文字与排版'));
  await tester.pumpAndSettle();
}

Future<void> _scrollSettingsTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    220,
    scrollable: find
        .descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        )
        .first,
  );
  await tester.pumpAndSettle();
  // The last lazy child updates the scroll extent after its first layout.
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pumpAndSettle();
}

Future<_Harness> _mount(
  WidgetTester tester, {
  bool notesEnabled = false,
  Future<void> Function()? onOpenVocabulary,
}) async {
  final harness = _Harness(notesEnabled: notesEnabled);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final name in ['comicnotes/translation', 'comicnotes/platform']) {
    messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
      harness.platformCalls.add('$name/${call.method}');
      return null;
    });
  }
  addTearDown(() async {
    // Dispose the reader and its document before releasing the in-memory DB.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    harness.novels.dispose();
    harness.database.dispose();
    for (final name in ['comicnotes/translation', 'comicnotes/platform']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), null);
    }
  });
  await tester.pumpWidget(
    MaterialApp(
      home: EpubReaderScreen(
        document: harness.document,
        title: '合成日语小说',
        translationSettings: TranslationSettingsStore(),
        vocabulary: harness.vocabulary,
        lightNovels: harness.novels,
        seriesId: const SeriesId('study-series'),
        publicationId: const PublicationId('study-publication'),
        isCurrent: () => harness.current,
        onOpenVocabulary: onOpenVocabulary,
        onPaused: harness.paused.add,
        surfaceBuilder: (view) {
          harness.surface = view;
          return const SizedBox.expand();
        },
      ),
    ),
  );
  harness.surface.onReady!();
  await tester.pump();
  return harness;
}

class _Harness {
  _Harness({required bool notesEnabled}) {
    if (notesEnabled) novels.install();
  }

  final database = sqlite3.openInMemory();
  late final vocabulary = SqliteVocabularyStore(database);
  final document = _TextDocument();
  final novels = LightNovelStore();
  final platformCalls = <String>[];
  final paused = <bool>[];
  late NativeEpubView surface;
  bool current = true;

  void select({
    String text = _selected,
    String cfi = _selectionCfi,
    String href = 'OPS/first.xhtml',
  }) => surface.onSelection!({
    'text': text,
    'cfi': cfi,
    'href': href,
    'prefix': '前文。',
    'suffix': '後文。',
  });
}

class _TextDocument extends ComicDocument implements EpubResourceDocument {
  int imageReads = 0;
  int closes = 0;

  @override
  DocumentId get id => const DocumentId('epub-study-document');

  @override
  String get fingerprint => 'epub-text-v1:study-fixture';

  @override
  final EpubPublication epubPublication = EpubPublication(
    packagePath: 'OPS/package.opf',
    title: '合成日语小说',
    rightToLeft: false,
    spine: const [
      EpubSpineItem(
        index: 0,
        path: 'OPS/first.xhtml',
        mediaType: 'application/xhtml+xml',
        title: '第一章',
      ),
      EpubSpineItem(
        index: 1,
        path: 'OPS/second.xhtml',
        mediaType: 'application/xhtml+xml',
        title: '第二章',
      ),
    ],
    navigation: const [],
  );

  @override
  late final List<ComicPage> pages = [
    for (final item in epubPublication.spine)
      ComicPage(
        id: PageId('${id.value}/${item.index}'),
        index: item.index,
        name: item.title,
        size: 40,
        chapterResource: item.path,
        locator: SourcePageLocator(
          entryName: item.path,
          entryOccurrence: 0,
          archiveOrder: item.index,
          uncompressedSize: 40,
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
        fingerprint: fingerprint,
      ),
  ];

  @override
  Future<Uint8List> readPage(int index) async {
    imageReads++;
    throw StateError('EPUB study must never read a raster page');
  }

  @override
  Future<EpubResource> readEpubResource(String path) async => EpubResource(
    bytes: Uint8List.fromList(utf8.encode('<p>$_selected</p>')),
    mediaType: 'application/xhtml+xml',
  );

  @override
  void close() => closes++;
}
