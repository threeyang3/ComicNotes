import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes/features/reader/reader_launcher.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reading_stats/reading_statistics_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

import 'support/widget_io.dart';

void main() {
  testWidgets('spread actions save one durable note with both visual pages', (
    tester,
  ) async {
    final temporary = Directory.systemTemp.createTempSync('reader-spread-');
    addTearDown(() => temporary.deleteSync(recursive: true));
    final attachments = NoteAttachments(temporary.path);
    final volume = _SpreadVolumeDocument();
    final fixture = _Fixture([volume]);
    final preferences = ReaderPreferencesStore()
      ..save(
        'series',
        const ReaderPreferences(
          doublePage: true,
          coverAlone: false,
          direction: 'rightToLeft',
        ),
      );
    await fixture.mount(
      tester,
      attachments: attachments,
      preferences: preferences,
    );
    await _pumpUntil(
      tester,
      () => preferences.lastReadDocumentId == volume.id.value,
      'two-page viewport',
    );

    await _chooseReaderMenu(tester, '添加笔记', '双页整页笔记');
    final body = find.byKey(const ValueKey('note-body'));
    await _pumpUntil(tester, () => body.evaluate().isNotEmpty, 'spread draft');
    await tester.enterText(body, '双页分镜');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await _pumpUntil(
      tester,
      () => fixture.notes.forDocument(volume.id).length == 1,
      'saved spread note',
    );
    await _pumpUntil(tester, () => body.evaluate().isEmpty, 'closed draft');
    final whole = fixture.notes.forDocument(volume.id).single;
    expect(whole.kind, AnnotationKind.pageNote);
    expect(whole.body, '双页分镜');
    expect(whole.spread?.left.pageId, volume.pageAt(1).id);
    expect(whole.spread?.right.pageId, volume.pageAt(0).id);

    await _chooseReaderMenu(tester, '添加笔记', '收藏画面');
    final selection = find.byWidgetPredicate(
      (widget) => widget is AnnotationCanvas && widget.enabled,
    );
    expect(selection, findsOneWidget);
    final spreadBounds = tester.getRect(selection);
    final inset = Offset(spreadBounds.width * .35, spreadBounds.height * .35);
    final drag = await tester.startGesture(
      spreadBounds.center - inset,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(spreadBounds.center);
    await tester.pump();
    await drag.moveTo(spreadBounds.center + inset);
    await tester.pump();
    await drag.up();
    await _pumpUntil(
      tester,
      () => fixture.notes.forDocument(volume.id).length == 2,
      'saved cross-page screenshot',
    );
    final crop = fixture.notes
        .forDocument(volume.id)
        .singleWhere((note) => note.kind == AnnotationKind.region);
    expect(crop.spread?.left.pageId, volume.pageAt(1).id);
    expect(crop.spread?.right.pageId, volume.pageAt(0).id);
    for (final side in [crop.spread!.left, crop.spread!.right]) {
      expect(side.region.right - side.region.left, inExclusiveRange(0, 1));
    }

    await tester.runAsync(() async {
      for (final note in [whole, crop]) {
        final saved = await attachments.read(note);
        final bitmap = img.decodePng(saved!.bytes)!;
        final left = bitmap.getPixel(bitmap.width ~/ 4, bitmap.height ~/ 2);
        final right = bitmap.getPixel(
          bitmap.width * 3 ~/ 4,
          bitmap.height ~/ 2,
        );
        expect(left.b, greaterThan(left.r));
        expect(right.r, greaterThan(right.b));
      }
    });
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'actual reading time excludes lookup, splits volumes and flushes on return home',
    (tester) async {
      final database = sqlite3.openInMemory();
      migrateComicNotesDatabase(database);
      addTearDown(database.dispose);
      final statistics = ReadingStatisticsStore(database);
      addTearDown(statistics.dispose);
      final preferences = ReaderPreferencesStore();
      final first = _VolumeDocument('timed-first', 1);
      final second = _VolumeDocument('timed-second', 2);
      final fixture = _Fixture([first, second]);
      var returns = 0;
      await fixture.mount(
        tester,
        lookupOnly: true,
        preferences: preferences,
        readingStatistics: statistics,
        onReturnHome: () => returns++,
      );
      await _pumpUntil(
        tester,
        () => preferences.lastReadDocumentId == first.id.value,
        'lookup first frame',
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();
      expect(statistics.totalMilliseconds(), 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续阅读'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await _nextVolume(tester);
      await _waitForDocument(tester, second);
      await _pumpUntil(
        tester,
        () => preferences.lastReadDocumentId == second.id.value,
        'next volume first frame',
      );
      await tester.pumpAndSettle();
      final firstRows = database.select(
        'SELECT elapsed_milliseconds FROM reading_time_sessions WHERE document_id=?',
        [first.id.value],
      );
      expect(firstRows, hasLength(1));
      expect(firstRows.single['elapsed_milliseconds'], greaterThan(0));
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.tap(find.text('返回主页'));
      await tester.pumpAndSettle();
      expect(returns, 1);
      expect(find.text('Open reader'), findsOneWidget);
      final rows = database.select(
        'SELECT session_id,document_id,series_id,elapsed_milliseconds FROM reading_time_sessions ORDER BY document_id',
      );
      expect(rows.map((row) => row['document_id']), [
        first.id.value,
        second.id.value,
      ]);
      expect(rows.map((row) => row['session_id']).toSet(), hasLength(2));
      expect(
        rows.every(
          (row) =>
              row['series_id'] == 'series' &&
              (row['elapsed_milliseconds'] as int) > 0,
        ),
        isTrue,
      );
      expect(
        statistics.totalMilliseconds(seriesId: 'series'),
        rows.fold<int>(
          0,
          (sum, row) => sum + (row['elapsed_milliseconds'] as int),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'page rotations stay isolated across volume switches and reopening',
    (tester) async {
      final temporary = Directory.systemTemp.createTempSync(
        'reader-page-rotations-',
      );
      addTearDown(() => temporary.deleteSync(recursive: true));
      final file = File('${temporary.path}/preferences.json');
      final preferences = ReaderPreferencesStore(file: file)
        ..save(
          'series',
          const ReaderPreferences(doublePage: true, coverAlone: false),
        );
      final first = _VolumeDocument('first', 1);
      final second = _VolumeDocument('second', 2);
      final fixture = _Fixture([first, second]);
      await fixture.mount(
        tester,
        preferences: preferences,
        openVolumeDocument: (id, _) async =>
            _VolumeDocument(id.value, id == first.id ? 1 : 2),
      );
      await _pumpUntil(
        tester,
        () => preferences.lastReadDocumentId == first.id.value,
        'first page frame',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('向右旋转 90°'));
      await tester.tap(find.text('向右旋转 90°'));
      await tester.pumpAndSettle();
      await _completeReaderPanel(tester, 'reader-picture-panel');
      expect(
        preferences
            .rotationsForDocument('first')[const PageId('first-0')]!
            .quarterTurns,
        1,
      );
      expect(find.text('1 / 3'), findsOneWidget);

      await _nextVolume(tester);
      await _waitForDocument(tester, second);
      await _pumpUntil(
        tester,
        () => preferences.lastReadDocumentId == second.id.value,
        'second page frame',
      );
      await tester.pumpAndSettle();
      expect(_reader(tester).pageRotations, isEmpty);
      expect(find.text('1-2 / 3'), findsOneWidget);
      await tester.tap(find.byTooltip('画面'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('旋转 180°'));
      await tester.tap(find.text('旋转 180°'));
      await tester.pumpAndSettle();
      await _completeReaderPanel(tester, 'reader-picture-panel');
      expect(
        preferences
            .rotationsForDocument('second')[const PageId('second-0')]!
            .quarterTurns,
        2,
      );
      await tester.tap(find.byTooltip('上一卷'));
      await _waitForDocument(tester, first);
      expect(_reader(tester).pageRotations.keys, [const PageId('first-0')]);
      expect(
        _reader(tester).pageRotations[const PageId('first-0')]!.quarterTurns,
        1,
      );
      expect(find.text('1 / 3'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());

      await finishWidgetIO(tester, preferences.flush());
      final restored = ReaderPreferencesStore(file: file);
      final reopened = _Fixture([
        _VolumeDocument('first', 1),
        _VolumeDocument('second', 2),
      ]);
      await reopened.mount(tester, preferences: restored);
      expect(
        _reader(tester).pageRotations[const PageId('first-0')]!.quarterTurns,
        1,
      );
      expect(
        restored
            .rotationsForDocument('second')[const PageId('second-0')]!
            .quarterTurns,
        2,
      );
      expect(restored.forSeries('series').doublePage, isTrue);
      expect(find.text('1 / 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('failed global default write only reports the storage error', (
    tester,
  ) async {
    final temporary = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('reader-defaults-'),
    ))!;
    addTearDown(() => temporary.delete(recursive: true));
    final target = Directory('${temporary.path}/reader-preferences.json');
    target.createSync();
    final preferences = ReaderPreferencesStore(file: File(target.path));
    addTearDown(preferences.dispose);
    final fixture = _Fixture([_VolumeDocument('first', 1)]);
    await fixture.mount(tester, preferences: preferences);
    await _chooseReaderMenu(tester, '阅读', '设为全局默认');
    await _pumpUntil(
      tester,
      () => find.text('阅读设置未能保存，请检查本机存储权限。').evaluate().isNotEmpty,
      'write failure feedback',
    );

    expect(find.byKey(const ValueKey('reader-reading-panel')), findsNothing);
    expect(find.text('已设为全局默认'), findsNothing);
    expect(find.text('阅读设置未能保存，请检查本机存储权限。'), findsOneWidget);
    expect(target.existsSync(), isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'saved layout and direction survive volume changes and reopening',
    (tester) async {
      final temporary = Directory.systemTemp.createTempSync(
        'reader-preferences-',
      );
      addTearDown(() => temporary.deleteSync(recursive: true));
      final file = File('${temporary.path}/reader-preferences.json');
      final first = _VolumeDocument('first', 1);
      final second = _VolumeDocument('second', 2);
      final fixture = _Fixture([first, second]);
      final preferences = ReaderPreferencesStore(file: file);
      addTearDown(preferences.dispose);
      await fixture.mount(tester, preferences: preferences);
      await tester.tap(find.byTooltip('阅读'));
      await tester.pumpAndSettle();
      for (final label in ['连续滚动', '从右向左']) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      await _completeReaderPanel(tester, 'reader-reading-panel');
      await finishWidgetIO(tester, preferences.flush());
      final saved = ReaderPreferencesStore(file: file).forSeries('series');
      expect(saved.layout, 'continuous');
      expect(saved.direction, 'rightToLeft');
      await _nextVolume(tester);
      await _waitForDocument(tester, second);
      expect(_reader(tester).preferences.toJson(), saved.toJson());
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      final reopened = _Fixture([
        _VolumeDocument('first', 1),
        _VolumeDocument('second', 2),
      ]);
      await reopened.mount(
        tester,
        preferences: ReaderPreferencesStore(file: file),
      );
      expect(_reader(tester).preferences.toJson(), saved.toJson());
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Mac reader draft survives resizing and layout changes before switching',
    (tester) async {
      final previousToolbar = CNCompactWindowToolbar.available;
      CNCompactWindowToolbar.available = true;
      addTearDown(() => CNCompactWindowToolbar.available = previousToolbar);
      final first = _VolumeDocument('first', 1);
      final second = _VolumeDocument('second', 2);
      final fixture = _Fixture([first, second]);
      await fixture.mount(tester);
      await _openPageNote(tester);
      final body = find.byKey(const ValueKey('note-body'));
      await tester.enterText(body, 'Draft survives layout changes');
      final editor = tester.state<NoteComposerState>(find.byType(NoteComposer));

      for (final width in [660.0, 1400.0, 660.0, 1400.0]) {
        tester.view.physicalSize = Size(width, 1000);
        await tester.pumpAndSettle();
        expect(
          tester.state<NoteComposerState>(find.byType(NoteComposer)),
          same(editor),
        );
        expect(
          tester.widget<TextField>(body).controller?.text,
          'Draft survives layout changes',
        );
        expect(tester.takeException(), isNull);
      }
      for (final layout in ['连续滚动', '垂直翻页', '双页', '从右向左']) {
        await _chooseReaderMenu(tester, '阅读', layout);
        await _completeReaderPanel(tester, 'reader-reading-panel');
        expect(
          tester.state<NoteComposerState>(find.byType(NoteComposer)),
          same(editor),
        );
        expect(tester.takeException(), isNull);
      }

      const forms = MethodChannel('comicnotes/forms');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(forms, (call) async {
        expect(call.method, 'alert');
        final actions = (call.arguments as Map)['actions'] as List;
        return actions.cast<Map>().singleWhere(
          (action) => action['label'] == '放弃并继续',
        )['id'];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(forms, null));
      await _nextVolume(tester);
      await _waitForDocument(tester, second);
      expect(first.closes, 1);
      expect(find.byType(NoteComposer), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(second.closes, 1);
      expect(find.text('Open reader'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  for (final language in AppLanguage.values) {
    testWidgets('stored Japanese edition selects RTL in ${language.name}', (
      tester,
    ) async {
      final previous = AppLocale.current;
      AppLocale.current = language;
      addTearDown(() => AppLocale.current = previous);
      final fixture = _Fixture([
        _VolumeDocument('book', 1, edition: '日版 · 爱藏版'),
      ]);
      await fixture.mount(tester);
      expect(_reader(tester).preferences.direction, 'rightToLeft');
      expect(tester.widget<PageView>(find.byType(PageView)).reverse, isTrue);
    });
  }

  for (final (label, size, japanese, saved, spread) in const [
    (
      'wide Japanese CBZ defaults to RTL spreads',
      Size(1400, 900),
      true,
      false,
      true,
    ),
    (
      'narrow Japanese CBZ defaults to RTL single pages',
      Size(760, 950),
      true,
      false,
      false,
    ),
    (
      'saved single-page LTR overrides manga and wide defaults',
      Size(1400, 900),
      true,
      true,
      false,
    ),
    (
      'wide unclassified CBZ defaults to LTR spreads',
      Size(1400, 900),
      false,
      false,
      true,
    ),
  ]) {
    testWidgets(label, (tester) async {
      final document = _VolumeDocument(
        'book',
        1,
        resumePage: 1,
        embeddedComicInfo: japanese ? const ComicInfo(languageIso: 'ja') : null,
      );
      final fixture = _Fixture([document]);
      final preferences = ReaderPreferencesStore();
      if (saved) {
        preferences.save(
          'series',
          const ReaderPreferences(direction: 'leftToRight', doublePage: false),
        );
      }

      await fixture.mount(tester, size: size, preferences: preferences);

      final reader = _reader(tester);
      expect(reader.initialPage, 1);
      expect(fixture.progress(document)?.pageId, document.pageAt(1).id);
      expect(
        ReaderPreset.manga.matches(reader.preferences),
        japanese && !saved,
      );
      expect(
        tester.widget<PageView>(find.byType(PageView)).reverse,
        japanese && !saved,
      );
      expect(find.text(spread ? '2-3 / 3' : '2 / 3'), findsOneWidget);
    });
  }

  testWidgets('iPhone keeps split single pages in a wide viewport', (
    tester,
  ) async {
    final document = _VolumeDocument('book', 1, resumePage: 1);
    final fixture = _Fixture([document]);
    await fixture.mount(tester, size: const Size(960, 420), iPhone: true);

    expect(_reader(tester).preferences.doublePage, isFalse);
    expect(_reader(tester).preferences.splitWide, isTrue);
    expect(find.text('2 / 3'), findsOneWidget);
  });

  for (final exitsWithSystemButton in [false, true]) {
    testWidgets('macOS fullscreen follows the reading route '
        '(system exit: $exitsWithSystemButton)', (tester) async {
      const channel = MethodChannel('comicnotes/reader-window');
      const presentation = MethodChannel('comicnotes/reader-presentation');
      final messenger = tester.binding.defaultBinaryMessenger;
      final methods = <String>[];
      final presentationChanges = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(presentation, (call) async {
        presentationChanges.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(presentation, null));

      final first = _VolumeDocument('first', 1);
      final second = _VolumeDocument('second', 2);
      final fixture = _Fixture([first, second]);
      await fixture.mount(tester);
      await tester.tap(find.byTooltip('全屏沉浸'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.pumpAndSettle();
      await _nextVolume(tester);
      await _waitForDocument(tester, second);
      expect(first.closes, 1);
      expect(methods, ['enterFullscreen']);
      final start = presentationChanges.single;
      expect(start.method, 'setActive');
      expect(start.arguments, {'owner': isA<int>(), 'active': true});

      if (exitsWithSystemButton) {
        await messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(
            const MethodCall('fullscreenChanged', false),
          ),
          null,
        );
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(second.closes, 1);
      expect(methods, [
        'enterFullscreen',
        if (!exitsWithSystemButton) 'exitFullscreen',
      ]);
      expect(presentationChanges, hasLength(2));
      expect(presentationChanges.last.method, 'setActive');
      expect(presentationChanges.last.arguments, {
        'owner': start.arguments['owner'],
        'active': false,
      });
    }, variant: const TargetPlatformVariant({TargetPlatform.macOS}));
  }

  testWidgets('prepared target reuses its first page and replaces one route', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1);
    final second = _VolumeDocument('second', 2, resumePage: 1);
    final third = _VolumeDocument('third', 3);
    final fixture = _Fixture([first, second, third]);
    await fixture.mount(tester);
    await _pumpUntil(
      tester,
      () => fixture.progress(first) != null,
      'first frame',
    );
    final firstProgress = fixture.progress(first);
    final chooseVolume = tester.getCenter(find.byTooltip('选择卷册'));
    final previousVolume = tester.getCenter(find.byTooltip('上一卷'));
    final previousPage = tester.getCenter(find.byTooltip('上一页'));
    final nextPage = tester.getCenter(find.byTooltip('下一页'));
    final nextVolume = tester.getCenter(find.byTooltip('下一卷'));
    expect(chooseVolume.dx, lessThan(previousVolume.dx));
    expect(previousVolume.dx, lessThan(previousPage.dx));
    expect(nextVolume.dx, greaterThan(nextPage.dx));
    expect(nextVolume.dy, previousVolume.dy);

    await _nextVolume(tester);
    await _waitForDocument(tester, second);
    expect(first.closes, 1);
    expect(second.closes, 0);
    expect(second.reads.where((index) => index == 1), hasLength(1));
    expect(find.text('2 / 3'), findsOneWidget);
    expect(fixture.progress(first), same(firstProgress));
    expect(fixture.progress(first)?.completed, isFalse);

    await _nextVolume(tester);
    await _waitForDocument(tester, third);
    expect([first.closes, second.closes, third.closes], [1, 1, 0]);
    expect(third.reads.where((index) => index == 0), hasLength(1));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open reader'), findsOneWidget);
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect([first.closes, second.closes, third.closes], [1, 1, 1]);
  });

  testWidgets('cancelling a delayed open closes the late document once', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1);
    final second = _VolumeDocument('second', 2);
    final fixture = _Fixture([first, second]);
    final result = Completer<ComicDocument>();
    CancellationToken? token;
    var attempts = 0;
    await fixture.mount(
      tester,
      openVolumeDocument: (id, cancellation) {
        expect(id, second.id);
        token = cancellation;
        attempts++;
        return result.future;
      },
    );
    final firstState = tester.state(find.byType(ComicReaderScreen));
    final progress = fixture.progress(first);
    final next = _reader(tester).onNextVolume!;
    next();
    next();
    await _pumpUntil(tester, () => token != null, 'target open');
    expect(attempts, 1);
    expect(find.text('取消换卷'), findsOneWidget);
    expect(tester.state(find.byType(ComicReaderScreen)), same(firstState));
    expect(fixture.progress(second), isNull);

    await tester.tap(find.text('取消换卷'));
    await tester.pump();
    expect(token?.isCancelled, isTrue);
    result.complete(second);
    await _pumpUntil(tester, () => second.closes == 1, 'late target close');
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(ComicReaderScreen)), same(firstState));
    expect(_reader(tester).document.id, first.id);
    expect(first.closes, 0);
    expect(second.closes, 1);
    expect(second.reads, isEmpty);
    expect(fixture.progress(first), same(progress));
    expect(fixture.progress(second), isNull);
  });

  testWidgets('leaving the reader cancels the in-flight target', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1);
    final second = _VolumeDocument('second', 2);
    final fixture = _Fixture([first, second]);
    final result = Completer<ComicDocument>();
    CancellationToken? token;
    await fixture.mount(
      tester,
      openVolumeDocument: (_, cancellation) {
        token = cancellation;
        return result.future;
      },
    );
    await _nextVolume(tester);
    await _pumpUntil(tester, () => token != null, 'target open');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(token?.isCancelled, isTrue);
    expect(first.closes, 1);
    expect(find.byType(ComicReaderScreen), findsNothing);

    result.complete(second);
    await _pumpUntil(tester, () => second.closes == 1, 'late target close');
    expect(find.text('Open reader'), findsOneWidget);
    expect(second.reads, isEmpty);
    expect(fixture.progress(second), isNull);
  });

  testWidgets('restart moves the cursor and preserves the read status', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1);
    final second = _VolumeDocument('second', 2, resumePage: 2, completed: true);
    final fixture = _Fixture([first, second]);
    final progress = fixture.progress(second);
    final result = Completer<ComicDocument>();
    var attempts = 0;
    await fixture.mount(
      tester,
      openVolumeDocument: (_, _) {
        attempts++;
        return result.future;
      },
    );
    await _nextVolume(tester);
    await tester.pumpAndSettle();
    expect(attempts, 0);
    await tester.tap(find.text('重新阅读'));
    await _pumpUntil(tester, () => attempts == 1, 'restart open');
    expect(fixture.progress(second), same(progress));

    result.complete(second);
    await _waitForDocument(tester, second);
    await _pumpUntil(
      tester,
      () => fixture.progress(second) != progress,
      'restarted page frame',
    );
    expect(find.text('1 / 3'), findsOneWidget);
    expect(fixture.progress(second)?.pageId, second.pageAt(0).id);
    expect(fixture.progress(second)?.pageIndex, 0);
    expect(fixture.catalog.browseDocument(second.id)!.isRead, isTrue);
  });

  testWidgets('target decode failure leaves current state and zoom intact', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1, resumePage: 1);
    final invalid = _VolumeDocument('invalid', 2, invalid: true);
    final fixture = _Fixture([first, invalid]);
    await fixture.mount(tester);
    final firstState = tester.state(find.byType(ComicReaderScreen));
    final transform = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pump();
    final zoom = transform.value.clone();
    expect(zoom.getMaxScaleOnAxis(), greaterThan(1));
    final progress = fixture.progress(first);

    await _nextVolume(tester);
    await _pumpUntil(tester, () => invalid.closes == 1, 'failed target close');
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(ComicReaderScreen)), same(firstState));
    expect(_reader(tester).document.id, first.id);
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('页面读取或显示失败，文件可能已损坏。请重试或选择其他文件。'), findsOneWidget);
    expect(transform.value, zoom);
    expect(invalid.reads, [0]);
    expect(first.closes, 0);
    expect(fixture.progress(first), same(progress));
    expect(fixture.progress(invalid), isNull);
  });

  testWidgets('lookup stays untracked across a successful volume switch', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1);
    final second = _VolumeDocument('second', 2, resumePage: 1);
    final fixture = _Fixture([first, second]);
    final previousTargetProgress = fixture.progress(second);
    await fixture.mount(tester, lookupOnly: true);
    await _nextVolume(tester);
    await _waitForDocument(tester, second);

    expect(find.textContaining('暂不更新阅读进度'), findsOneWidget);
    expect(fixture.progress(first), isNull);
    expect(fixture.progress(second), same(previousTargetProgress));
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(fixture.progress(second), same(previousTargetProgress));
    await tester.tap(find.text('继续阅读'));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => fixture.progress(second) != previousTargetProgress,
      'continued page frame',
    );
    expect(fixture.progress(second)?.pageIndex, 2);
  });

  testWidgets('failed last page never marks a volume read before retry', (
    tester,
  ) async {
    final book = _RetryLastPage();
    final fixture = _Fixture([book]);
    await fixture.mount(tester, size: const Size(760, 950));
    await _pumpUntil(
      tester,
      () => fixture.progress(book) != null,
      'first frame',
    );
    final saved = fixture.progress(book);
    expect(saved?.pageIndex, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    final retry = find.widgetWithText(TextButton, '重试');
    expect(retry, findsOneWidget);
    expect(fixture.progress(book), same(saved));
    expect(fixture.catalog.browseDocument(book.id)!.isRead, isFalse);

    book.available = true;
    await tester.tap(retry);
    await _pumpUntil(
      tester,
      () => fixture.progress(book) != saved,
      'last page frame',
    );
    expect(fixture.progress(book)?.pageId, book.pageAt(2).id);
    expect(fixture.catalog.browseDocument(book.id)!.isRead, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'series navigation resolves annotations in their original volume',
    (tester) async {
      final first = _VolumeDocument('first', 1);
      final second = _VolumeDocument(
        'second',
        2,
        resumePage: 2,
        completed: true,
      );
      final unrelated = _VolumeDocument('unrelated', 1);
      Annotation note(
        String id,
        _VolumeDocument document,
        int page,
        AnnotationKind kind, {
        NormalizedPoint? point,
      }) {
        final now = DateTime.utc(2026, 1, 1);
        return Annotation(
          id: id,
          documentId: document.id,
          pageId: document.pageAt(page).id,
          pageIndex: 0,
          kind: kind,
          point: point,
          body: '',
          title: id,
          createdAt: now,
          updatedAt: now,
        );
      }

      final firstBookmark = note(
        'first bookmark',
        first,
        0,
        AnnotationKind.bookmark,
      );
      final secondNote = note(
        'second note',
        second,
        1,
        AnnotationKind.pageNote,
        point: const NormalizedPoint(.4, .5),
      );
      final secondBookmark = note(
        'second bookmark',
        second,
        2,
        AnnotationKind.bookmark,
      );
      final fixture = _Fixture(
        [first, second],
        notes: MemoryAnnotationStore([
          secondBookmark,
          secondNote,
          firstBookmark,
          note('outside the series', unrelated, 0, AnnotationKind.pageNote),
        ]),
      );
      fixture.catalog.saveDocumentPages(second.id, second.documentPages);
      final previousProgress = fixture.progress(second);
      await fixture.mount(tester, lookupOnly: true);

      final initialReader = _reader(tester);
      final rows = initialReader.navigatorAnnotations!();
      expect(rows.map((row) => row.annotation), [
        firstBookmark,
        secondNote,
        secondBookmark,
      ]);
      expect(rows.map((row) => row.pageIndex), [0, 1, 2]);
      expect(rows.first.volumeLabel, isNot(rows.last.volumeLabel));

      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('笔记 3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全系列 3'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(secondNote.title));
      await _waitForDocument(tester, second);
      final secondReader = _reader(tester);
      expect(secondReader.initialPage, 1);
      expect(
        secondReader.document.pageAt(secondReader.initialPage).id,
        secondNote.pageId,
      );
      final highlight = find.byKey(const ValueKey('source-point-highlight'));
      await _pumpUntil(
        tester,
        () => highlight.evaluate().isNotEmpty,
        'source point',
      );
      await tester.tap(find.byTooltip('导航'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('页面'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(secondBookmark.title));
      await tester.pumpAndSettle();
      expect(find.text('3 / 3'), findsOneWidget);
      expect(fixture.progress(first), isNull);
      expect(fixture.progress(second), same(previousProgress));
    },
  );

  testWidgets(
    'same-volume note reveals repeat with hidden marks and verified identity',
    (tester) async {
      final volume = _VolumeDocument('review', 1);
      final now = DateTime.utc(2026);
      Annotation note(String title, int index, {required String fingerprint}) =>
          Annotation(
            id: title,
            pageId: volume.pageAt(index).id,
            pageIndex: index,
            documentId: volume.id,
            kind: AnnotationKind.pageNote,
            point: const NormalizedPoint(.6, .3),
            title: title,
            body: '',
            source: AnnotationSourceSnapshot(
              seriesTitle: '作品',
              publicationTitle: '第 1 卷',
              fingerprint: fingerprint,
            ),
            createdAt: now,
            updatedAt: now,
          );
      final valid = note('已核对坐标', 1, fingerprint: volume.fingerprint);
      final mismatched = note('其他文件版本', 2, fingerprint: 'different');
      final fixture = _Fixture([
        volume,
      ], notes: MemoryAnnotationStore([valid, mismatched]));
      final preferences = ReaderPreferencesStore()
        ..setDefaultAnnotationDisplay(ReaderAnnotationDisplay.hidden);
      await fixture.mount(tester, preferences: preferences);
      final initialProgress = fixture.progress(volume);
      final highlight = find.byKey(const ValueKey('source-point-highlight'));

      Future<void> select(String title) async {
        await tester.tap(find.byTooltip('导航'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('笔记 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('本卷 2'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
      }

      expect(highlight, findsNothing);
      await select(valid.title);
      await _pumpUntil(
        tester,
        () => highlight.evaluate().isNotEmpty,
        'source point',
      );
      expect(find.text('2 / 3'), findsOneWidget);
      expect(fixture.progress(volume), same(initialProgress));
      await tester.pump(const Duration(seconds: 5));
      expect(highlight, findsNothing);
      await select(valid.title);
      expect(highlight, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await select(mismatched.title);
      expect(highlight, findsNothing);
      expect(find.text('2 / 3'), findsOneWidget);
      expect(fixture.progress(volume), same(initialProgress));
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('turning past the last page opens the only same local edition', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1, edition: '台版', resumePage: 2);
    final next = _VolumeDocument('next', 2, edition: '台版');
    final other = _VolumeDocument('other', 2, edition: '日版');
    final fixture = _Fixture([first, next, other], localReplicas: true);
    final opened = <DocumentId>[];
    await fixture.mount(
      tester,
      openVolumeDocument: (id, _) async {
        opened.add(id);
        return fixture.document(id);
      },
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await _waitForDocument(tester, next);
    expect(opened, [next.id]);
    expect(find.text('本卷已读完'), findsNothing);
    expect(find.textContaining('已进入 第 2 卷'), findsOneWidget);
    expect(fixture.progress(other), isNull);
  });

  testWidgets('Reading panel can disable automatic local continuation', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1, resumePage: 2);
    final next = _VolumeDocument('next', 2);
    final fixture = _Fixture([first, next], localReplicas: true);
    final app = AppPreferencesStore();
    addTearDown(app.dispose);
    await fixture.mount(tester, appPreferences: app);
    expect(app.value.continueOnLocalVolumeEndTurn, isTrue);

    await tester.tap(find.byTooltip('阅读'));
    await tester.pumpAndSettle();
    final toggle = find.text(continueOnLocalVolumeEndTurnLabel);
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(app.value.continueOnLocalVolumeEndTurn, isFalse);
    await _completeReaderPanel(tester, 'reader-reading-panel');

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(_reader(tester).document.id, first.id);
    expect(find.text('本卷已读完'), findsOneWidget);
  });

  testWidgets('a gap and different editions require an explicit choice', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 2, edition: '台版', resumePage: 2);
    final japanese = _VolumeDocument('japanese', 4, edition: '日版');
    final colored = _VolumeDocument('colored', 4, edition: '彩版');
    final fixture = _Fixture([first, japanese, colored], localReplicas: true);
    final opened = <DocumentId>[];
    await fixture.mount(
      tester,
      openVolumeDocument: (id, _) async {
        opened.add(id);
        return fixture.document(id);
      },
    );
    expect(find.textContaining('下个已入库卷册：第 4 卷'), findsOneWidget);
    expect(find.textContaining('未登记第 3 卷'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('本卷已读完'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tap(find.text('继续阅读下一本').last);
    await tester.pumpAndSettle();
    expect(find.text('选择下一卷版本'), findsOneWidget);
    expect(opened, isEmpty);
    await tester.tap(find.textContaining('日版').last);
    await _waitForDocument(tester, japanese);
    expect(opened, [japanese.id]);
    expect(fixture.progress(colored), isNull);
  });

  testWidgets(
    'volume picker defaults to the reading edition and changes it',
    (tester) async {
      final first = _VolumeDocument(
        'Volume 1',
        1,
        edition: '东立 · 台版 · 4K · 里歐貝萊',
      );
      final taiwanese = _VolumeDocument(
        'taiwanese',
        2,
        edition: '东立 · 台版 · 4K · 衛星',
      );
      const specialEdition = '日版 · 爱藏版';
      final japanese = _VolumeDocument('japanese', 2, edition: specialEdition);
      final third = _VolumeDocument('third', 3, edition: specialEdition);
      final fixture = _Fixture([first, taiwanese, japanese, third]);
      final opened = <DocumentId>[];
      await fixture.mount(
        tester,
        openVolumeDocument: (id, _) async {
          opened.add(id);
          return fixture.document(id);
        },
      );

      await tester.tap(find.byTooltip('选择卷册'));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('reader-volume-picker-panel'));
      Finder row(_VolumeDocument book) => find.byKey(ValueKey(book.id));
      Finder rowText(_VolumeDocument book, String text) =>
          find.descendant(of: row(book), matching: find.text(text));
      expect(find.text('选择卷册'), findsOneWidget);
      expect(tester.getSize(panel).height, lessThan(340));
      expect(find.text('当前阅读'), findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.textContaining('Volume 1')),
        findsNothing,
      );
      expect(find.text('其他版别'), findsOneWidget);
      expect(rowText(taiwanese, '第 2 卷'), findsOneWidget);
      expect(rowText(taiwanese, '台'), findsOneWidget);
      expect(rowText(taiwanese, '4K'), findsOneWidget);
      expect(rowText(third, '第 3 卷'), findsOneWidget);
      expect(rowText(third, '日'), findsOneWidget);
      expect(row(japanese), findsNothing);

      final editionButton = find.byKey(const ValueKey('reader-volume-edition'));
      Finder editionTag(String label) =>
          find.descendant(of: editionButton, matching: find.text(label));
      expect(editionTag('东立'), findsOneWidget);
      expect(editionTag('台'), findsNothing);
      expect(editionTag('4K'), findsNothing);
      expect(find.text('里歐貝萊'), findsNothing);
      expect(find.text('衛星'), findsNothing);

      await tester.tapAt(const Offset(12, 12));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(opened, isEmpty);
      await tester.tap(find.byTooltip('选择卷册'));
      await tester.pumpAndSettle();

      await tester.tap(editionButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byWidgetPredicate((widget) => widget is CNCheckedMenuItem),
          matching: find.text('日'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(editionTag('日')).dy,
        closeTo(tester.getCenter(editionTag('爱藏版')).dy, .1),
      );
      expect(rowText(japanese, '第 2 卷'), findsOneWidget);
      expect(rowText(japanese, '日'), findsOneWidget);
      await tester.tap(rowText(japanese, '第 2 卷'));
      await _waitForDocument(tester, japanese);
      expect(opened, [japanese.id]);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  for (final decision in ['取消换卷', '放弃并继续', '保存后继续']) {
    testWidgets('draft choice $decision handles a failed switch', (
      tester,
    ) async {
      final first = _VolumeDocument('first', 1);
      final invalid = _VolumeDocument('invalid', 2, invalid: true);
      final fixture = _Fixture([first, invalid]);
      var attempts = 0;
      await fixture.mount(
        tester,
        openVolumeDocument: (id, _) async {
          attempts++;
          return fixture.document(id);
        },
      );
      await _openPageNote(tester);
      final body = find.byKey(const ValueKey('note-body'));
      await tester.enterText(body, '换卷前的笔记');
      await _nextVolume(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text(decision));
      if (decision != '取消换卷') {
        await _pumpUntil(
          tester,
          () => invalid.closes == 1,
          'failed target close',
        );
      }
      await tester.pumpAndSettle();
      expect(_reader(tester).document.id, first.id);
      expect(attempts, decision == '取消换卷' ? 0 : 1);
      final saved = fixture.notes.forDocument(first.id);
      if (decision == '保存后继续') {
        expect(body, findsNothing);
        expect(saved.single.body, '换卷前的笔记');
        expect(saved.single.pageId, first.pageAt(0).id);
      } else {
        expect(tester.widget<TextField>(body).controller?.text, '换卷前的笔记');
        expect(saved, isEmpty);
      }
      expect(fixture.progress(invalid), isNull);
    });
  }

  testWidgets('a failed draft save does not start opening the target', (
    tester,
  ) async {
    final first = _VolumeDocument('first', 1);
    final second = _VolumeDocument('second', 2);
    final fixture = _Fixture([first, second], notes: _FailingNoteStore());
    var attempts = 0;
    await fixture.mount(
      tester,
      openVolumeDocument: (id, _) async {
        attempts++;
        return fixture.document(id);
      },
    );
    await _openPageNote(tester);
    final body = find.byKey(const ValueKey('note-body'));
    await tester.enterText(body, '尚未保存');
    await _nextVolume(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存后继续'));
    await tester.pumpAndSettle();
    expect(_reader(tester).document.id, first.id);
    expect(tester.widget<TextField>(body).controller?.text, '尚未保存');
    expect(find.textContaining('未能保存。输入和出处已保留'), findsOneWidget);
    expect(attempts, 0);
    expect(fixture.progress(second), isNull);
  });
}

Future<void> _nextVolume(WidgetTester tester) async {
  await tester.tap(find.byTooltip('下一卷'));
  await tester.pump();
}

Future<void> _openPageNote(WidgetTester tester) async {
  await _chooseReaderMenu(tester, '添加笔记', '整页笔记');
}

Future<void> _chooseReaderMenu(
  WidgetTester tester,
  String tooltip,
  String label,
) async {
  final button = find.byTooltip(tooltip);
  await tester.tap(button);
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text(label));
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _completeReaderPanel(WidgetTester tester, String key) async {
  await tester.tap(
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.text('完成')),
  );
  await tester.pumpAndSettle();
}

ComicReaderScreen _reader(WidgetTester tester) =>
    tester.widget<ComicReaderScreen>(find.byType(ComicReaderScreen));

Future<void> _waitForDocument(
  WidgetTester tester,
  _VolumeDocument target,
) async {
  await _pumpUntil(
    tester,
    () => _reader(tester).document.id == target.id,
    target.id.value,
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() ready,
  String label,
) async {
  // Image decoding uses the real engine outside the widget test's fake clock.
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
  _Fixture(
    this.documents, {
    MemoryAnnotationStore? notes,
    bool localReplicas = false,
  }) : notes = notes ?? MemoryAnnotationStore() {
    final series = Series(id: const SeriesId('series'), title: 'Test Series');
    catalog = MemoryLibraryCatalog([
      for (final document in documents)
        LibraryEntry(
          series: series,
          publication: Publication(
            id: PublicationId(document.id.value),
            seriesId: series.id,
            title: 'Volume ${document.number}',
            number: document.number,
          ),
          document: Document(
            id: document.id,
            title: document.id.value,
            format: DocumentFormat.cbz,
            pageCount: document.pageCount,
          ),
          edition: document.edition,
          editionIsManual: true,
          replica: localReplicas
              ? DocumentReplica(
                  id: DocumentReplicaId('local-${document.id.value}'),
                  documentId: document.id,
                  sourceId: const SourceId('local'),
                  locator: SourceLocator(document.id.value),
                )
              : null,
          progress: document.resumePage == null
              ? null
              : DocumentProgress(
                  documentId: document.id,
                  pageId: document.pageAt(document.resumePage!).id,
                  pageIndex: document.resumePage!,
                  updatedAt: DateTime.utc(2026, 1, 1),
                  completed: document.completed,
                ),
        ),
    ]);
  }

  final List<_VolumeDocument> documents;
  final MemoryAnnotationStore notes;
  late final MemoryLibraryCatalog catalog;

  _VolumeDocument document(DocumentId id) =>
      documents.firstWhere((value) => value.id == id);

  DocumentProgress? progress(_VolumeDocument value) => catalog.entries
      .firstWhere((entry) => entry.document.id == value.id)
      .progress;

  Future<void> mount(
    WidgetTester tester, {
    bool lookupOnly = false,
    Size size = const Size(1400, 1000),
    bool iPhone = false,
    ReaderPreferencesStore? preferences,
    AppPreferencesStore? appPreferences,
    ReadingStatisticsStore? readingStatistics,
    NoteAttachments? attachments,
    VoidCallback? onReturnHome,
    Future<ComicDocument> Function(DocumentId, CancellationToken)?
    openVolumeDocument,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final launcher = ReaderLauncher(
      iPhone: iPhone,
      catalog: catalog,
      annotationStore: notes,
      openDocument: (id) async => document(id),
      openVolumeDocument: openVolumeDocument,
      preferences: preferences,
      appPreferences: appPreferences,
      readingStatistics: readingStatistics,
      attachments: attachments,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => launcher.open(
                context,
                documents.first.id,
                lookupOnly: lookupOnly,
                onReturnHome: onReturnHome,
              ),
              child: const Text('Open reader'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open reader'));
    await tester.pumpAndSettle();
  }
}

class _FailingNoteStore extends MemoryAnnotationStore {
  @override
  void save(Annotation annotation) => throw StateError('Synthetic write error');
}

class _VolumeDocument extends ComicDocument implements ComicInfoDocument {
  _VolumeDocument(
    String id,
    this.number, {
    this.edition,
    this.resumePage,
    this.invalid = false,
    this.completed = false,
    this.embeddedComicInfo,
  }) : id = DocumentId(id);

  @override
  final DocumentId id;
  final int number;
  final String? edition;
  final int? resumePage;
  final bool invalid;
  final bool completed;
  @override
  final ComicInfo? embeddedComicInfo;
  final reads = <int>[];
  int closes = 0;

  @override
  String get fingerprint => 'fingerprint-${id.value}';

  @override
  late final List<ComicPage> pages = [
    for (var i = 0; i < 3; i++)
      ComicPage(
        id: PageId('${id.value}-$i'),
        index: i,
        size: _image.length,
        name: '$i.png',
        locator: SourcePageLocator(
          entryName: '$i.png',
          entryOccurrence: 0,
          archiveOrder: i,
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

  static final _image = Uint8List.fromList(
    img.encodePng(img.Image(width: 32, height: 48)),
  );

  @override
  Future<Uint8List> readPage(int index) async {
    if (closes != 0) throw StateError('Read after close');
    reads.add(index);
    return invalid ? Uint8List.fromList([1, 2, 3]) : _image;
  }

  @override
  void close() => closes++;
}

class _RetryLastPage extends _VolumeDocument {
  _RetryLastPage() : super('retry', 1);
  bool available = false;

  @override
  Future<Uint8List> readPage(int index) async {
    if (!available && index == pageCount - 1) throw StateError('Offline');
    return super.readPage(index);
  }
}

class _SpreadVolumeDocument extends _VolumeDocument {
  _SpreadVolumeDocument() : super('spread-note', 1);

  @override
  Future<Uint8List> readPage(int index) async {
    await super.readPage(index);
    final image = img.Image(width: 32, height: 48);
    img.fill(
      image,
      color: index.isEven
          ? img.ColorRgb8(205, 56, 44)
          : img.ColorRgb8(42, 79, 208),
    );
    return img.encodePng(image);
  }
}
