import 'dart:io';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/sync/drive_conflict_dialog.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/nutstore_sync.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _book = '0572c130-6f41-473c-b3cc-443780e0c0b4';
const _local = '00000000-0000-4000-8000-000000000001';
const _other = '00000000-0000-4000-8000-000000000002';
const _date = '2026-01-01T00:00:00Z';
String _cover(String value) => value;

class _Library {
  final db = sqlite3.openInMemory();
  final root = Directory.systemTemp.createTempSync('drive-review-');
  late final catalog = SqliteLibraryCatalog(db);
  late final model =
      NutstoreSyncController(
          settings: File('${root.path}/sync.json'),
          notes: NotesSyncData(
            store: SqliteAnnotationStore(db),
            attachments: NoteAttachments(root.path),
          ),
          catalog: catalog,
          accounts: SqliteSourceAccountStore(db),
          registry: SourceRegistry(),
        )
        ..attachPrivateLibrary(privacy)
        ..target = NutstoreSyncTarget(
          const SourceId('test'),
          SourceLocator('webdav:/test/'),
          _local,
        );
  final privacy = PrivateLibraryStore();

  _Library({int otherOrder = 2}) {
    final organization = catalog.organization;
    addTearDown(() {
      model.dispose();
      privacy.dispose();
      catalog.close();
      root.deleteSync(recursive: true);
    });
    db.execute("""
      INSERT INTO series(id,title,created_at,updated_at) VALUES
        ('s1','青山','$_date','$_date'),('s2','山海','$_date','$_date');
      INSERT INTO publications(id,series_id,type,title,number,sort_order) VALUES
        ('pub-first','s1','volume','初遇',1,0),('pub-other','s2','volume','归途',3,2);
      INSERT INTO documents(id,format,title,original_filename,page_count,created_at,updated_at)
        VALUES ('$_book','cbz','初遇','/private/example/青山01.cbz',207,'$_date','$_date');
      INSERT INTO publication_documents VALUES ('pub-first','$_book',0);
      INSERT INTO document_editions VALUES ('$_book','普通版',0);
    """);
    organization.capture(_local, encodeCover: _cover);
    organization.merge(
      [
        OrganizationSnapshot.fromJson([
          for (final row in [
            ('documents', 'title', '第一卷'),
            ('document_editions', 'label', '典藏版'),
            ('document_editions', 'manual', 1),
            (
              'document_publications',
              'links',
              [
                ['pub-other', otherOrder],
              ],
            ),
          ])
            [
              [row.$1, _book, row.$2],
              [
                [
                  {_other: 1},
                  row.$3,
                  false,
                ],
              ],
            ],
        ]),
      ],
      encodeCover: _cover,
      decodeCover: _cover,
    );
    expect(model.organizationConflicts, hasLength(4));
  }

  Future<void> open(WidgetTester tester, {bool native = false}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => reviewDriveOrganizationConflicts(
                context,
                model,
                parentSettings: native,
              ),
              child: const Text('review'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('review'));
    await tester.pumpAndSettle();
  }
}

