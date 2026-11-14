import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/sources/remote_preparation_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/acceptance_workspace.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('actual Slam Dunk PDFs and MangaTag files', (tester) async {
    final root = await acceptanceWorkspace();
    final input =
        jsonDecode(await File('${root.path}/input.json').readAsString()) as Map;
    final source = BaiduNetdiskStorageSource(
      credentials: StaticBaiduCredentialProvider(
        input['access_token'] as String,
      ),
      allowUpload: false,
    );
    final db = sqlite3.open('${root.path}/library.sqlite');
    final catalog = SqliteLibraryCatalog(db);
    final documents = SqliteDocumentStore(db);
    final registry = SourceRegistry([const LocalStorageSource(), source]);
    final binding = SourceBinding(registry, source);
    final token = CancellationController().token;
    const factory = LocalDocumentFactory();
    final opener = OpenDocumentUseCase(
      documents: documents,
      replicas: documents,
      pageMaps: catalog,
      sources: registry,
      factory: factory,
    );
    final importer = AddRemotePublication(
      catalog: catalog,
      inspector: factory,
      validateFirstPage: (bytes) async {
        expect(bytes, isNotEmpty);
      },
      onPreparedMetadata: (id, fp, info) {
        fillComicSourceMetadata(catalog, id, fp, info);
      },
    );
    final preparations = RemotePreparationController(
      catalog: catalog,
      registry: registry,
      importer: importer,
      openRaw: opener.execute,
      openRawCancellable: opener.execute,
      readMangaTagMetadata: opener.readMangaTagMetadata,
    )..setWindowHidden(true);
    addTearDown(() {
      preparations.dispose();
      source.dispose();
      catalog.close();
    });
    final items = await source.list(
      BaiduLocator.directory(input['directory'] as String),
    );
    SourceEntry volume(int n) => items.singleWhere(
      (item) =>
          item.name.contains('第${n.toString().padLeft(2, '0')}卷') &&
          item.name.endsWith('.pdf'),
    );
    final first = volume(1);
    final second = volume(2);
    final one = await importer.register(
      binding: binding,
      entry: first,
      title: first.name,
      newSeriesTitle: '灌篮高手',
      cancellation: token,
    );
    final id1 = one.entry.document.id;
    expect(one.entry.document.needsPreparation, true);
    await preparations.prepareForCover(id1);
    final imported = catalog.browseDocument(id1)!;
    expect(imported.publication.number, 1);
    expect(imported.publication.title, '第 1 卷 · 桜木君');
    expect(imported.document.pageCount, 196);
    expect(imported.edition, '大然台灣中文版 單行本掃描');
    expect(
      catalog.editorialContent(id1)?.metadata,
      containsPair(EditorialField.publisher, '大然文化'),
    );
    expect(
      catalog.editorialContent(id1)?.metadata,
      containsPair(EditorialField.language, 'zh-Hant-TW'),
    );

    final legacy = AddRemotePublication(
      catalog: catalog,
      inspector: factory,
      validateFirstPage: (_) async {},
    );
    final two = await legacy.execute(
      binding: binding,
      entry: second,
      title: second.name,
      seriesId: imported.series.id,
      cancellation: token,
    );
    final id2 = two.entry.document.id;
    final pub = two.entry.publication;
    catalog.savePublicationTitles({
      pub.id: (title: '手动卷名', expectedTitle: pub.title),
    }, useAsDisplayTitles: true);
    catalog.saveDocumentEdition(id2, '手动版别');
    catalog.saveEditorial(
      id2,
      EditorialContent(metadata: {EditorialField.publisher: null}),
      actor: 'test-editor',
      expectedRevision: catalog.editorialState(id2).revision,
    );
    final batch = await preparations.fillMangaTagMetadata([id1, id2]);
    expect(batch, (updated: 1, unchanged: 1, missing: 0, failed: 0));
    final checked = catalog.browseDocument(id2)!;
    expect(checked.publication.title, '手动卷名');
    expect(checked.publication.number, 2);
    expect(checked.edition, '手动版别');
    final fields = catalog.editorialContent(id2)!.metadata;
    expect(fields, containsPair(EditorialField.publisher, null));
    expect(fields, containsPair(EditorialField.originalLanguage, 'ja'));
    expect(await preparations.fillMangaTagMetadata([id1, id2]), (
      updated: 0,
      unchanged: 2,
      missing: 0,
      failed: 0,
    ));
    debugPrint(
      'Slam Dunk: remote auto-fill 1/1; batch 2/2; manual fields and repeat verified',
    );
  });
}
