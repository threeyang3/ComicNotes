import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'schema_test_utils.dart';

const _seriesId = SeriesId('series');
const _publicationId = PublicationId('volume');
const _deviceA = '00000000-0000-4000-8000-000000000001';
const _deviceB = '00000000-0000-4000-8000-000000000002';
final _series = LibraryRemarkTarget.series(_seriesId);
final _volume = LibraryRemarkTarget.publication(_publicationId);

LibraryEntry _entry(String id) => LibraryEntry(
  series: Series(id: _seriesId, title: '系列', createdAt: DateTime.utc(2026)),
  publication: const Publication(
    id: _publicationId,
    seriesId: _seriesId,
    title: '第一卷',
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.cbz,
    pageCount: 1,
  ),
);

SqliteLibraryCatalog _database({bool seeded = true}) {
  final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
  addTearDown(catalog.close);
  if (seeded) catalog.add(_entry('book'));
  return catalog;
}

OrganizationSnapshot _capture(SqliteLibraryCatalog catalog, String device) =>
    catalog.remarkOrganization.capture(
      device == 'a' ? _deviceA : _deviceB,
      encodeCover: (value) => value,
    );

void _merge(
  SqliteLibraryCatalog catalog,
  Iterable<OrganizationSnapshot> incoming,
) {
  catalog.remarkOrganization.merge(
    incoming.map(
      (snapshot) => OrganizationSnapshot.fromJson(
        jsonDecode(jsonEncode(snapshot.toJson())),
        remarks: true,
      ),
    ),
    encodeCover: (value) => value,
    decodeCover: (value) => value,
  );
}