void main() {
  testWidgets(
    'native review groups by book, previews differences and commits only the chosen field',
    (tester) async {
      final library = _Library();
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('comicnotes/panel');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final panels = <List<Map>>[];
      final closeLabels = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'show') return null;
        closeLabels.add((call.arguments as Map)['closeLabel'] as String);
        final items = ((call.arguments as Map)['items'] as List).cast<Map>();
        panels.add(items);
        final cards = items.where((i) => i['type'] == 'review');
        if (panels.length == 1) {
          return cards.firstWhere((i) => i['label'] == '文件归属 · 关联卷册')['id'];
        }
        if (panels.length == 2) {
          return cards.singleWhere((i) => i['action'] == '采用此版本')['id'];
        }
        return null;
      });
      try {
        await library.open(tester, native: true);
        expect(panels, hasLength(3));
        expect(closeLabels, ['稍后处理', '返回', '稍后处理']);
        expect(panels[1].toString(), contains('按文件内容核对作品和卷号'));
        final list = panels.first;
        final summary = list.toString();
        expect(summary, isNot(contains(_book)));
        expect(summary, isNot(contains('pub-first')));
        expect(summary, isNot(contains('/private/')));
        expect(
          list.where((i) => i['label'] == '青山 · 第 1 卷 · 初遇'),
          hasLength(1),
        );
        for (final label in [
          '青山01.cbz',
          '207 页',
          '手动指定版别',
          '自动识别版别',
          '普通版',
          '典藏版',
          '当前使用',
          '山海 · 第 3 卷 · 归途',
        ]) {
          expect(summary, contains(label));
        }
        expect(list.where((i) => i['action'] == '对比…'), hasLength(4));
        final versions = panels[1].where((i) => i['type'] == 'review');
        expect(versions.first['current'], true);
        expect(versions.first['action'], '保留当前值');
        expect(versions.first['detail'], contains('初遇'));
        expect(versions.last['label'], '另一版本');
        expect(versions.last['detail'], contains('归途'));
        expect(
          library.db
              .select('SELECT publication_id FROM publication_documents')
              .single['publication_id'],
          'pub-other',
        );
        expect(library.model.organizationConflicts, hasLength(3));
      } finally {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );

  testWidgets(
    'narrow conflict screen previews the actual values and can be deferred',
    (tester) async {
      tester.view.physicalSize = const Size(365, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final library = _Library();
      await library.open(tester);
      expect(find.textContaining('青山01.cbz'), findsOneWidget);
      expect(find.textContaining('手动指定版别'), findsOneWidget);
      expect(find.textContaining(_book), findsNothing);
      await tester.tap(find.text('对比…').first);
      await tester.pumpAndSettle();
      expect(find.text('保留当前值'), findsOneWidget);
      expect(find.text('采用此版本'), findsOneWidget);
      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('稍后处理'));
      await tester.pumpAndSettle();
      expect(library.model.organizationConflicts, hasLength(4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'identical labels with different underlying links warn before choosing',
    (tester) async {
      final library = _Library(otherOrder: 0);
      library.db.execute("""
        UPDATE series SET title='青山',author='陈云';
        UPDATE publications SET title='初遇',number=1,release_date='2026-01-01';
      """);
      await library.open(tester);
      expect(find.textContaining('陈云'), findsWidgets);
      expect(find.textContaining('2026-01-01'), findsWidgets);
      final row = find
          .ancestor(of: find.text('文件归属 · 关联卷册'), matching: find.byType(Column))
          .first;
      final button = find.descendant(of: row, matching: find.text('对比…'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('显示的内容相同'), findsOneWidget);
      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('稍后处理'));
      await tester.pumpAndSettle();
      expect(library.model.organizationConflicts, hasLength(4));
    },
  );

  testWidgets(
    'a private alternative blocks previews for every field of its document',
    (tester) async {
      final library = _Library();
      library.privacy
        ..saveCredentials(
          pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
          recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
        )
        ..setHidden(const SeriesId('s2'), true);
      await library.open(tester);
      expect(find.textContaining('受保护'), findsOneWidget);
      expect(find.textContaining('山海'), findsNothing);
      expect(find.textContaining('青山'), findsNothing);
      expect(find.text('对比…'), findsNothing);
      await tester.tap(find.text('稍后处理'));
      await tester.pumpAndSettle();
      expect(library.model.organizationConflicts, hasLength(4));
    },
  );

  testWidgets('locking privacy closes an open sheet without changing records', (
    tester,
  ) async {
    final library = _Library();
    await library.open(tester);
    expect(find.textContaining('青山01.cbz'), findsOneWidget);
    library.privacy.saveCredentials(
      pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
      recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
    );
    library.privacy.setHidden(const SeriesId('s1'), true);
    await tester.pumpAndSettle();
    expect(find.textContaining('青山01.cbz'), findsNothing);
    expect(library.model.organizationConflicts, hasLength(4));
  });
}
