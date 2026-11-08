import 'dart:async';
import 'dart:typed_data';

import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes/features/library/book_metadata.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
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

    final heading = find.text('书目信息');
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
    expect(find.text('文件出版社'), findsOneWidget);
    expect(find.text('手工作者'), findsOneWidget);
    expect(find.text('文件作者'), findsNothing);
    expect(find.text('台版'), findsOneWidget);
    expect(find.text('出版与创作'), findsOneWidget);
    expect(find.text('阅读与书库'), findsOneWidget);
    expect(find.text('第 3 / 10 页'), findsOneWidget);
    expect(find.text('已读'), findsOneWidget);
    expect(tester.getTopLeft(heading), headingPosition);
    expect(tester.getTopLeft(done), donePosition);
    expect(file.closed, isTrue);
    expect(opens, 1);

    final details = find.text('文件详情');
    expect(find.text('CBZ'), findsNothing);
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text('CBZ'), findsOneWidget);
    expect(find.text('2.5 MiB'), findsOneWidget);
  });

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
}

const _documentId = DocumentId('document');

Future<void> _show(
  WidgetTester tester,
  Future<ComicDocument> Function(DocumentId) open,
) async {
  const seriesId = SeriesId('series');
  final entry = LibraryEntry(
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
          onPressed: () => showBookMetadata(context, entry, openDocument: open),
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
