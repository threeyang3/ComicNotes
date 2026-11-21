import 'dart:io';

import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/app/ipad_comicnotes_app.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'remote_fixture.dart';

void main() {
  for (final ipad in [false, true]) {
    testWidgets('external files replace the visible reader (iPad: $ipad)', (
      tester,
    ) async {
      final fixture = await _mount(tester, ipad: ipad);
      await _chooseImportAndRead(tester);
      await _useExistingFile(tester);
      await _waitForReader(tester, fixture.first.document.id);
      await fixture.send(fixture.second, 'second-open');
      await _chooseImportAndRead(tester);
      await _useExistingFile(tester);
      await _waitForReader(tester, fixture.second.document.id);
      expect(fixture.released, ['first-open', 'second-open']);
      expect(find.byType(ComicReaderScreen), findsOneWidget);
      expect(fixture.deps.catalog.browseEntries, hasLength(2));

      // The old reader's completion must not clear its replacement's close
      // callback, otherwise a third request is stranded behind the new route.
      await fixture.send(fixture.first, 'third-open');
      await _chooseImportAndRead(tester);
      await _useExistingFile(tester);
      await _waitForReader(tester, fixture.first.document.id);
      expect(fixture.released, ['first-open', 'second-open', 'third-open']);
      expect(find.byType(ComicReaderScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'cancelled external navigation preserves the draft (iPad: $ipad)',
      (tester) async {
        final fixture = await _mount(tester, ipad: ipad, resumeFirst: true);
        await _chooseImportAndRead(tester);
        await _useExistingFile(tester);
        await _waitForReader(tester, fixture.first.document.id);
        expect(_reader(tester).initialPage, 1);
        final page = fixture.deps.catalog
            .browseDocument(fixture.first.document.id)!
            .progress!
            .pageIndex;
        await tester.tap(find.byTooltip('添加笔记'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('画面笔记'));
        await tester.pumpAndSettle();
        final canvas = tester.widget<AnnotationCanvas>(
          find.byType(AnnotationCanvas).first,
        );
        canvas.onRegionCreated!(NormalizedRect(.2, .2, .7, .7));
        await _waitFor(
          tester,
          () => find.byKey(const ValueKey('note-body')).evaluate().isNotEmpty,
        );
        await tester.enterText(
          find.byKey(const ValueKey('note-body')),
          '尚未保存的草稿',
        );

        await fixture.send(fixture.second, 'cancelled-mode');
        await _waitFor(tester, () => _importAndRead.evaluate().isNotEmpty);
        await tester.tap(
          find.descendant(of: find.byType(CNDialog), matching: find.text('取消')),
        );
        await tester.pumpAndSettle();
        expect(_reader(tester).document.id, fixture.first.document.id);
        expect(find.text('尚未保存的草稿'), findsOneWidget);
        expect(find.text('留在当前页'), findsNothing);
        expect(fixture.released, ['first-open', 'cancelled-mode']);

        await fixture.send(fixture.second, 'cancelled-open');
        await _chooseImportAndRead(tester);
        await _waitFor(tester, () => find.text('留在当前页').evaluate().isNotEmpty);
        await tester.tap(find.text('留在当前页'));
        await tester.pumpAndSettle();
        expect(_reader(tester).document.id, fixture.first.document.id);
        expect(find.text('尚未保存的草稿'), findsOneWidget);
        expect(
          fixture.deps.catalog
              .browseDocument(fixture.first.document.id)!
              .progress!
              .pageIndex,
          page,
        );
        expect(
          fixture.deps.annotationStore.forDocument(fixture.first.document.id),
          isEmpty,
        );
        expect(fixture.released, [
          'first-open',
          'cancelled-mode',
          'cancelled-open',
        ]);

        await fixture.send(fixture.second, 'accepted-open');
        await _chooseImportAndRead(tester);
        await _waitFor(tester, () => find.text('放弃并继续').evaluate().isNotEmpty);
        await tester.tap(find.text('放弃并继续'));
        await _useExistingFile(tester);
        await _waitForReader(tester, fixture.second.document.id);
        expect(fixture.released, [
          'first-open',
          'cancelled-mode',
          'cancelled-open',
          'accepted-open',
        ]);
        expect(find.text('尚未保存的草稿'), findsNothing);
        expect(
          fixture.deps.annotationStore.forDocument(fixture.first.document.id),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}

const _files = MethodChannel('comicnotes/file-access');
const _links = MethodChannel('comicnotes/source-links');

Future<_Fixture> _mount(
  WidgetTester tester, {
  required bool ipad,
  bool resumeFirst = false,
}) async {
  tester.view.physicalSize = const Size(1200, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final root = Directory.systemTemp.createTempSync('external-file-navigation-');
  addTearDown(() => root.deleteSync(recursive: true));
  final deps = (await tester.runAsync(
    () => openAppDependencies(isolatedTestDirectory: root),
  ))!;
  deps.preparations.setWindowHidden(true);
  deps.nutstoreSync.setPollingPaused(true);
  addTearDown(() async {
    deps.sources.dispose();
    deps.downloadQueue.dispose();
    deps.preparations.dispose();
    deps.readingProgressSync.dispose();
    deps.nutstoreSync.dispose();
    deps.baiduImportUpload.dispose();
    deps.accounts.dispose();
    deps.agentSettings.dispose();
    deps.readingStatistics.dispose();
    deps.personalReviews.dispose();
    deps.contentSearch?.dispose();
    await deps.personalData?.store.dispose();
    deps.database.dispose();
  });
  final entries = (await tester.runAsync(() async {
    final input = Directory(p.join(root.path, '原文件', '测试漫画'));
    await input.create(recursive: true);
    final importer = LocalComicImporter(
      catalog: deps.catalog,
      directory: deps.documentsDirectory,
    );
    final result = <LibraryEntry>[];
    for (final number in [1, 2]) {
      final source = File(p.join(input.path, '第 $number 卷.cbz'));
      await source.writeAsBytes(remoteArchive(count: number + 2));
      result.add((await importer.importFile(source.path)).entry);
    }
    return result;
  }))!;
  if (resumeFirst) {
    deps.catalog.updateProgress(
      DocumentProgress(
        documentId: entries.first.document.id,
        pageId: deps.catalog.pagesForDocument(entries.first.document.id)[1].id,
        pageIndex: 1,
        updatedAt: DateTime.utc(2026),
      ),
    );
  }
  final preferences = ReaderPreferencesStore(
    file: File(p.join(root.path, 'reader-preferences.json')),
  )..setDefaults(const ReaderPreferences(doublePage: false));
  preferences.dispose();
  final fixture = _Fixture(tester, deps, entries[0], entries[1]);
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_files, (call) async {
    switch (call.method) {
      case 'ready':
        return [fixture.selection(fixture.first, 'first-open')];
      case 'release':
        fixture.released.add(call.arguments as String);
      case 'copyFile':
        await File(
          call.arguments['source'] as String,
        ).copy(call.arguments['target'] as String);
    }
    return null;
  });
  messenger.setMockMethodCallHandler(_links, (_) async => null);
  addTearDown(() {
    messenger.setMockMethodCallHandler(_files, null);
    messenger.setMockMethodCallHandler(_links, null);
  });
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  });
  await tester.pumpWidget(
    ipad
        ? IPadComicNotesApp(dependencies: deps)
        : ComicNotesApp(
            catalog: deps.catalog,
            annotationStore: deps.annotationStore,
            documentsDirectory: deps.documentsDirectory,
            preparations: deps.preparations,
            openDocument: deps.preparations.open,
          ),
  );
  return fixture;
}

class _Fixture {
  _Fixture(this.tester, this.deps, this.first, this.second);
  final WidgetTester tester;
  final AppDependencies deps;
  final LibraryEntry first, second;
  final released = <String>[];

  Map<String, Object> selection(LibraryEntry entry, String lease) => {
    'paths': entry.originLocations,
    'lease': lease,
  };

  Future<void> send(LibraryEntry entry, String lease) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _files.name,
        _files.codec.encodeMethodCall(
          MethodCall('open', selection(entry, lease)),
        ),
        (_) {},
      );
}

ComicReaderScreen _reader(WidgetTester tester) =>
    tester.widget<ComicReaderScreen>(find.byType(ComicReaderScreen));

final _importAndRead = find.text('加入书库并阅读');

Future<void> _chooseImportAndRead(WidgetTester tester) async {
  await _waitFor(tester, () => _importAndRead.evaluate().isNotEmpty);
  await tester.tap(_importAndRead);
}

Future<void> _useExistingFile(WidgetTester tester) async {
  final useExisting = find.text('阅读书库文件');
  await _waitFor(tester, () => useExisting.evaluate().isNotEmpty);
  expect(find.text('书库中已有相同文件'), findsOneWidget);
  await tester.tap(useExisting);
}

Future<void> _waitForReader(WidgetTester tester, DocumentId id) async {
  await _waitFor(
    tester,
    () =>
        find.byType(ComicReaderScreen).evaluate().length == 1 &&
        _reader(tester).document.id == id &&
        tester
            .widgetList<RawImage>(find.byType(RawImage))
            .any((image) => image.image != null),
  );
  await tester.pumpAndSettle();
}

Future<void> _waitFor(WidgetTester tester, bool Function() ready) async {
  for (var attempt = 0; attempt < 150; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    if (ready()) {
      await tester.pump(const Duration(milliseconds: 300));
      return;
    }
  }
  fail('Expected reader navigation state did not appear');
}
