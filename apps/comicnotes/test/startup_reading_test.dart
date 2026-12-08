import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/library/library_resource_link.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'fixtures/library_navigation.dart';
import 'remote_fixture.dart';
import 'support/widget_io.dart';

void main() {
  testWidgets('graceful exit flushes the pending reader snapshot', (
    tester,
  ) async {
    _inbox(tester);
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('reader-exit-'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/reader-preferences.json');
    final preferences = ReaderPreferencesStore(file: file);
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: MemoryLibraryCatalog(),
        readerPreferences: preferences,
      ),
    );
    await tester.pumpAndSettle();
    preferences.rememberLastRead('recent');
    preferences.setDefaults(const ReaderPreferences(layout: 'continuous'));
    expect(file.existsSync(), isFalse);

    final lifecycle =
        tester.state(find.byType(ComicNotesApp)) as WidgetsBindingObserver;
    final exit = await finishWidgetIO(tester, lifecycle.didRequestAppExit());

    expect(exit, AppExitResponse.exit);
    final reopened = ReaderPreferencesStore(file: file);
    addTearDown(reopened.dispose);
    expect(reopened.lastReadDocumentId, 'recent');
    expect(reopened.defaults.layout, 'continuous');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('restart restores the last opened volume and its stable page', (
    tester,
  ) async {
    _viewport(tester);
    _inbox(tester);
    final directory = Directory.systemTemp.createTempSync('startup-reading-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final appFile = File('${directory.path}/app.json');
    final readerFile = File('${directory.path}/reader.json');
    final initialApp = _preferences(file: appFile);
    final initialReader = ReaderPreferencesStore(file: readerFile)
      ..setDefaults(const ReaderPreferences(doublePage: false))
      ..rememberLastRead('first');
    addTearDown(initialReader.dispose);
    await finishWidgetIO(tester, initialReader.flush());
    final catalog = MemoryLibraryCatalog([
      _entry('first', 1, page: 1),
      _entry('second', 2),
    ]);
    final opened = <DocumentId>[];
    Future<ComicDocument> open(DocumentId id) async {
      opened.add(id);
      return _Document(id);
    }

    final app = AppPreferencesStore(file: initialApp.file);
    addTearDown(app.dispose);
    final reader = ReaderPreferencesStore(file: initialReader.file);
    addTearDown(reader.dispose);
    await _mount(tester, catalog, app, reader, open);
    await _waitForReader(tester, 'first');
    expect(_reader(tester).initialPage, 1);
    expect(opened, [const DocumentId('first')]);
    await tester.tap(find.byTooltip('下一卷'));
    await _waitForReader(tester, 'second');
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(reader.lastReadDocumentId, 'second');
    expect(
      catalog.browseDocument(const DocumentId('second'))!.progress!.pageIndex,
      1,
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    app.setTheme(ThemeMode.dark);
    await tester.pumpAndSettle();
    expect(opened, [const DocumentId('first'), const DocumentId('second')]);
    expect(find.byType(ComicReaderScreen), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await finishWidgetIO(tester, reader.flush());

    final reopenedApp = AppPreferencesStore(file: appFile);
    addTearDown(reopenedApp.dispose);
    final reopenedReader = ReaderPreferencesStore(file: readerFile);
    addTearDown(reopenedReader.dispose);
    await _mount(tester, catalog, reopenedApp, reopenedReader, open);
    await _waitForReader(tester, 'second');
    expect(_reader(tester).initialPage, 1);
    expect(opened.last, const DocumentId('second'));
    expect(opened.length, 3);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets('older preferences resume the most recent existing progress', (
    tester,
  ) async {
    _viewport(tester);
    _inbox(tester);
    final catalog = MemoryLibraryCatalog([
      _entry('first', 1, page: 1),
      _entry('second', 2, page: 2),
    ]);
    final reader = ReaderPreferencesStore();
    await _mount(
      tester,
      catalog,
      _preferences(),
      reader,
      (id) async => _Document(id),
    );
    await _waitForReader(tester, 'second');
    expect(_reader(tester).initialPage, 2);
    expect(reader.lastReadDocumentId, 'second');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cold start advances from a completed volume to page one', (
    tester,
  ) async {
    _viewport(tester);
    _inbox(tester);
    final opened = <DocumentId>[];
    final catalog = MemoryLibraryCatalog([
      _entry('first', 1, page: 2, completed: true),
      _entry('second', 2),
    ]);
    final reader = ReaderPreferencesStore()..rememberLastRead('first');
    addTearDown(reader.dispose);
    await _mount(tester, catalog, _preferences(), reader, (id) async {
      opened.add(id);
      return _Document(id);
    });
    await _waitForReader(tester, 'second');
    expect(opened, [const DocumentId('second')]);
    expect(_reader(tester).initialPage, 0);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'no history, deleted records and unavailable files keep the library',
    (tester) async {
      _viewport(tester);
      _inbox(tester);
      for (final scenario in ['no-history', 'deleted', 'unavailable']) {
        final app = _preferences();
        final reader = ReaderPreferencesStore();
        if (scenario != 'no-history') {
          reader.rememberLastRead(scenario == 'deleted' ? 'missing' : 'first');
        }
        final catalog = MemoryLibraryCatalog([
          _entry('first', 1, unavailable: scenario == 'unavailable'),
          if (scenario != 'no-history') _entry('older', 2, page: 1),
        ]);
        var opens = 0;
        await _mount(tester, catalog, app, reader, (_) async {
          opens++;
          throw StateError('Unavailable startup must not open another book');
        });
        await tester.pumpAndSettle();
        app.setTheme(ThemeMode.dark);
        await tester.pumpAndSettle();
        expect(opens, 0, reason: scenario);
        expect(_selectedSection(tester), '漫画');
        expect(find.byType(ComicReaderScreen), findsNothing);
        expect(find.byType(AlertDialog), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed restoration is attempted once and does not prompt recovery',
    (tester) async {
      _viewport(tester);
      _inbox(tester);
      final app = _preferences();
      final reader = ReaderPreferencesStore()..rememberLastRead('first');
      final catalog = MemoryLibraryCatalog([_entry('first', 1, page: 1)]);
      var attempts = 0;
      await _mount(tester, catalog, app, reader, (_) async {
        attempts++;
        throw const ComicDocumentException('Unavailable at startup');
      });
      await tester.pumpAndSettle();
      app.setTheme(ThemeMode.dark);
      tester.view.physicalSize = const Size(1000, 800);
      await tester.pumpAndSettle();
      expect(attempts, 1);
      expect(_selectedSection(tester), '漫画');
      expect(find.byType(ComicReaderScreen), findsNothing);
      expect(find.textContaining('Unavailable at startup'), findsNothing);
      expect(reader.lastReadDocumentId, 'first');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('cold-start external links take priority over last reading', (
    tester,
  ) async {
    _viewport(tester);
    _inbox(tester, pending: Future.value(_secondLink));
    final opened = <DocumentId>[];
    final catalog = MemoryLibraryCatalog([
      _entry('first', 1, page: 1),
      _entry('second', 2, page: 2),
    ]);
    await _mount(
      tester,
      catalog,
      _preferences(),
      ReaderPreferencesStore()..rememberLastRead('first'),
      (id) async {
        opened.add(id);
        return _Document(id);
      },
    );
    await _waitForReader(tester, 'second');
    expect(
      _reader(tester).initialPage,
      0,
      reason: 'The external start link wins',
    );
    expect(opened, [const DocumentId('second')]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    expect(opened, [const DocumentId('second')]);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'cold-start CBZ opens its existing record before last reading and releases its lease',
    (tester) async {
      _viewport(tester);
      final root = Directory.systemTemp.createTempSync('startup-file-inbox-');
      addTearDown(() => root.deleteSync(recursive: true));
      addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
      final source = File('${root.path}/selected/Volume 2.cbz');
      final managed = File('${root.path}/managed/second.cbz');
      final archive = remoteArchive(count: 3);
      for (final file in [source, managed]) {
        file.parent.createSync(recursive: true);
        file.writeAsBytesSync(archive);
      }
      // A preferred cover keeps background thumbnail opens out of the
      // reader-open count while the selected file is compared for reuse.
      final cover = File('${root.path}/cover.png')
        ..writeAsBytesSync(_Document._image);
      final released = <String>[];
      var sourceInboxReady = 0;
      _inbox(
        tester,
        onSourceReady: () => sourceInboxReady++,
        fileHandler: (call) async {
          switch (call.method) {
            case 'ready':
              return [
                {
                  'paths': [source.path],
                  'lease': 'cold-start-cbz-lease',
                },
              ];
            case 'release':
              released.add(call.arguments as String);
            case 'copyFile':
              await File(
                call.arguments['source'] as String,
              ).copy(call.arguments['target'] as String);
          }
          return null;
        },
      );
      final catalog = MemoryLibraryCatalog([
        _entry('first', 1, page: 1, cover: cover.uri),
        _entry(
          'second',
          2,
          page: 2,
          origin: source.path,
          managedPath: managed.path,
          cover: cover.uri,
        ),
      ]);
      final reader = ReaderPreferencesStore()
        ..setDefaults(const ReaderPreferences(doublePage: false))
        ..rememberLastRead('first');
      addTearDown(reader.dispose);
      final opened = <DocumentId>[];
      await _mount(tester, catalog, _preferences(), reader, (id) async {
        opened.add(id);
        return _Document(id);
      }, documentsDirectory: managed.parent.path);
      final importAndRead = find.text('加入书库并阅读');
      await _waitFor(
        tester,
        () => importAndRead.evaluate().isNotEmpty,
        'file opening choice',
      );
      expect(opened, isEmpty);
      await tester.tap(importAndRead);
      final useExisting = find.text('阅读书库文件');
      await _waitFor(
        tester,
        () => useExisting.evaluate().isNotEmpty,
        'exact duplicate confirmation',
      );
      expect(find.text('书库中已有相同文件'), findsOneWidget);
      await tester.tap(useExisting);
      await _waitForReader(tester, 'second');
      expect(opened, [const DocumentId('second')]);
      expect(_reader(tester).initialPage, 2);
      expect(reader.lastReadDocumentId, 'second');
      expect(catalog.entries, hasLength(2));
      expect(
        managed.parent.listSync().map((entry) => entry.path),
        [managed.path],
        reason: 'The already readable copy is reused',
      );
      expect(
        sourceInboxReady,
        1,
        reason: 'Other native inboxes register while the file reader is open',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(released, ['cold-start-cbz-lease']);
      expect(opened, [const DocumentId('second')]);
      expect(find.byType(ComicReaderScreen), findsNothing);
      expect(_selectedSection(tester), '漫画');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );

  for (final hasSourceLink in [false, true]) {
    testWidgets(
      'file inbox PlatformException preserves source-link and restore startup (link: $hasSourceLink)',
      (tester) async {
        _viewport(tester);
        var sourceInboxReady = 0;
        _inbox(
          tester,
          pending: hasSourceLink ? Future.value(_secondLink) : null,
          onSourceReady: () => sourceInboxReady++,
          fileHandler: (call) async {
            if (call.method == 'ready') {
              throw PlatformException(code: 'inboxUnavailable');
            }
            return null;
          },
        );
        final opened = <DocumentId>[];
        final reader = ReaderPreferencesStore()..rememberLastRead('first');
        addTearDown(reader.dispose);
        await _mount(
          tester,
          MemoryLibraryCatalog([
            _entry('first', 1, page: 1),
            _entry('second', 2, page: 2),
          ]),
          _preferences(),
          reader,
          (id) async {
            opened.add(id);
            return _Document(id);
          },
        );
        final selected = hasSourceLink ? 'second' : 'first';
        await _waitForReader(tester, selected);
        expect(sourceInboxReady, 1);
        expect(opened, [DocumentId(selected)]);
        expect(_reader(tester).initialPage, hasSourceLink ? 0 : 1);
        expect(reader.lastReadDocumentId, selected);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(ComicReaderScreen), findsNothing);
        expect(opened, [DocumentId(selected)]);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final waitingForInbox in [true, false]) {
    testWidgets(
      'manual navigation cancels startup recovery (inbox: $waitingForInbox)',
      (tester) async {
        _viewport(tester);
        final inbox = Completer<String?>();
        final opening = Completer<ComicDocument>();
        final lateDocument = _Document(const DocumentId('first'));
        _inbox(tester, pending: waitingForInbox ? inbox.future : null);
        var opens = 0;
        await _mount(
          tester,
          MemoryLibraryCatalog([_entry('first', 1, page: 1)]),
          _preferences(),
          ReaderPreferencesStore()..rememberLastRead('first'),
          (_) {
            opens++;
            return opening.future;
          },
        );
        await tester.pump();
        await tapLibraryDestination(tester, '笔记');
        await tester.pump();
        if (waitingForInbox) {
          inbox.complete(null);
        } else {
          expect(opens, 1);
          opening.complete(lateDocument);
        }
        await tester.pumpAndSettle();
        expect(opens, waitingForInbox ? 0 : 1);
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('library-window-title')))
              .data,
          '笔记工作区',
        );
        expect(find.byType(ComicReaderScreen), findsNothing);
        if (!waitingForInbox) expect(lateDocument.closes, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('a live external link supersedes an unfinished startup open', (
    tester,
  ) async {
    _viewport(tester);
    _inbox(tester);
    final pending = Completer<ComicDocument>();
    final lateDocument = _Document(const DocumentId('first'));
    final opened = <DocumentId>[];
    await _mount(
      tester,
      MemoryLibraryCatalog([_entry('first', 1), _entry('second', 2)]),
      _preferences(),
      ReaderPreferencesStore()..rememberLastRead('first'),
      (id) {
        opened.add(id);
        return id.value == 'first'
            ? pending.future
            : Future.value(_Document(id));
      },
    );
    await tester.pump();
    expect(opened, [const DocumentId('first')]);
    unawaited(
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        _sourceChannel.name,
        _sourceChannel.codec.encodeMethodCall(MethodCall('open', _secondLink)),
        (_) {},
      ),
    );
    pending.complete(lateDocument);
    await _waitForReader(tester, 'second');
    expect(opened, [const DocumentId('first'), const DocumentId('second')]);
    expect(lateDocument.closes, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ComicReaderScreen), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}

const _sourceChannel = MethodChannel('comicnotes/source-links');
final _secondLink = const DocumentResourceLink(
  DocumentId('second'),
).uri.toString();

void _inbox(
  WidgetTester tester, {
  Future<String?>? pending,
  Future<Object?> Function(MethodCall)? fileHandler,
  VoidCallback? onSourceReady,
}) {
  final messenger = tester.binding.defaultBinaryMessenger;
  const files = MethodChannel('comicnotes/file-access');
  messenger.setMockMethodCallHandler(
    files,
    fileHandler ?? (call) async => call.method == 'ready' ? <Object>[] : null,
  );
  addTearDown(() => messenger.setMockMethodCallHandler(files, null));
  messenger.setMockMethodCallHandler(_sourceChannel, (call) async {
    if (call.method != 'ready') return null;
    onSourceReady?.call();
    return await pending;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_sourceChannel, null));
}

void _viewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

AppPreferencesStore _preferences({File? file}) {
  final store = AppPreferencesStore(file: file)
    ..setStartupPage(AppStartupPage.lastRead);
  addTearDown(store.dispose);
  return store;
}

Future<void> _mount(
  WidgetTester tester,
  LibraryCatalog catalog,
  AppPreferencesStore app,
  ReaderPreferencesStore reader,
  Future<ComicDocument> Function(DocumentId) open, {
  String? documentsDirectory,
}) => tester.pumpWidget(
  ComicNotesApp(
    catalog: catalog,
    appPreferences: app,
    readerPreferences: reader,
    openDocument: open,
    documentsDirectory: documentsDirectory,
  ),
);

ComicReaderScreen _reader(WidgetTester tester) =>
    tester.widget<ComicReaderScreen>(find.byType(ComicReaderScreen));

String _selectedSection(WidgetTester tester) => tester
    .widgetList<CNSidebarItem>(find.byType(CNSidebarItem))
    .singleWhere((item) => item.selected)
    .label;

Future<void> _waitForReader(WidgetTester tester, String id) async {
  final screen = find.byType(ComicReaderScreen);
  final rendered = find.descendant(of: screen, matching: find.byType(RawImage));
  await _waitFor(
    tester,
    () =>
        screen.evaluate().isNotEmpty &&
        _reader(tester).document.id.value == id &&
        tester
            .widgetList<RawImage>(rendered)
            .any((image) => image.image != null),
    'reader for $id',
  );
  // Last-read persistence happens after a decoded page is actually shown.
  await tester.pump();
  await tester.pumpAndSettle();
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() ready,
  String target,
) async {
  for (var attempt = 0; attempt < 100; attempt++) {
    await tester.pump(const Duration(milliseconds: 20));
    if (ready()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Expected $target did not appear');
}

LibraryEntry _entry(
  String id,
  int number, {
  int? page,
  bool completed = false,
  bool unavailable = false,
  String? origin,
  String? managedPath,
  Uri? cover,
}) {
  final documentId = DocumentId(id);
  const seriesId = SeriesId('series');
  return LibraryEntry(
    series: Series(id: seriesId, title: 'Test series', coverUri: cover),
    publication: Publication(
      id: PublicationId('volume-$id'),
      seriesId: seriesId,
      title: 'Volume $number',
      number: number,
    ),
    document: Document(
      id: documentId,
      format: DocumentFormat.cbz,
      pageCount: 3,
    ),
    progress: page == null
        ? null
        : DocumentProgress(
            documentId: documentId,
            pageId: PageId('$id-$page'),
            pageIndex: completed ? page : 0,
            completed: completed,
            updatedAt: DateTime.utc(2026, number, 1),
          ),
    originLocations: [?origin],
    replica: unavailable || managedPath != null
        ? DocumentReplica(
            id: DocumentReplicaId('copy-$id'),
            documentId: documentId,
            sourceId: const SourceId('local'),
            locator: SourceLocator(managedPath ?? '/missing/$id.cbz'),
            kind: managedPath == null
                ? DocumentReplicaKind.local
                : DocumentReplicaKind.managedLocal,
            availability: unavailable
                ? DocumentAvailability.missing
                : DocumentAvailability.available,
          )
        : null,
  );
}

class _Document extends ComicDocument {
  _Document(this.id);
  @override
  final DocumentId id;
  int closes = 0;
  static final _image = Uint8List.fromList(
    img.encodePng(img.Image(width: 32, height: 48)),
  );

  @override
  String get fingerprint => 'fingerprint-${id.value}';
  @override
  late final pages = [
    for (var index = 0; index < 3; index++)
      ComicPage(
        id: PageId('${id.value}-$index'),
        index: index,
        size: _image.length,
        name: '$index.png',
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
  Future<Uint8List> readPage(int index) async => _image;
  @override
  void close() => closes++;
}
