import 'dart:typed_data';

import 'package:comicnotes/app/comicnotes_app.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart' show RemoteFixture;

void main() {
  testWidgets('an imported book on another Mac shows its original path', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final source = SqliteLibraryCatalog(sqlite3.openInMemory());
    final peer = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(source.close);
    addTearDown(peer.close);
    const path = '/Users/other/Comics/第一卷.cbz';
    final series = Series(id: const SeriesId('series'), title: '同步漫画');
    source.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: const PublicationId('vol-1'),
          seriesId: series.id,
          title: '第一卷',
        ),
        document: Document(
          id: const DocumentId('first-file'),
          format: DocumentFormat.cbz,
          pageCount: 4,
          fingerprint: 'a' * 64,
        ),
        originLocations: const [path],
      ),
    );
    peer.mergeLibraryEntries(source.exportLibraryEntries());
    var readerAttempts = 0;
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: peer,
        openDocument: (_) async {
          readerAttempts++;
          throw StateError('Other Mac path must never open here');
        },
      ),
    );
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('同步漫画').first);
    await tester.pumpAndSettle();
    expect(find.text('开始阅读'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, '暂不可读'), findsOneWidget);
    final row = find.text('暂不可读 · $path');
    expect(row, findsOneWidget);
    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.text('书库记录已同步，此 Mac 暂无可读文件。'), findsOneWidget);
    expect(find.text('原始位置'), findsOneWidget);
    expect(find.widgetWithText(SelectableText, path), findsOneWidget);
    expect(readerAttempts, 0);
    expect(peer.entries.single.replica, isNull);
    await tester.tap(find.widgetWithText(TextButton, '完成'));
    await tester.pumpAndSettle();

    Future<void> openDelete() async {
      final menu = find.byTooltip('卷册操作');
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除书库记录…'));
      await tester.pumpAndSettle();
    }

    await openDelete();
    expect(find.textContaining('原文件和笔记会保留'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(peer.entries, hasLength(1));

    await openDelete();
    await tester.tap(find.text('永久删除书库记录'));
    await tester.pumpAndSettle();
    expect(peer.entries, isEmpty);
    expect(row, findsNothing);
  });

  testWidgets('a volume with no local copy can read while connected', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
    addTearDown(catalog.close);
    final source = RemoteFixture(Uint8List(0));
    final registry = SourceRegistry([source]);
    final sources = SourcesController(
      registry: registry,
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      describeSources: () => const [],
    );
    addTearDown(sources.dispose);
    const document = DocumentId('remote-book');
    final series = Series(id: const SeriesId('series'), title: '云端漫画');
    catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: series.id,
          title: '第一卷',
        ),
        document: Document(
          id: document,
          format: DocumentFormat.cbz,
          pageCount: 4,
        ),
        replica: DocumentReplica(
          id: const DocumentReplicaId('remote-replica'),
          documentId: document,
          sourceId: source.id,
          location: 'remote-volume',
          kind: DocumentReplicaKind.remote,
        ),
      ),
    );
    catalog.updateProgress(
      DocumentProgress(
        documentId: document,
        pageIndex: 1,
        updatedAt: DateTime.utc(2026, 11, 1),
      ),
    );
    var readerAttempts = 0;
    await tester.pumpWidget(
      ComicNotesApp(
        catalog: catalog,
        sources: sources,
        openDocument: (_) async {
          readerAttempts++;
          throw StateError('The unavailable volume must not open');
        },
      ),
    );
    await tester.tap(find.text('全部').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('云端漫画').first);
    await tester.pumpAndSettle();
    expect(find.text('继续阅读'), findsOneWidget);

    registry.unregister(source.id);
    await tester.pumpAndSettle();
    expect(find.text('继续阅读'), findsNothing);
    expect(find.textContaining('第 2 / 4 页'), findsOneWidget);
    expect(find.text('暂不可读 · 来源账号未连接'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, '暂不可读'));
    await tester.pumpAndSettle();
    expect(find.text('来源账号未连接，此 Mac 暂无可读文件。'), findsOneWidget);
    expect(catalog.entries.single.series.id, series.id);
    expect(readerAttempts, 0);

    await tester.tap(find.widgetWithText(TextButton, '完成'));
    await tester.pumpAndSettle();
    registry.register(source);
    await tester.pumpAndSettle();
    expect(find.text('继续阅读'), findsOneWidget);
  });
}
