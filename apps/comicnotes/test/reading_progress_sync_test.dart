import 'package:comicnotes/features/settings/sync_settings_status.dart';
import 'package:comicnotes/features/sync/reading_progress_sync.dart';
import 'package:comicnotes/features/sync/reading_progress_sync_panel.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

final _signature = List.filled(64, 'a').join();

// Frozen progress-only snapshot from the version 1 wire format.
const _legacyProgress = '''
{
  "version": 1,
  "progress": [
    ["cbz", "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
     4, 2, false, "2026-01-02T00:00:00.000Z"]
  ]
}
''';

void main() {
  test('preserves iCloud success history when a read is incomplete', () async {
    final files = <String, String>{};
    final mac = _mac('a', files);
    expect(readingSyncSettingsStatus(mac.controller).label, '未启用');
    mac.transport.ownPending = true;
    await mac.controller.chooseFolder();
    expect(readingSyncSettingsStatus(mac.controller).text, '等待 iCloud');
    expect(mac.transport.savedSuccess, isNull);

    mac.transport.ownPending = false;
    await mac.controller.syncNow();
    final saved = mac.transport.savedSuccess!;
    final complete = readingSyncSettingsStatus(mac.controller);
    expect(complete.label, '已启用');
    expect(complete.text, '已就绪');
    expect(complete.details.last, matches(r'^上次成功：\d{4}-\d\d-\d\d \d\d:\d\d$'));

    files['broken-peer'] = '{';
    await mac.controller.syncNow();
    expect(readingSyncSettingsStatus(mac.controller).text, '同步需查看');
    expect(mac.transport.savedSuccess, saved);
    expect(mac.controller.lastSuccessfulSyncAt, saved);
    mac.controller.setPollingPaused(true);

    final restarted = _mac('a', files, folder: mac.transport);
    restarted.controller.setNutstoreActive(true);
    await restarted.controller.restore();
    final migration = readingSyncSettingsStatus(restarted.controller);
    expect(migration.label, '仅迁移');
    expect(migration.text, '仅手动读取');
    expect(migration.details.last, complete.details.last);
    expect(restarted.controller.lastSuccessfulSyncAt, saved);

    mac.transport.ownPending = true;
    await restarted.controller.chooseFolder();
    expect(restarted.controller.lastSuccessfulSyncAt, isNull);
    expect(mac.transport.savedSuccess, isNull);
  });

  testWidgets(
    'pauses only periodic iCloud sync and respects Nutstore priority',
    (tester) async {
      final mac = _mac('a', {});
      final book = _book(mac.catalog, 'a-volume');
      final controller = mac.controller;
      final transport = mac.transport;
      const interval = Duration(seconds: 45);

      controller.setPollingPaused(true);
      transport.configured = true;
      await controller.restore();
      expect(transport.reads, 1);
      await tester.pump(interval);
      expect(transport.reads, 1);

      await controller.syncNow();
      expect(transport.reads, 2);
      _read(mac.catalog, book, page: 1, day: 1);
      await tester.pump(const Duration(seconds: 3));
      expect(transport.reads, 3);

      controller.setPollingPaused(false);
      await tester.pump(interval);
      expect(transport.reads, 4);
      controller.setPollingPaused(true);
      await tester.pump(interval);
      expect(transport.reads, 4);

      controller.setNutstoreActive(true);
      controller.setPollingPaused(false);
      await tester.pump(interval);
      expect(transport.reads, 4);
      controller.setNutstoreActive(false);
      await tester.pump(interval);
      expect(transport.reads, 5);
      await controller.disable();
    },
  );

  testWidgets('iCloud panel makes library and path sync optional', (
    tester,
  ) async {
    final mac = _mac('a', {});
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showReadingProgressSyncPanel(context, mac.controller),
            child: const Text('打开同步设置'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开同步设置'));
    await tester.pumpAndSettle();
    expect(find.text('尚未启用'), findsOneWidget);
    final toggle = find.byWidgetPredicate((widget) => widget is SwitchListTile);
    expect(tester.widget<SwitchListTile>(toggle).onChanged, isNull);
    await tester.tap(find.text('选择 iCloud Drive 文件夹…'));
    await tester.pumpAndSettle();
    expect(find.text('同步文件夹：漫笺阅读进度'), findsOneWidget);
    expect(find.text('立即同步'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(find.textContaining('用户名和目录名'), findsOneWidget);
    await tester.tap(find.text('同步书库记录和来源路径'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    expect(mac.transport.libraryEnabled, isTrue);
    await tester.tap(find.text('同步书库记录和来源路径'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    expect(mac.transport.libraryEnabled, isFalse);
    expect(find.text('立即同步'), findsOneWidget);
    await tester.tap(find.text('停用同步'));
    await tester.pumpAndSettle();
    expect(find.text('尚未启用'), findsOneWidget);
    expect(mac.transport.configured, isFalse);
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
  });
  test(
    'merges matching editions across Macs without replacing newer progress',
    () async {
      final files = <String, String>{};
      final a = _mac('a', files);
      final b = _mac('b', files);
      final aBook = _book(a.catalog, 'a-volume');
      final bBook = _book(b.catalog, 'b-volume');
      final otherBook = _book(
        b.catalog,
        'similar-title',
        fingerprint: 'b' * 64,
      );

      _read(a.catalog, aBook, page: 1, day: 1);
      await a.controller.chooseFolder();
      expect(files.keys, ['a']);

      _read(b.catalog, bBook, page: 3, day: 2);
      await b.controller.chooseFolder();
      expect(_progress(b.catalog, bBook)?.pageIndex, 3);
      expect(b.controller.revision, 0);
      await a.controller.syncNow();
      expect(_progress(a.catalog, aBook)?.pageIndex, 3);
      expect(
        _progress(a.catalog, aBook)?.pageId,
        const PageId('a-volume-page-3'),
      );
      expect(_progress(a.catalog, aBook)?.completed, isTrue);
      expect(_progress(a.catalog, aBook)?.updatedAt, DateTime.utc(2026, 1, 2));
      expect(a.controller.revision, 1);
      expect(_progress(b.catalog, otherBook), isNull);
      expect(files.values.join(), isNot(contains('a-volume')));

      a.transport.offline = true;
      _read(a.catalog, aBook, page: 0, day: 3);
      await a.controller.syncNow();
      expect(_progress(a.catalog, aBook)?.pageIndex, 0);
      expect(a.controller.error, '离线');
      a.transport.offline = false;
      await a.controller.syncNow();
      await b.controller.syncNow();
      expect(_progress(b.catalog, bBook)?.pageIndex, 0);
      expect(_progress(b.catalog, bBook)?.completed, isFalse);
      expect(b.controller.error, isNull);

      final prior = files['a'];
      await a.controller.disable();
      _read(a.catalog, aBook, page: 2, day: 4);
      await a.controller.syncNow();
      expect(a.controller.folderName, isNull);
      expect(files['a'], prior);
      expect(_progress(a.catalog, aBook)?.pageIndex, 2);
    },
  );

  test(
    'reads legacy iCloud progress without writing in migration mode',
    () async {
      final files = <String, String>{};
      final a = _mac('a', files);
      final b = _mac('b', files);
      final aBook = _book(a.catalog, 'a-volume');
      final bBook = _book(b.catalog, 'b-volume');
      _read(a.catalog, aBook, page: 1, day: 1);
      await a.controller.chooseFolder();
      final legacySnapshot = files['a'];
      expect(legacySnapshot, isNotNull);

      a.controller.setNutstoreActive(true);
      _read(b.catalog, bBook, page: 2, day: 2);
      await b.controller.chooseFolder();
      await a.controller.syncNow();
      expect(_progress(a.catalog, aBook)?.pageIndex, 2);

      _read(a.catalog, aBook, page: 3, day: 3);
      await a.controller.syncNow();
      expect(_progress(a.catalog, aBook)?.pageIndex, 3);
      expect(files['a'], legacySnapshot);
    },
  );

  test('converges when two devices update progress at the same time', () async {
    final files = <String, String>{};
    final a = _mac('a', files);
    final b = _mac('b', files);
    final aBook = _book(a.catalog, 'a-volume');
    final bBook = _book(b.catalog, 'b-volume');

    _read(a.catalog, aBook, page: 1, day: 1);
    _read(b.catalog, bBook, page: 2, day: 1);
    await a.controller.chooseFolder();
    await b.controller.chooseFolder();
    await a.controller.syncNow();

    expect(
      _progress(a.catalog, aBook)?.pageId,
      const PageId('a-volume-page-2'),
    );
    expect(
      _progress(b.catalog, bBook)?.pageId,
      const PageId('b-volume-page-2'),
    );
    expect(files['a'], files['b']);
    expect(a.controller.error, isNull);
    expect(b.controller.error, isNull);
  });

  test('reads a frozen progress-only snapshot in migration mode', () async {
    final files = {'a': _legacyProgress};
    final mac = _mac('a', files);
    final book = _book(mac.catalog, 'a-volume');
    _read(mac.catalog, book, page: 1, day: 1);
    mac.transport.configured = true;
    mac.controller.setNutstoreActive(true);

    await mac.controller.restore();
    expect(_progress(mac.catalog, book)?.pageIndex, 1);
    await mac.controller.syncNow();
    expect(_progress(mac.catalog, book)?.pageIndex, 2);
    expect(_progress(mac.catalog, book)?.completed, isFalse);
    expect(_progress(mac.catalog, book)?.updatedAt, DateTime.utc(2026, 1, 2));
    expect(files['a'], _legacyProgress);
  });

  test('rejects malformed progress even alongside a valid row', () async {
    final malformed = {
      'invalid calendar date': _legacyProgress.replaceFirst(
        '2026-01-02',
        '2026-02-31',
      ),
      'conflicting progress for one edition': _legacyProgress.replaceFirst(
        'false, "2026-01-02T00:00:00.000Z"]',
        'false, "2026-01-02T00:00:00.000Z"],'
            '["cbz","$_signature",4,3,true,"2026-01-03T00:00:00.000Z"]',
      ),
      'row missing fields': _legacyProgress.replaceFirst(
        'false, "2026-01-02T00:00:00.000Z"]',
        'false, "2026-01-02T00:00:00.000Z"], ["cbz"]',
      ),
      'fractional version': _legacyProgress.replaceFirst(
        '"version": 1',
        '"version": 1.0',
      ),
    };
    final files = <String, String>{};
    final mac = _mac('a', files);
    final book = _book(mac.catalog, 'a-volume');
    await mac.controller.chooseFolder();

    for (final case_ in malformed.entries) {
      expect(
        () => decodeReadingSyncSnapshot(case_.value),
        throwsFormatException,
        reason: case_.key,
      );
      files['peer'] = case_.value;
      await mac.controller.syncNow();
      expect(mac.controller.error, contains('已跳过'), reason: case_.key);
      expect(_progress(mac.catalog, book), isNull, reason: case_.key);
      expect(files['a'], isNull, reason: case_.key);
    }

    files['peer'] = _legacyProgress;
    await mac.controller.syncNow();
    expect(_progress(mac.catalog, book)?.pageIndex, 2);
    expect(mac.controller.error, isNull);
  });

  test(
    'waits for own placeholder and skips corrupt peer or ambiguous editions',
    () async {
      final files = <String, String>{};
      final a = _mac('a', files);
      final b = _mac('b', files);
      final aBook = _book(a.catalog, 'a-volume');
      final bBook = _book(b.catalog, 'b-volume');
      final duplicate = _book(b.catalog, 'duplicate');
      final pdf = _book(
        a.catalog,
        'sampled-pdf',
        format: DocumentFormat.pdf,
        fingerprint: 'pdf-range-v1:${'f' * 64}',
      );
      _read(a.catalog, aBook, page: 1, day: 1);
      _read(a.catalog, pdf, page: 2, day: 1);
      a.transport.ownPending = true;
      await a.controller.chooseFolder();
      expect(a.controller.waitingForICloud, isTrue);
      expect(files, isEmpty);
      a.transport.ownPending = false;
      await a.controller.syncNow();
      expect(files['a'], isNot(contains('pdf')));

      files['broken-peer'] = '{';
      b.transport.configured = true;
      await b.controller.restore();
      expect(b.controller.error, contains('已跳过'));
      expect(_progress(b.catalog, bBook), isNull);
      expect(_progress(b.catalog, duplicate), isNull);
      expect(files['b'], isNull);
    },
  );
}

({
  SqliteLibraryCatalog catalog,
  _FakeFolder transport,
  ReadingProgressSyncController controller,
})
_mac(String id, Map<String, String> files, {_FakeFolder? folder}) {
  final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
  final transport = folder ?? _FakeFolder(id, files);
  final controller = ReadingProgressSyncController(
    catalog: catalog,
    transport: transport,
  );
  addTearDown(() {
    controller.dispose();
    catalog.close();
  });
  return (catalog: catalog, transport: transport, controller: controller);
}

DocumentId _book(
  SqliteLibraryCatalog catalog,
  String name, {
  String? fingerprint,
  DocumentFormat format = DocumentFormat.cbz,
}) {
  final id = DocumentId(name);
  final series = Series(id: SeriesId('$name-series'), title: '同一部作品');
  catalog.add(
    LibraryEntry(
      series: series,
      publication: Publication(
        id: PublicationId('$name-publication'),
        seriesId: series.id,
        title: '第一册',
      ),
      document: Document(
        id: id,
        format: format,
        pageCount: 4,
        fingerprint: fingerprint ?? _signature,
        pages: [
          for (var index = 0; index < 4; index++)
            DocumentPage(
              id: PageId('$name-page-$index'),
              pageIndex: index,
              sourceName: '$index.jpg',
              locator: SourcePageLocator(
                entryName: '$index.jpg',
                entryOccurrence: 0,
                archiveOrder: index,
                uncompressedSize: 42,
                crc32: index,
              ),
            ),
        ],
      ),
    ),
  );
  return id;
}

void _read(
  SqliteLibraryCatalog catalog,
  DocumentId id, {
  required int page,
  required int day,
}) {
  catalog.updateProgress(
    DocumentProgress(
      documentId: id,
      pageIndex: page,
      pageId: PageId('${id.value}-page-$page'),
      updatedAt: DateTime.utc(2026, 1, day),
      completed: page == 3,
    ),
  );
}

DocumentProgress? _progress(SqliteLibraryCatalog catalog, DocumentId id) =>
    catalog.entries.singleWhere((entry) => entry.document.id == id).progress;

class _FakeFolder
    implements
        ReadingProgressSyncTransport,
        LibrarySyncPreferences,
        ReadingSyncHistoryPreferences {
  _FakeFolder(this.device, this.files);
  final String device;
  final Map<String, String> files;
  bool configured = false;
  bool libraryEnabled = false;
  bool offline = false;
  bool ownPending = false;
  DateTime? savedSuccess;
  int reads = 0;

  @override
  bool get supported => true;

  @override
  Future<String?> folderName() async => configured ? '漫笺阅读进度' : null;

  @override
  Future<String?> chooseFolder() async {
    configured = true;
    libraryEnabled = false;
    savedSuccess = null;
    return folderName();
  }

  @override
  Future<void> disable() async {
    configured = false;
    libraryEnabled = false;
    savedSuccess = null;
  }

  @override
  Future<bool> readLibrarySyncEnabled() async => libraryEnabled;

  @override
  Future<void> writeLibrarySyncEnabled(bool enabled) async {
    libraryEnabled = enabled;
  }

  @override
  Future<DateTime?> readLastSuccessfulSyncAt() async => savedSuccess;

  @override
  Future<void> writeLastSuccessfulSyncAt(DateTime value) async {
    savedSuccess = value;
  }

  @override
  Future<ProgressSyncSnapshots> readSnapshots() async {
    reads++;
    if (offline) throw PlatformException(code: 'offline', message: '离线');
    return ProgressSyncSnapshots(
      ownSnapshot: ownPending ? null : files[device],
      pending: ownPending,
      ownPending: ownPending,
      peers: [
        for (final entry in files.entries)
          if (entry.key != device) entry.value,
      ],
    );
  }

  @override
  Future<void> writeSnapshot(String snapshot) async => files[device] = snapshot;
}
