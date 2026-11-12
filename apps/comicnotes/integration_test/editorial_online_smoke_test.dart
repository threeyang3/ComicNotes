import 'dart:io';

import 'package:comicnotes/features/editorial/editorial_quick_access.dart';
import 'package:comicnotes/features/editorial/online_metadata_dialog.dart';
import 'package:comicnotes/features/editorial/online_metadata_match.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'support/acceptance_workspace.dart';

const _isbn = '9784091273895';
const _ndlUrl = 'https://ndlsearch.ndl.go.jp/books/R100000002-I027633823';
const _work = '擅长捉弄人的高木同学';
const _volumeTitle = 'からかい上手の高木さん ４';

/// Only the test actor is isolated. Search and publisher fetches are live.
class _AcceptanceEditorial extends NativeEditorial {
  @override
  Future<String> installationId({String namespace = ''}) async =>
      'editorial-online-acceptance';
}

Future<String> _digest(String path) async =>
    (await sha256.bind(File(path).openRead()).first).toString();

Future<void> _until(
  WidgetTester tester,
  bool Function() condition,
  String action,
) async {
  final deadline = DateTime.now().add(const Duration(seconds: 95));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out: $action');
    await tester.pump(const Duration(milliseconds: 120));
  }
  await tester.pumpAndSettle();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'live ISBN and publisher data save paper and ebook dates independently',
    (tester) async {
      final input = await acceptanceWorkspace();
      final source = p.join(input.path, '$_work 第04卷[日文].cbz');
      final workspace = await Directory.systemTemp.createTemp(
        'manjian-editorial-online-',
      );
      addTearDown(() => workspace.delete(recursive: true));
      await tester.binding.setSurfaceSize(const Size(1160, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final original = await _digest(source);
      final db = p.join(workspace.path, 'library.sqlite');
      final catalog = SqliteLibraryCatalog(sqlite3.open(db));
      late final LibraryEntry entry;
      try {
        entry = (await LocalComicImporter(
          catalog: catalog,
          directory: p.join(workspace.path, 'documents'),
        ).importFile(source)).entry;
        expect(entry.series.title, _work);
        expect(entry.publication.number, 4);
        expect(entry.edition, '日版');
        debugPrint(
          'ONLINE_IMPORT pages=${entry.document.pageCount} volume=4 edition=日版',
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: CNTheme.dark(),
            home: EditorialAccessScope(
              catalog: catalog,
              openDocument: (_) => throw StateError('Use the catalog snapshot'),
              native: _AcceptanceEditorial(),
              onChanged: () {},
              child: Scaffold(
                body: Center(
                  child: SeriesEditorialButton(seriesId: entry.series.id),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('卷册资料'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(ValueKey('metadata-volume-${entry.document.id.value}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('在线匹配本卷'));
        await tester.pumpAndSettle();
        final review = find.byType(OnlineMetadataReviewDialog);
        final query = find.descendant(
          of: review,
          matching: find.byType(TextField),
        );
        await tester.enterText(query, _isbn);
        final search = find
            .ancestor(
              of: find.text('检索'),
              matching: find.byWidgetPredicate(
                (widget) => widget is FilledButton,
              ),
            )
            .first;
        await tester.tap(find.text('检索'));
        await tester.pump();
        await _until(
          tester,
          () => tester.widget<FilledButton>(search).onPressed != null,
          'NDL results',
        );
        final candidate = find.byKey(
          const ValueKey((
            'online-candidate',
            OnlineMetadataSource.ndl,
            _ndlUrl,
          )),
        );
        expect(
          candidate,
          findsOneWidget,
          reason: tester
              .widgetList<Text>(
                find.descendant(of: review, matching: find.byType(Text)),
              )
              .map((text) => text.data)
              .whereType<String>()
              .join(' · '),
        );
        final tile = tester.widget<ListTile>(candidate);
        expect((tile.subtitle as Text).data, contains('匹配参考 100 · ISBN 一致'));
        await tester.tap(candidate);
        await tester.pump();
        await _until(
          tester,
          () => tester.widget<FilledButton>(search).onPressed != null,
          'publisher supplement',
        );
        expect(find.text('出版社补全 · 小学館'), findsOneWidget);
        final accept = find.textContaining(RegExp(r'采用 \d+ 项到草稿'));
        await tester.tap(accept);
        await tester.pumpAndSettle();
        expect(catalog.editorialContent(entry.document.id), isNull);
        await tester.tap(find.text('保存到书库'));
        await tester.pumpAndSettle();
        expect(review, findsNothing);
        expect(find.text('保存匹配的卷册资料'), findsNothing);
        expect(await _digest(entry.replica!.location), original);
        expect(await _digest(source), original);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        catalog.close();
      }
      final reopened = SqliteLibraryCatalog(sqlite3.open(db));
      try {
        final id = entry.document.id;
        final content = reopened.editorialContent(id)!;
        final updated = reopened.browseDocument(id)!;
        expect(updated.publication.title, _volumeTitle);
        expect(updated.publication.number, 4);
        expect(updated.edition, '日版');
        expect(content.metadata[EditorialField.japanesePublisher], '小学館');
        expect(content.metadata[EditorialField.japaneseIsbn], _isbn);
        expect(
          content.metadata[EditorialField.japaneseReleaseDate],
          '2016-10-12',
        );
        expect(
          content.metadata[EditorialField.japaneseEbookReleaseDate],
          '2016-11-11',
        );
        expect(content.metadata[EditorialField.releaseDate], isNull);
        expect(
          content.provenance[EditorialField.title],
          contains('shogakukan-comic.jp'),
        );
        debugPrint(
          'ONLINE_SAVED isbn=$_isbn title=$_volumeTitle paper=2016-10-12 ebook=2016-11-11',
        );
      } finally {
        reopened.close();
      }
    },
    skip: acceptanceWorkspacePath.isEmpty,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