void main() {
  for (final memory in [true, false]) {
    test(
      '${memory ? 'memory' : 'SQLite'} remarks survive metadata edits and share volume identity',
      () {
        final LibraryCatalog catalog = memory
            ? MemoryLibraryCatalog()
            : _database(seeded: false);
        final remarks = catalog as LibraryRemarksStore;
        catalog.add(_entry('scan'));
        catalog.add(_entry('digital'));
        remarks.saveRemark(_series, '  待补完卷册  ');
        remarks.saveRemark(_volume, '这本书有缺漏');
        catalog.saveSeries(
          Series(id: _seriesId, title: '在线更新名称', description: '新简介'),
        );
        catalog.savePublicationTitle(_publicationId, '手动卷名');
        catalog.savePublicationCover(
          _publicationId,
          Uri.parse('comicnotes-document:scan'),
        );
        catalog.add(_entry('additional'));
        expect(remarks.remarkFor(_series), '待补完卷册');
        expect(remarks.remarkFor(_volume), '这本书有缺漏');
        for (final entry in catalog.entries) {
          expect(
            remarks.remarkFor(
              LibraryRemarkTarget.publication(entry.publication.id),
            ),
            '这本书有缺漏',
          );
        }
        expect(
          () => remarks.saveRemark(
            _volume,
            'stale replacement',
            expectedText: '',
          ),
          throwsStateError,
        );
        expect(remarks.remarkFor(_volume), '这本书有缺漏');
        remarks.saveRemark(_volume, '  ', expectedText: '这本书有缺漏');
        expect(remarks.remarkFor(_volume), isEmpty);
        expect(remarks.remarkFor(_series), '待补完卷册');
        expect(
          () => remarks.saveRemark(_volume, 'a' * 10001),
          throwsFormatException,
        );
        expect(
          () => remarks.saveRemark(_volume, 'bad\u0000text'),
          throwsFormatException,
        );
        expect(
          () => remarks.saveRemark(
            LibraryRemarkTarget.publication(const PublicationId('missing')),
            'missing',
          ),
          throwsStateError,
        );
      },
    );
  }

  test('v29 migration preserves data and remarks persist across restart', () {
    final directory = Directory.systemTemp.createTempSync('manjian-remarks-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final path = '${directory.path}/library.sqlite';
    final db = sqlite3.open(path);
    final original = SqliteLibraryCatalog(db)..add(_entry('book'));
    db.execute(
      'DROP TABLE library_remarks_sync; DROP TABLE publication_remarks; DROP TABLE series_remarks;',
    );
    dropCompanionSchema(db);
    db.userVersion = 29;
    migrateComicNotesDatabase(db);
    original.saveRemark(_series, '系列说明');
    original.saveRemark(_volume, '卷册说明');
    original.close();
    final reopened = SqliteLibraryCatalog(sqlite3.open(path));
    addTearDown(reopened.close);
    expect(reopened.entries.single.publication.title, '第一卷');
    expect(reopened.remarkFor(_series), '系列说明');
    expect(reopened.remarkFor(_volume), '卷册说明');
  });

  test(
    'remark synchronization retains concurrent versions and explicit clearing rejects stale text',
    () {
      final a = _database(), b = _database();
      a.saveRemark(_volume, '原始缺页记录');
      final baseline = _capture(a, 'a');
      _merge(b, [baseline]);
      a.saveRemark(_volume, 'Mac 修改');
      b.saveRemark(_volume, 'iPad 修改');
      final first = _capture(a, 'a'), second = _capture(b, 'b');
      _merge(a, [second]);
      _merge(b, [first]);
      expect(
        a.remarkOrganization.conflicts.single.values,
        unorderedEquals(['Mac 修改', 'iPad 修改']),
      );
      expect(
        b.remarkOrganization.conflicts.single.values,
        unorderedEquals(['Mac 修改', 'iPad 修改']),
      );
      expect(a.remarkFor(_volume), b.remarkFor(_volume));
      a.saveRemark(_volume, '');
      final cleared = _capture(a, 'a');
      _merge(b, [cleared, baseline, first]);
      expect(b.remarkFor(_volume), isEmpty);
      expect(b.remarkOrganization.conflicts, isEmpty);
      _merge(a, [second]);
      expect(a.remarkFor(_volume), isEmpty);
      expect(a.remarkOrganization.conflicts, isEmpty);
    },
  );

  test(
    'remarks wait for a missing target without changing the V2 organization wire format',
    () {
      final a = _database(), b = _database(seeded: false);
      a.saveRemark(_series, '待补卷');
      a.saveRemark(_volume, '缺第 5 页');
      final snapshot = _capture(a, 'a');
      _merge(b, [snapshot]);
      expect(b.remarkFor(_volume), isEmpty);
      b.add(_entry('book'));
      _merge(b, const []);
      expect(b.remarkFor(_volume), '缺第 5 页');
      expect(b.remarkFor(_series), '待补卷');
      final ordinary = a.organization
          .capture(_deviceA, encodeCover: (value) => value)
          .toJson();
      expect(jsonEncode(ordinary), isNot(contains('remarks')));
      expect(() => OrganizationSnapshot.fromJson(ordinary), returnsNormally);
      expect(
        () => OrganizationSnapshot.fromJson(snapshot.toJson()),
        throwsFormatException,
      );
    },
  );

  test('remark identities follow verified catalog remapping', () {
    final a = _database(), b = _database(seeded: false);
    a.saveRemark(_series, '系列备注');
    a.saveRemark(_volume, '卷册备注');
    const movedSeries = SeriesId('mapped-series');
    const movedPublication = PublicationId('mapped-volume');
    b.add(
      LibraryEntry(
        series: Series(id: movedSeries, title: '同名不同作品'),
        publication: const Publication(
          id: movedPublication,
          seriesId: movedSeries,
          title: '第一卷',
        ),
        document: Document(
          id: const DocumentId('mapped-book'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    _merge(b, [
      _capture(a, 'a').remapCatalogIdentities(
        series: {_seriesId.value: movedSeries.value},
        publications: {_publicationId.value: movedPublication.value},
      ),
    ]);
    expect(b.remarkFor(LibraryRemarkTarget.series(movedSeries)), '系列备注');
    expect(
      b.remarkFor(LibraryRemarkTarget.publication(movedPublication)),
      '卷册备注',
    );
    expect(b.remarkFor(_series), isEmpty);
  });
}
