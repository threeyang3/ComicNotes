import 'dart:io';

import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/cloud_fixtures.dart';
import 'support/cloud_opds_fixture.dart';

const _account = 'account-1';
const _key = '995243db558b00d1443b5a53e22c1390234a83def4d00bbef8791e1b72cd3439';
final _time = DateTime.utc(2026, 1, 2, 3, 4, 5, 123, 456);
final _position = <String, Object>{
  'id': _key,
  'page': 1,
  'completed': false,
  'updated': _time.microsecondsSinceEpoch,
};

void main() {
  test('PSE progress binds only to the same retained page observation', () {
    final a = cloudTestLibrary(),
        b = cloudTestLibrary(),
        c = cloudTestLibrary();
    addOpdsEdition(a.catalog, pse: true, readAt: _time);
    addOpdsEdition(b.catalog, pse: true);
    addOpdsEdition(c.catalog, pse: true, version: 'new-observation');
    final rows = a.exportRows(_account);
    expect(rows, hasLength(1));
    expect(b.mergeRows(_account, rows), 1);
    expect(c.mergeRows(_account, rows), 0);
    addOpdsEdition(
      c.catalog,
      id: 'opds-signed-id',
      entryId: 'https://library.example/book?token=secret',
      readAt: _time,
    );
    expect(c.exportRows(_account), isEmpty);
  });

  test(
    'OPDS progress matches a verified edition without exposing metadata',
    () {
      final a = cloudTestLibrary(), b = cloudTestLibrary();
      addOpdsEdition(a.catalog, readAt: _time);
      addOpdsEdition(b.catalog, id: 'opds-peer', connectionId: 'peer');
      final wire = a.exportRows(_account);
      expect(
        wire.single.keys,
        unorderedEquals(['id', 'page', 'completed', 'updated']),
      );
      expect(wire.single['id'], matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(wire.single['id'], isNot(_key));
      expect(a.catalog.exportReadingProgress(), isEmpty);
      expect(b.mergeRows('different-account', wire), 0);
      expect(b.mergeRows(_account, wire), 1);
      expect(b.mergeRows(_account, wire), 0);
      expect(
        b.catalog.readDocumentProgress().single.progress.pageId,
        const PageId('opds-peer-page-1'),
      );
      expect(b.exportRows(_account), wire);
    },
  );

  test(
    'OPDS progress keeps private, changed and ambiguous editions isolated',
    () {
      final a = cloudTestLibrary(), b = cloudTestLibrary();
      final book = addOpdsEdition(a.catalog, readAt: _time);
      final wire = a.exportRows(_account);
      addOpdsEdition(b.catalog, id: 'opds-different', fingerprint: 'b' * 64);
      addOpdsEdition(
        b.catalog,
        id: 'opds-other-server',
        connectionId: 'second',
        origin: 'https://another.example/opds',
      );
      addOpdsEdition(
        b.catalog,
        id: 'opds-no-atom',
        entryId: 'temporary',
        stable: false,
        readAt: _time,
      );
      expect(b.exportRows(_account), isEmpty);
      expect(b.mergeRows(_account, wire), 0);
      final series = a.catalog.onlineCatalogs
          .promote(book.documentId, newSeriesTitle: 'Private')
          .series
          .id;
      a.privacy
        ..saveCredentials(
          pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
          recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
        )
        ..setHidden(series, true);
      expect(a.exportRows(_account), isEmpty);
      expect(
        a.mergeRows(_account, [
          {...wire.single, 'page': 3},
        ]),
        0,
      );
      a.privacy.setHidden(series, false);
      expect(a.exportRows(_account), wire);
      addOpdsEdition(a.catalog, id: 'opds-copy', version: 'v2');
      expect(a.exportRows(_account), isEmpty);
    },
  );

  test(
    'wire format contains only a scoped edition key and reading progress',
    () {
      final a = cloudTestLibrary(), b = cloudTestLibrary();
      addCloudBook(a, 'original', readAt: _time);
      addCloudBook(b, 'renamed');
      final rows = a.exportRows(_account);
      expect(rows, [_position]);
      expect(a.exportRows('account-2').single['id'], isNot(_key));
      expect(b.mergeRows('account-2', rows), 0);
      expect(b.mergeRows(_account, rows), 1);
      expect(b.mergeRows(_account, rows), 0);
      final read = b.catalog.readDocumentProgress().single.progress;
      expect(read.pageId, const PageId('renamed-page-1'));
      expect(read.updatedAt, _time);
      expect(b.exportRows(_account), rows);
    },
  );

  test('newer timestamp, completion and then page determine conflicts', () {
    final device = cloudTestLibrary();
    addCloudBook(device, 'edition', readAt: _time);
    int apply(Map<String, Object> patch) => device.mergeRows(_account, [
      {..._position, ...patch},
    ]);
    expect(apply({'page': 2}), 1);
    expect(apply({'page': 0, 'completed': true}), 1);
    expect(apply({'page': 3}), 0);
    expect(apply({'page': 1, 'updated': _time.microsecondsSinceEpoch + 1}), 1);
    expect(apply({'page': 3, 'completed': true}), 0);
    expect(device.exportRows(_account).single['page'], 1);
  });

  test(
    'ambiguous editions, sampled fingerprints and unmatched books are skipped',
    () {
      final device = cloudTestLibrary();
      addCloudBook(device, 'first', readAt: _time);
      addCloudBook(device, 'second');
      addCloudBook(
        device,
        'range',
        format: DocumentFormat.pdf,
        fingerprint: 'pdf-range-v1:${'b' * 64}',
        readAt: _time,
      );
      addCloudBook(device, 'different-page-count', pages: 3);
      expect(device.exportRows(_account), isEmpty);
      expect(device.mergeRows(_account, [_position]), 0);
      expect(device.catalog.readDocumentProgress(), hasLength(2));
    },
  );

  test('private series and aliases are excluded on send and receive', () {
    final device = cloudTestLibrary();
    addCloudBook(device, 'one', readAt: _time);
    addCloudBook(device, 'two', fingerprint: 'b' * 64, readAt: _time);
    device.privacy
      ..saveCredentials(
        pinVerifier: 'pbkdf2-sha256-v1:${'a' * 32}:${'b' * 64}',
        recoveryVerifier: 'pbkdf2-sha256-v1:${'c' * 32}:${'d' * 64}',
      )
      ..setHidden(const SeriesId('peer'), true)
      ..linkVerifiedSeries(const [(SeriesId('peer'), SeriesId('series-one'))]);
    expect(device.exportRows(_account).single['id'], isNot(_key));
    final incoming = {..._position, 'page': 2};
    expect(device.mergeRows(_account, [incoming]), 0);
    device.privacy.setHidden(const SeriesId('peer'), false);
    expect(device.mergeRows(_account, [incoming]), 1);
    addCloudBook(device, 'duplicate');
    device.privacy.setHidden(const SeriesId('series-duplicate'), true);
    expect(device.exportRows(_account).single['id'], isNot(_key));
  });

  test('unreadable privacy state blocks both directions', () async {
    final root = await Directory.systemTemp.createTemp(
      'manjian-cloud-privacy-',
    );
    addTearDown(() => root.delete(recursive: true));
    final file = File.fromUri(root.uri.resolve(PrivateLibraryStore.fileName));
    await file.writeAsString('{');
    final device = cloudTestLibrary(privacyFile: file);
    addCloudBook(device, 'one', readAt: _time);
    expect(() => device.exportRows(_account), throwsStateError);
    expect(() => device.mergeRows(_account, [_position]), throwsStateError);
  });

  test('a skewed local clock cannot block other uploads', () {
    final device = cloudTestLibrary();
    addCloudBook(device, 'ok', readAt: _time);
    addCloudBook(
      device,
      'ahead',
      fingerprint: 'c' * 64,
      readAt: DateTime.now().add(const Duration(days: 1)),
    );
    expect(device.exportRows(_account), [_position]);
  });

  test('malformed and duplicate rows leave the database untouched', () {
    final device = cloudTestLibrary();
    addCloudBook(device, 'first');
    addCloudBook(device, 'second', fingerprint: 'b' * 64);
    final sender = cloudTestLibrary();
    addCloudBook(sender, 'other', fingerprint: 'b' * 64, readAt: _time);
    final valid = sender.exportRows(_account).single;
    for (final patch in <Map<String, Object?>>[
      {'id': _key},
      {'id': null},
      {'id': 'x' * 64},
      {'page': 4},
      {'page': -1},
      {'page': 10000000},
      {'page': 1.2},
      {'updated': 0},
      {'updated': 9007199254740992},
      {'completed': 0},
      {'cover': '/private/cover.jpg'},
    ]) {
      expect(
        () => device.mergeRows(_account, [
          _position,
          {...valid, ...patch},
        ]),
        throwsFormatException,
      );
      expect(device.catalog.readDocumentProgress(), isEmpty);
    }
  });
}
