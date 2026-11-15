import 'dart:async';
import 'dart:io';

import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/book_metadata.dart';
import 'package:comicnotes/features/library/edition_tags.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'reuses verified metadata and rereads an updated archive or companion',
    () async {
      var opens = 0;
      String? version = 'original';
      final loader = BookMetadataLoader(
        openDocument: (_) async {
          opens++;
          return _MetadataDocument();
        },
        localSourceVersion: (_) async => version,
      );
      loader.remember(
        _documentId,
        'original',
        const ComicInfo(publisher: '导入时的出版社'),
      );

      expect((await loader.load(_documentId))?.publisher, '导入时的出版社');
      expect(opens, 0);
      version = 'updated companion';
      expect((await loader.load(_documentId))?.publisher, '文件出版社');
      expect((await loader.load(_documentId))?.publisher, '文件出版社');
      expect(opens, 1);
      version = null;
      expect((await loader.load(_documentId))?.publisher, '文件出版社');
      expect(opens, 2);
    },
  );

  testWidgets('metadata panel keeps its layout when file fields arrive', (
    tester,
  ) async {
    final pending = Completer<ComicDocument>();
    var opens = 0;
    await _show(tester, (_) {
      opens++;
      return pending.future;
    });

    final heading = find.text('文件详情');
    final done = find.text('完成');
    final headingPosition = tester.getTopLeft(heading);
    final donePosition = tester.getTopLeft(done);
    expect(find.text('正在读取书目信息…'), findsOneWidget);
    expect(find.byType(ComicCover), findsOneWidget);
    expect(find.text('书库卷名'), findsOneWidget);
    expect(opens, 1);

    final file = _MetadataDocument();
    pending.complete(file);
    await tester.pumpAndSettle();

    expect(find.text('正在读取书目信息…'), findsNothing);
    expect(find.text('书库卷名'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is EditionTag && w.label == '文件出版社'),
      findsOneWidget,
    );
    expect(find.text('文件出版社'), findsNWidgets(2));
    expect(find.text('手工作者'), findsOneWidget);
    expect(find.text('文件作者'), findsNothing);
    expect(find.text('台'), findsOneWidget);
    expect(find.byTooltip('台版'), findsOneWidget);
    expect(find.text('出版与创作'), findsOneWidget);
    expect(find.text('阅读与书库'), findsOneWidget);
    expect(find.text('第 3 / 10 页'), findsOneWidget);
    expect(find.text('已读'), findsOneWidget);
    expect(tester.getTopLeft(heading), headingPosition);
    expect(tester.getTopLeft(done), donePosition);
    expect(file.closed, isTrue);
    expect(opens, 1);

    expect(find.text('CBZ'), findsOneWidget);
    expect(find.text('2.5 MiB'), findsOneWidget);
  });

  testWidgets(
    'macOS file details update the open sheet and return to the editor',
    (tester) async {
      const channel = MethodChannel('comicnotes/book-inspector');
      final messenger = tester.binding.defaultBinaryMessenger;
      final sheet = Completer<bool>();
      final metadata = Completer<ComicDocument>();
      final paths = Completer<List<BookFilePath>>();
      final calls = <MethodCall>[];
      var edits = 0;
      var metadataReads = 0;
      var pathReads = 0;
      messenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call);
        if (call.method == 'show') return sheet.future;
        return Future<Object?>.value();
      });
      addTearDown(() {
        if (!sheet.isCompleted) sheet.complete(false);
        messenger.setMockMethodCallHandler(channel, null);
      });
      await _show(
        tester,
        (_) {
          metadataReads++;
          return metadata.future;
        },
        loadFilePaths: () {
          pathReads++;
          return paths.future;
        },
        onEditEditorial: () => edits++,
      );

      await tester.tap(find.text('打开'));
      await tester.pump();
      expect(calls.map((call) => call.method), ['show']);
      expect(metadataReads, 1);
      expect(pathReads, 1);
      expect(find.text('文件详情'), findsNothing);
      expect(CNModalActivity.active.value, isTrue);
      final open = calls.single.arguments as Map;
      expect(open['title'], '书库系列');
      expect(open['editable'], isTrue);
      expect(open['subtitles'], containsAll(['书库卷名', '手工作者']));
      final initialFile = (open['sections'] as List).first as Map;
      expect(initialFile['statuses'], [
        {'text': '正在读取文件路径…', 'loading': true},
        {'text': '正在读取书目信息…', 'loading': true},
      ]);

      paths.complete(const [BookFilePath('网盘路径', '/漫画/卷 1.cbz')]);
      final document = _MetadataDocument();
      metadata.complete(document);
      await tester.pump();

      expect(calls.map((call) => call.method), ['show', 'update', 'update']);
      final update = calls.last.arguments as Map;
      expect(update['id'], open['id']);
      final sections = update['sections'] as List;
      final fields = (sections.first as Map)['fields'] as List;
      final path = fields.cast<Map>().singleWhere((f) => f['copy'] == true);
      expect(path, {'label': '网盘路径', 'value': '/漫画/卷 1.cbz', 'copy': true});
      final publication = sections.cast<Map>().singleWhere(
        (section) => section['title'] == '出版与创作',
      );
      final publisher = (publication['fields'] as List).cast<Map>().singleWhere(
        (field) => field['label'] == '出版社',
      );
      expect(publisher['value'], '文件出版社');
      final editionTags = (update['editionTags'] as List).cast<Map>();
      expect(
        {for (final tag in editionTags) tag['label']: tag['displayLabel']},
        {'台版': '台', '文件出版社': '文件出版社'},
      );
      expect(document.closed, isTrue);
      expect(edits, 0);
      sheet.complete(true);
      await tester.pump();
      expect(edits, 1);
      expect(CNModalActivity.active.value, isFalse);
    },
    variant: const TargetPlatformVariant({TargetPlatform.macOS}),
  );

  testWidgets('failed metadata load shows the catalog information', (
    tester,
  ) async {
    final pending = Completer<ComicDocument>();
    await _show(tester, (_) => pending.future);
    pending.completeError(StateError('remote file unavailable'));
    await tester.pumpAndSettle();

    expect(find.text('正在读取书目信息…'), findsNothing);
    expect(find.text('书库卷名'), findsOneWidget);
    expect(find.text('书库原名'), findsOneWidget);
    expect(find.text('无法读取文件的书目信息。'), findsOneWidget);
    expect(find.text('出版与创作'), findsNothing);
  });

  test(
    'file paths resolve cloud metadata and never present opaque IDs or signed URLs',
    () async {
      final source = _PathSource();
      final registry = SourceRegistry([source]);
      final book = _pathBook(source.id, SourceLocator('file:123'));
      expect(knownBookFilePaths(book).map((value) => value.path), [
        '/archive/original.cbz',
      ]);
      final paths = await loadBookFilePaths(book, sources: registry);
      expect(paths.map((value) => value.path), [
        '/archive/original.cbz',
        '/漫画/风之谷/卷 1.cbz',
      ]);
      expect(source.stats, 1);
      expect(paths.last.label, '网盘路径 · 测试网盘');
      source.path = 'https://download.invalid/file?token=private';
      expect(
        (await loadBookFilePaths(
          book,
          sources: registry,
        )).map((value) => value.path),
        ['/archive/original.cbz'],
      );
      source.fail = true;
      expect(
        (await loadBookFilePaths(book, sources: registry)).single.path,
        '/archive/original.cbz',
      );

      final webdav = _pathBook(
        source.id,
        SourceLocator('webdav:/Comics/%E9%A3%8E%E4%B9%8B%E8%B0%B7%201.cbz'),
      );
      final before = source.stats;
      expect(
        (await loadBookFilePaths(webdav, sources: registry)).first.path,
        '/Comics/风之谷 1.cbz',
      );
      expect(
        source.stats,
        before,
        reason: 'Known WebDAV paths do not need a metadata request',
      );
    },
  );

  testWidgets(
    'offline file details show and copy paths without opening the archive',
    (tester) async {
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('book-paths-'),
      ))!;
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/卷 1.cbr';
      final book = _pathBook(
        const SourceId('local'),
        SourceLocator(path),
        local: true,
      );
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await _show(
        tester,
        (_) async => throw StateError('Offline details must not open a file'),
        book: book,
      );
      await tester.pumpAndSettle();
      expect(find.text('文件详情'), findsOneWidget);
      expect(find.text(path), findsOneWidget);
      expect(find.text('CBR'), findsOneWidget);
      expect(find.text('无法读取文件的书目信息。'), findsNothing);
      final copy = find.byTooltip('复制路径').first;
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pump();
      expect(copied, path);
    },
  );

  testWidgets(
    'details load cloud paths once while retaining known paths on failure',
    (tester) async {
      final pending = Completer<List<BookFilePath>>();
      var calls = 0;
      final book = _pathBook(
        const SourceId('cloud'),
        SourceLocator('opaque-id'),
      );
      await _show(
        tester,
        (_) async => throw StateError('Pending files are not opened'),
        book: book,
        loadFilePaths: () {
          calls++;
          return pending.future;
        },
      );
      expect(find.text('/archive/original.cbz'), findsOneWidget);
      expect(find.text('正在读取文件路径…'), findsOneWidget);
      tester.view.physicalSize = const Size(900, 700);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pump();
      expect(calls, 1);
      pending.completeError(
        const SourceException(
          kind: SourceErrorKind.unavailable,
          message: 'unavailable',
          retryable: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('/archive/original.cbz'), findsOneWidget);
      expect(find.text('opaque-id'), findsNothing);
      expect(find.text('正在读取文件路径…'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

const _documentId = DocumentId('document');

Future<void> _show(
  WidgetTester tester,
  Future<ComicDocument> Function(DocumentId) open, {
  LibraryEntry? book,
  Future<List<BookFilePath>> Function()? loadFilePaths,
  VoidCallback? onEditEditorial,
}) async {
  const seriesId = SeriesId('series');
  final entry =
      book ??
      LibraryEntry(
        series: Series(
          id: seriesId,
          title: '书库系列',
          author: '手工作者',
          originalTitle: '书库原名',
        ),
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: seriesId,
          title: '书库卷名',
        ),
        document: Document(
          id: _documentId,
          format: DocumentFormat.cbz,
          pageCount: 10,
          expectedRemoteSize: 2621440,
        ),
        edition: '台版',
        progress: DocumentProgress(
          documentId: _documentId,
          pageIndex: 2,
          updatedAt: DateTime(2025, 3, 1),
          completed: true,
        ),
        replica: DocumentReplica(
          id: const DocumentReplicaId('remote-copy'),
          documentId: _documentId,
          sourceId: const SourceId('remote'),
          locator: SourceLocator('remote-file'),
          kind: DocumentReplicaKind.remote,
        ),
      );
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showBookMetadata(
            context,
            entry,
            openDocument: open,
            loadFilePaths: loadFilePaths,
            onEditEditorial: onEditEditorial,
          ),
          child: const Text('打开'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));
}

class _MetadataDocument extends ComicDocument implements ComicInfoDocument {
  bool closed = false;

  @override
  final embeddedComicInfo = const ComicInfo(writer: '文件作者', publisher: '文件出版社');

  @override
  DocumentId get id => _documentId;

  @override
  String get fingerprint => '';

  @override
  List<ComicPage> get pages => const [];

  @override
  List<DocumentPage> get documentPages => const [];

  @override
  Future<Uint8List> readPage(int index) =>
      throw StateError('Book metadata should not read pages');

  @override
  void close() => closed = true;
}

LibraryEntry _pathBook(
  SourceId source,
  SourceLocator locator, {
  bool local = false,
}) => LibraryEntry(
  series: Series(id: const SeriesId('series'), title: 'Series'),
  publication: const Publication(
    id: PublicationId('publication'),
    seriesId: SeriesId('series'),
    title: 'Volume',
  ),
  document: Document(
    id: _documentId,
    format: local ? DocumentFormat.cbr : DocumentFormat.cbz,
    pageCount: 0,
  ),
  replica: DocumentReplica(
    id: const DocumentReplicaId('copy'),
    documentId: _documentId,
    sourceId: source,
    locator: locator,
    kind: local ? DocumentReplicaKind.local : DocumentReplicaKind.remote,
    availability: DocumentAvailability.missing,
  ),
  originLocations: const [
    '/archive/original.cbz',
    'https://download.invalid/file?token=private',
  ],
);

class _PathSource implements StorageSource {
  @override
  final id = const SourceId('cloud');
  @override
  String get displayName => '测试网盘';
  @override
  SourceCapabilities get capabilities => const SourceCapabilities(stat: true);
  int stats = 0;
  bool fail = false;
  String path = '/漫画/风之谷/卷 1.cbz';
  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    stats++;
    if (fail) {
      throw const SourceException(
        kind: SourceErrorKind.unavailable,
        message: 'offline',
        retryable: false,
      );
    }
    return SourceStat(locator: locator, kind: SourceEntryKind.file, path: path);
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw StateError('No browsing');
  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => throw StateError('No content reads');
}
