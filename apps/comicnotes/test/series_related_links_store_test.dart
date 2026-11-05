import 'dart:io';

import 'package:comicnotes/features/library/series_related_links_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

const _seriesId = SeriesId('original-series');
const _otherId = SeriesId('other-series');

void main() {
  test('accepts concrete HTTP(S) URLs and rejects other input', () {
    expect(
      parseSeriesWebUrl(
        'http://example.invalid:8080/books/3?a=1#chapter',
      )?.host,
      'example.invalid',
    );
    for (final input in [
      '',
      'example.invalid/book',
      'javascript:alert(1)',
      'file:///some/book.cbz',
      'manjian://series/abc',
      'https:///path-without-host',
      'https://user:secret@example.invalid',
      'https://@example.invalid',
      'https://example.invalid/book\nnext',
      r'https://example.invalid\book',
    ]) {
      expect(parseSeriesWebUrl(input), isNull, reason: input);
    }
  });

  test('keeps same-host links separate and in order after reopening', () {
    final directory = Directory.systemTemp.createTempSync('series-links-test-');
    final path = '${directory.path}/comicnotes.sqlite';
    var database = sqlite3.open(path);
    addTearDown(() {
      database.dispose();
      directory.deleteSync(recursive: true);
    });
    SqliteLibraryCatalog(database)
      ..add(_entry(_seriesId, 'first'))
      ..add(_entry(_otherId, 'other'));
    var store = SeriesRelatedLinksStore(database);
    const original = 'https://example.invalid/books/%2f?edition=TW%2fHK#part-2';
    final first = store.add(_seriesId, url: ' $original ', label: ' 台版 ');
    final second = store.add(
      _seriesId,
      url: 'https://example.invalid/books/3?edition=jp#part-1',
    );
    final other = store.add(_otherId, url: 'http://another.invalid/book');
    expect(store.linksFor(_seriesId).map((link) => link.id), [
      first.id,
      second.id,
    ]);
    expect(first.url, original);
    expect(first.label, '台版');
    expect(second.label, isNull);

    store.move(_seriesId, first.id, -1);
    store.move(_seriesId, first.id, 1);
    final edited = store.edit(
      _seriesId,
      second.id,
      url: 'http://example.invalid/books/3?edition=deluxe#part-1',
      label: '典藏版',
    );
    expect(edited.id, second.id);
    expect(
      () => store.edit(_seriesId, other.id, url: original),
      throwsStateError,
    );
    expect(
      () => store.edit(_seriesId, first.id, url: 'file:///fake'),
      throwsFormatException,
    );
    database.dispose();

    database = sqlite3.open(path);
    SqliteLibraryCatalog(database);
    store = SeriesRelatedLinksStore(database);
    final restored = store.linksFor(_seriesId);
    expect(restored.map((link) => link.id), [second.id, first.id]);
    expect(restored.map((link) => link.url), [edited.url, original]);
    expect(restored.map((link) => link.label), ['典藏版', '台版']);
    store.remove(_seriesId, first.id);
    expect(store.linksFor(_seriesId).single.id, second.id);
    expect(store.linksFor(_otherId).single.id, other.id);
  });

  test('series rename and file removal preserve series-owned links', () {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    final catalog = SqliteLibraryCatalog(database)
      ..add(_entry(_seriesId, 'removed'))
      ..add(_entry(_seriesId, 'kept'));
    final store = SeriesRelatedLinksStore(database);
    final link = store.add(_seriesId, url: 'https://example.invalid/book#v2');

    catalog.saveSeries(Series(id: _seriesId, title: '新系列名'));
    catalog.permanentlyDeleteLibraryDocument(const DocumentId('removed'));

    expect(catalog.entries.single.series.title, '新系列名');
    expect(catalog.entries.single.document.id, const DocumentId('kept'));
    expect(store.linksFor(_seriesId).single.id, link.id);
  });
}

LibraryEntry _entry(SeriesId id, String documentId) => LibraryEntry(
  series: Series(id: id, title: id.value),
  publication: Publication(
    id: PublicationId('$documentId-publication'),
    seriesId: id,
    title: '第 1 卷',
  ),
  document: Document(
    id: DocumentId(documentId),
    format: DocumentFormat.cbz,
    pageCount: 1,
  ),
);
