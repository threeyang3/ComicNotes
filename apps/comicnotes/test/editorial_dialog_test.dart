import 'dart:async';

import 'package:comicnotes/features/editorial/editorial_dialog.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/translation/japanese_lookup_dialog.dart';
import 'package:comicnotes/features/translation/japanese_text_selection.dart';
import 'package:comicnotes/features/translation/vocabulary_dialog.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

void main() {
  testWidgets(
    'editorial tabs paint on a light Material surface in light mode',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      await _openEditor(
        tester,
        _session(fixture, EditorialTestNative()),
        theme: CNTheme.light(),
      );

      for (final label in ['资料', '文字识别']) {
        final tab = find.widgetWithText(ChoiceChip, label);
        expect(tester.widget<ChoiceChip>(tab).selected, isFalse);
        final labelElement = tester.element(
          find.descendant(of: tab, matching: find.text(label)),
        );
        // The transparent unselected chip ink reveals this Material canvas.
        expect(Material.of(labelElement).color, Colors.white);
      }
      await _selectTab(tester, '资料');
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '资料'))
            .selected,
        isTrue,
      );
    },
  );

  testWidgets(
    'current-page chapter is only persisted after saving the editor',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = _session(fixture, EditorialTestNative());
      EditorialResult? result;
      await _openEditor(
        tester,
        session,
        pageIndex: 1,
        onResult: (value) => result = value,
      );

      await tester.tap(find.text('当前页建章节'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(_formField('文件起始页（1–3）')).controller!.text,
        '2',
      );
      await tester.enterText(_formField('章节标题'), '第二话 · 当前阅读页');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      final chapter = session.history.current.chapters.last;
      expect(chapter.title, '第二话 · 当前阅读页');
      expect(chapter.pageIndex, 1);
      expect(chapter.pageId, fixture.document.pageAt(1).id.value);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);

      await tester.tap(find.text('保存到书库'));
      await tester.pumpAndSettle();
      final saved = fixture.catalog.editorialContent(editorialBook)!;
      expect(saved.overridesChapters, isTrue);
      expect(saved.chapters.last.title, chapter.title);
      expect(saved.chapters.last.pageId, chapter.pageId);
      expect(
        fixture.catalog.chapterCache(editorialBook)!.chapters.last.pageIndex,
        1,
      );
      expect(find.text('已保存到书库，原文件保持原样。'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(result?.saved, isTrue);
      expect(find.byType(EditorialDialog), findsNothing);
    },
  );

  testWidgets(
    'fill missing metadata preserves manual authors and explicit clears',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = _session(
        fixture,
        EditorialTestNative(),
        suggestions: const [
          MetadataSuggestion(EditorialField.writer, '来源作者', '缓存来源'),
          MetadataSuggestion(EditorialField.publisher, '来源出版社', '缓存来源'),
          MetadataSuggestion(EditorialField.originalTitle, '原文タイトル', '缓存来源'),
        ],
      );
      await _openEditor(tester, session);
      await _selectTab(tester, '资料');
      await tester.pumpAndSettle();
      await tester.tap(find.text('补全缺失资料'));
      await tester.pumpAndSettle();
      expect(session.displayedFields[EditorialField.writer], '手工作者');
      expect(session.displayedFields[EditorialField.originalTitle], '原文タイトル');

      await _enterMetadata(tester, EditorialField.writer, '用户校正作者');
      await _enterMetadata(tester, EditorialField.publisher, '');
      expect(
        session.history.current.metadata.containsKey(EditorialField.publisher),
        isTrue,
      );
      await tester.tap(find.text('补全缺失资料'));
      await tester.pumpAndSettle();
      expect(session.displayedFields[EditorialField.writer], '用户校正作者');
      expect(session.displayedFields[EditorialField.publisher], isNull);
      expect(
        tester
            .widget<TextField>(_field(EditorialField.publisher))
            .controller!
            .text,
        '',
      );
      await tester.tap(find.text('保存到书库'));
      await tester.pumpAndSettle();
      expect(
        fixture.catalog.browseDocument(editorialBook)!.series.author,
        '用户校正作者',
      );
      final metadata = fixture.catalog
          .editorialContent(editorialBook)!
          .metadata;
      expect(metadata[EditorialField.originalTitle], '原文タイトル');
      expect(metadata.containsKey(EditorialField.publisher), isTrue);
      expect(metadata[EditorialField.publisher], isNull);
    },
  );

  testWidgets(
    'stale draft comparison can be cancelled and confirmed without early writes',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final original = _session(fixture, EditorialTestNative());
      original.setField(EditorialField.publisher, '旧草稿出版社');
      original.saveDraft();
      final updated = original.state.edit(
        EditorialContent(metadata: {EditorialField.publisher: '新修订出版社'}),
        actor: 'other-device',
        expectedRevision: original.state.revision,
      );
      fixture.catalog.mergeChapterDirectories([
        LibraryChapterDirectory(
          documentId: editorialBook,
          format: fixture.catalog
              .browseDocument(editorialBook)!
              .document
              .format,
          fingerprint: fixture.document.fingerprint,
          pageCount: fixture.document.pageCount,
          updatedAt: DateTime.now().toUtc(),
          chapters: const [],
          editorial: updated,
        ),
      ]);
      final current = _session(fixture, EditorialTestNative());
      final savedRevision = current.state.revision;
      await _openEditor(tester, current);
      await tester.tap(find.text('恢复草稿'));
      await tester.pumpAndSettle();
      expect(find.text('比较旧草稿与当前修订'), findsOneWidget);
      expect(find.text('当前版本出版社：新修订出版社'), findsOneWidget);
      expect(find.text('当前版本出版社：旧草稿出版社'), findsOneWidget);
      await tester.tap(find.text('保留当前内容'));
      await tester.pumpAndSettle();
      expect(current.displayedFields[EditorialField.publisher], '新修订出版社');
      expect(current.dirty, isFalse);
      expect(
        fixture.catalog.editorialState(editorialBook).revision,
        savedRevision,
      );

      await tester.tap(find.text('恢复草稿'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认载入旧草稿'));
      await tester.pumpAndSettle();
      expect(current.displayedFields[EditorialField.publisher], '旧草稿出版社');
      expect(current.dirty, isTrue);
      expect(
        fixture.catalog.editorialState(editorialBook).revision,
        savedRevision,
      );
      expect(
        fixture.catalog
            .editorialContent(editorialBook)!
            .metadata[EditorialField.publisher],
        '新修订出版社',
      );
      await tester.tap(find.text('保存到书库'));
      await tester.pumpAndSettle();
      expect(
        fixture.catalog
            .editorialContent(editorialBook)!
            .metadata[EditorialField.publisher],
        '旧草稿出版社',
      );
    },
  );

  testWidgets(
    'JSON input survives cancel and accept route exit without disposed controllers',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final session = _session(fixture, EditorialTestNative());
      await _openEditor(tester, session, platform: TargetPlatform.iOS);
      for (final action in ['取消', '载入草稿']) {
        await tester.tap(find.byTooltip('导入与导出'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('导入整理提案…'));
        await tester.pumpAndSettle();
        final input = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == '粘贴漫笺整理 JSON（最多 8 MiB）',
        );
        await tester.enterText(input, session.exportJSON());
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('导入整理提案'), findsNothing);
        expect(find.byType(EditorialDialog), findsOneWidget);
        expect(fixture.catalog.editorialContent(editorialBook), isNull);
      }
    },
  );

  testWidgets(
    'a removed library record can rebuild the editor without writing another record',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      await _openEditor(tester, _session(fixture, EditorialTestNative()));
      fixture.catalog.mergeLibraryDeletions([editorialBook]);
      await _selectTab(tester, '资料');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('书库记录已移除或文件版本已变化'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存到书库'))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<PopupMenuButton<String>>(
              find.byWidgetPredicate(
                (widget) => widget is PopupMenuButton<String>,
              ),
            )
            .enabled,
        isFalse,
      );
      expect(fixture.catalog.browseDocument(editorialBook), isNull);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(EditorialDialog), findsNothing);
    },
  );

  for (final layout in [
    (width: 360.0, platform: TargetPlatform.macOS),
    (width: 390.0, platform: TargetPlatform.iOS),
  ]) {
    testWidgets(
      'chapter and metadata editors fit ${layout.width.toInt()}px ${layout.platform.name}',
      (tester) async {
        final fixture = EditorialFixture();
        addTearDown(fixture.close);
        final session = _session(fixture, EditorialTestNative());
        session.replaceChapters([
          ...session.history.current.chapters,
          EditorialChapter.manual(
            title: '第二话：这是一段用于检验窄窗口中长章节标题显示的文字',
            pageIndex: 1,
            pageId: fixture.document.pageAt(1).id.value,
          ),
        ]);
        await _openEditor(
          tester,
          session,
          width: layout.width,
          height: 844,
          platform: layout.platform,
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('当前页建章节'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.enterText(_formField('章节标题'), '窄窗新章节');
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        await _selectTab(tester, '资料');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _enterMetadata(tester, EditorialField.releaseDate, '2026-01-02');
        expect(tester.takeException(), isNull);
        await _enterMetadata(
          tester,
          EditorialField.sourceLinks,
          'https://example.org/book',
        );
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('保存到书库'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          fixture.catalog
              .editorialContent(editorialBook)!
              .metadata[EditorialField.releaseDate],
          '2026-01-02',
        );
      },
    );
  }

  testWidgets(
    'chapter tools mount OCR on first use and keep it across tab changes',
    (tester) async {
      final document = _TrackedDocument();
      final fixture = EditorialFixture(document: document);
      addTearDown(fixture.close);
      await _openEditor(tester, _session(fixture, _OcrNative()));
      expect(document.pageReads, isEmpty);
      await tester.tap(find.byTooltip('更多章节工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从页面识别目录…'));
      await _waitForOcrImage(tester);
      await tester.tap(find.byTooltip('顺时针旋转'));
      await tester.pumpAndSettle();
      await _selectTab(tester, '章节');
      await tester.pumpAndSettle();
      await _selectTab(tester, '文字识别');
      await tester.pumpAndSettle();
      expect(document.pageReads, [0]);
      final rotation = find.ancestor(
        of: find.byType(RawImage),
        matching: find.byType(RotatedBox),
      );
      expect(tester.widget<RotatedBox>(rotation).quarterTurns, 1);
    },
  );

  testWidgets(
    'unavailable OCR never reads or recognizes a page and leaves editing usable',
    (tester) async {
      final document = _TrackedDocument();
      final fixture = EditorialFixture(document: document);
      addTearDown(fixture.close);
      final native = _OcrNative(available: false);
      await _openEditor(tester, _session(fixture, native));
      await _selectTab(tester, '文字识别');
      await tester.pumpAndSettle();
      expect(find.textContaining('当前设备没有可用的本机文字识别'), findsOneWidget);
      expect(find.text('识别选区'), findsNothing);
      expect(document.pageReads, isEmpty);
      expect(native.requests, isEmpty);
      await _selectTab(tester, '章节');
      await tester.pumpAndSettle();
      expect(find.text('当前页建章节'), findsOneWidget);
      await _selectTab(tester, '资料');
      await tester.pumpAndSettle();
      expect(find.text('补全缺失资料'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(native.cancelled, isEmpty);
    },
  );

  testWidgets(
    'without Japanese OCR, require an explicit language selection',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final native = _OcrNative(languages: ['en-US']);
      await _openEditor(tester, _session(fixture, native));
      await _openOcr(tester);
      expect(find.text('请选择识别语言'), findsOneWidget);
      expect(find.textContaining('安装日语光学字符识别'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, '识别选区'))
            .onPressed,
        isNull,
      );
      expect(native.requests, isEmpty);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'non-Japanese OCR retains copy and chapter tools without Japanese study actions',
    (tester) async {
      final fixture = EditorialFixture(document: _TrackedDocument());
      addTearDown(fixture.close);
      final native = _OcrNative(text: 'Chapter Two');
      await _openEditor(tester, _session(fixture, native));
      await _openOcr(tester);
      await tester.tap(find.byType(CNDropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('en-US').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('识别选区'));
      await tester.pumpAndSettle();
      expect(native.requests.single.language, 'en-US');
      expect(find.byType(JapaneseSelectableText), findsNothing);
      expect(find.text('Chapter Two'), findsOneWidget);
      expect(find.text('复制文字'), findsOneWidget);
      expect(find.text('创建章节'), findsOneWidget);
      expect(find.text('审核章节候选'), findsOneWidget);
      expect(find.text('生词本'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'OCR previews the current page and passes Japanese rotation and drag selection',
    (tester) async {
      final document = _TrackedDocument();
      final fixture = EditorialFixture(document: document);
      addTearDown(fixture.close);
      final native = _OcrNative();
      final session = _session(fixture, native);
      await _openEditor(tester, session, pageIndex: 1, quarterTurns: 1);
      await _openOcr(tester);
      expect(document.pageReads, [1]);
      expect(find.byType(RawImage), findsOneWidget);
      expect(
        tester
            .widget<CNDropdownButton<String>>(
              find.byType(CNDropdownButton<String>),
            )
            .value,
        'ja-JP',
      );
      expect(
        tester
            .widget<RotatedBox>(
              find.ancestor(
                of: find.byType(RawImage),
                matching: find.byType(RotatedBox),
              ),
            )
            .quarterTurns,
        1,
      );
      await tester.tap(find.byTooltip('顺时针旋转'));
      await tester.pumpAndSettle();
      final image = tester.getRect(find.byType(RawImage));
      final gesture = await tester.startGesture(
        Offset(image.left + image.width * .15, image.top + image.height * .15),
      );
      await gesture.moveTo(
        Offset(image.left + image.width * .35, image.top + image.height * .35),
      );
      await tester.pump();
      await gesture.moveTo(
        Offset(image.left + image.width * .8, image.top + image.height * .8),
      );
      await gesture.up();
      await tester.pump();
      await tester.tap(find.text('识别选区'));
      await tester.pumpAndSettle();
      final request = native.requests.single;
      expect(request.language, 'ja-JP');
      expect(request.quarterTurns, 2);
      expect(request.bytes, isNotEmpty);
      expect(request.requestId, isNotEmpty);
      expect(request.region[0], greaterThan(0));
      expect(request.region[1], greaterThan(0));
      expect(request.region[2], inExclusiveRange(0, 1));
      expect(request.region[3], inExclusiveRange(0, 1));
      expect(request.region[0] + request.region[2], lessThanOrEqualTo(1));
      expect(request.region[1] + request.region[3], lessThanOrEqualTo(1));
      expect(find.text('第二話 風の門'), findsWidgets);
      expect(session.dirty, isFalse);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      await tester.tap(find.text('创建章节'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(_formField('章节标题')).controller!.text,
        '第二話 風の門',
      );
      expect(
        tester.widget<TextFormField>(_formField('文件起始页（1–3）')).controller!.text,
        '2',
      );
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(session.history.current.chapters.last.title, '第二話 風の門');
      expect(session.history.current.chapters.last.pageIndex, 1);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
    },
  );

  testWidgets(
    'OCR substring copy and collection retain page context through vocabulary reopen',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final native = _OcrNative(defer: true);
      final session = _session(fixture, native);
      final copied = <String>[];
      final providerCalls = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      for (final name in ['comicnotes/translation', 'comicnotes/platform']) {
        messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
          providerCalls.add('$name:${call.method}');
          return null;
        });
      }
      addTearDown(() {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        for (final name in ['comicnotes/translation', 'comicnotes/platform']) {
          messenger.setMockMethodCallHandler(MethodChannel(name), null);
        }
      });
      await _openEditor(tester, session, pageIndex: 1, quarterTurns: 1);
      await _openOcr(tester);
      await tester.tap(find.text('识别选区'));
      await tester.pump();
      const passage = '彼女は気が利く人だ。';
      native.requests.single.complete(passage);
      await tester.pumpAndSettle();

      Future<void> selectPhrase() async {
        final source = find.byType(JapaneseSelectableText);
        final selectable = find.descendant(
          of: source,
          matching: find.byType(SelectableText),
        );
        await tester.tap(selectable);
        final editable = tester.state<EditableTextState>(
          find.descendant(of: source, matching: find.byType(EditableText)),
        );
        editable.userUpdateTextEditingValue(
          editable.textEditingValue.copyWith(
            selection: const TextSelection(baseOffset: 3, extentOffset: 7),
          ),
          SelectionChangedCause.keyboard,
        );
        await tester.pump();
      }

      await selectPhrase();
      await tester.tap(find.byKey(const ValueKey('japanese-selected-copy')));
      await tester.pump();
      expect(copied, ['気が利く']);
      expect(copied, isNot(contains(passage)));

      await tester.tap(find.byKey(const ValueKey('japanese-lookup')));
      await tester.pumpAndSettle();
      final query = tester.widget<JapaneseLookupDialog>(
        find.byType(JapaneseLookupDialog),
      );
      expect(query.addOnly, isFalse);
      expect(query.text, '気が利く');
      expect(query.contextText, passage);
      expect(providerCalls, isEmpty);
      expect(fixture.catalog.vocabulary.list(), isEmpty);
      await tester.tap(
        find.descendant(
          of: find.byType(JapaneseLookupDialog),
          matching: find.widgetWithText(TextButton, '关闭'),
        ),
      );
      await tester.pumpAndSettle();

      await selectPhrase();
      await tester.tap(find.byKey(const ValueKey('japanese-add-vocabulary')));
      await tester.pumpAndSettle();
      final collection = tester.widget<JapaneseLookupDialog>(
        find.byType(JapaneseLookupDialog),
      );
      expect(collection.addOnly, isTrue);
      expect(collection.text, '気が利く');
      expect(collection.contextText, passage);
      final meaning = find.byKey(const ValueKey('japanese-query-translation'));
      final notes = find.byKey(const ValueKey('japanese-query-notes'));
      await tester.ensureVisible(meaning);
      await tester.enterText(meaning, '体贴周到');
      await tester.ensureVisible(notes);
      await tester.enterText(notes, '我在第二页收藏的表达');
      await tester.tap(find.byKey(const ValueKey('japanese-query-save')));
      await tester.pumpAndSettle();
      final saved = fixture.catalog.vocabulary.list().single;
      expect(saved.term, '気が利く');
      expect(saved.context, passage);
      expect(saved.translation, '体贴周到');
      expect(saved.notes, '我在第二页收藏的表达');
      expect(saved.documentId, editorialBook.value);
      expect(saved.pageId, fixture.document.pageAt(1).id.value);
      expect(saved.pageIndex, 1);
      expect(
        saved.pageDigest,
        sha256.convert(native.requests.single.bytes).toString(),
      );
      expect(saved.region!.toJson(), {
        'left': 0.0,
        'top': 0.0,
        'right': 1.0,
        'bottom': 1.0,
      });
      expect(session.dirty, isFalse);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
      await tester.tap(
        find.descendant(
          of: find.byType(JapaneseLookupDialog),
          matching: find.widgetWithText(TextButton, '关闭'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('生词本'));
      await tester.pumpAndSettle();
      final vocabulary = find.byType(VocabularyDialog);
      expect(vocabulary, findsOneWidget);
      expect(
        find.descendant(of: vocabulary, matching: find.text('来源第 2 页')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: vocabulary, matching: find.text('気が利く')),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('vocabulary-notes')))
            .controller!
            .text,
        '我在第二页收藏的表达',
      );
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('vocabulary-translation')),
            )
            .controller!
            .text,
        '体贴周到',
      );
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: vocabulary,
          matching: find.widgetWithText(TextButton, '关闭'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(EditorialDialog), findsNothing);
      expect(native.requests, hasLength(1));
      expect(providerCalls, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'OCR cancellation ignores late text and disposal cancels only owned request IDs',
    (tester) async {
      final fixture = EditorialFixture();
      addTearDown(fixture.close);
      final native = _OcrNative(defer: true);
      final session = _session(fixture, native);
      await _openEditor(tester, session);
      await _openOcr(tester);
      await tester.tap(find.text('识别选区'));
      await tester.pump();
      final first = native.requests.single;
      await tester.tap(find.text('取消识别'));
      await tester.pump();
      expect(native.cancelled, [first.requestId]);
      first.complete('已经取消的旧文字');
      await tester.pumpAndSettle();
      expect(find.textContaining('已经取消的旧文字'), findsNothing);
      expect(find.text('创建章节'), findsNothing);
      expect(session.dirty, isFalse);

      await tester.tap(find.text('识别选区'));
      await tester.pump();
      final second = native.requests.last;
      expect(second.requestId, isNot(first.requestId));
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(native.cancelled, [first.requestId, second.requestId]);
      second.complete('关闭窗口后的旧文字');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(session.dirty, isFalse);
      expect(fixture.catalog.editorialContent(editorialBook), isNull);
    },
  );
}

EditorialSession _session(
  EditorialFixture fixture,
  NativeEditorial native, {
  List<MetadataSuggestion> suggestions = const [],
}) => EditorialSession(
  catalog: fixture.catalog,
  document: fixture.document,
  native: native,
  localPath: null,
  suggestions: suggestions,
);

Future<void> _openEditor(
  WidgetTester tester,
  EditorialSession session, {
  double width = 1100,
  double height = 900,
  TargetPlatform platform = TargetPlatform.macOS,
  ThemeData? theme,
  int pageIndex = 0,
  int quarterTurns = 0,
  ValueChanged<EditorialResult?>? onResult,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: (theme ?? ThemeData(useMaterial3: true)).copyWith(
        platform: platform,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              final result = await showEditorialDialog(
                context,
                session,
                pageIndex: pageIndex,
                quarterTurns: quarterTurns,
              );
              onResult?.call(result);
            },
            child: const Text('打开整理器'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开整理器'));
  await tester.pumpAndSettle();
}

Future<void> _selectTab(WidgetTester tester, String label) =>
    tester.tap(find.widgetWithText(ChoiceChip, label));

Future<void> _openOcr(WidgetTester tester) async {
  await _selectTab(tester, '文字识别');
  await _waitForOcrImage(tester);
}

Future<void> _waitForOcrImage(WidgetTester tester) async {
  // ImageDescriptor delegates to the engine; its completion must be allowed
  // to run outside the widget test's fake asynchronous clock.
  await tester.pump();
  for (
    var attempt = 0;
    attempt < 100 && find.byType(RawImage).evaluate().isEmpty;
    attempt++
  ) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(find.byType(RawImage), findsOneWidget);
  await tester.pumpAndSettle();
}

Finder _field(EditorialField field) => find.byWidgetPredicate(
  (widget) =>
      widget is TextField && widget.decoration?.labelText == field.label,
);

Finder _formField(String label) => find.ancestor(
  of: find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label,
  ),
  matching: find.byType(TextFormField),
);

Future<void> _enterMetadata(
  WidgetTester tester,
  EditorialField field,
  String text,
) async {
  final list = find.byType(ListView);
  final scrollable = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(_field(field), 200, scrollable: scrollable);
  await tester.enterText(_field(field), text);
  await tester.pumpAndSettle();
}

class _TrackedDocument extends EditorialTestDocument {
  final pageReads = <int>[];
  @override
  Future<Uint8List> readPage(int index) {
    pageReads.add(index);
    return super.readPage(index);
  }
}

class _OcrNative extends EditorialTestNative {
  _OcrNative({
    this.available = true,
    this.defer = false,
    this.text = '第二話 風の門',
    this.languages = const ['en-US', 'ja-JP'],
  });
  final List<String> languages;
  final bool available, defer;
  final String text;
  final requests = <_Recognition>[];
  final cancelled = <String?>[];

  @override
  Future<NativeEditorialCapabilities> capabilities() async => available
      ? NativeEditorialCapabilities(
          available: true,
          languages: languages,
          cbzCopy: false,
          revision: 3,
        )
      : const NativeEditorialCapabilities.unavailable();

  @override
  Future<OcrResult> recognize({
    required Uint8List bytes,
    required String language,
    int quarterTurns = 0,
    List<double> region = const [0, 0, 1, 1],
    String? requestId,
  }) {
    final request = _Recognition(
      bytes,
      language,
      quarterTurns,
      List<double>.of(region),
      requestId!,
    );
    requests.add(request);
    if (!defer) request.complete(text);
    return request.completer.future;
  }

  @override
  Future<void> cancel([String? requestId]) async => cancelled.add(requestId);
}

class _Recognition {
  _Recognition(
    this.bytes,
    this.language,
    this.quarterTurns,
    this.region,
    this.requestId,
  );
  final Uint8List bytes;
  final String language, requestId;
  final int quarterTurns;
  final List<double> region;
  final completer = Completer<OcrResult>();

  void complete(String text) => completer.complete(
    OcrResult(
      requestId: requestId,
      revision: 3,
      quarterTurns: quarterTurns,
      pixelWidth: 100,
      pixelHeight: 200,
      languages: [language],
      region: region,
      lines: [
        OcrLine(text: text, confidence: .97, box: const [.1, .1, .5, .1]),
      ],
    ),
  );
}
