import 'dart:async';

import 'package:comicnotes/features/discovery/comic_discovery.dart';
import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'a refresh cannot bind another provider with the same numeric ID',
    () async {
      final harness = _Harness();
      addTearDown(harness.close);
      harness.add('a', 'Alpha');
      harness.store.applyMetadata('a', {
        'provider': 'ja_wikipedia',
        'id': 42,
        'name': 'Alpha',
      });
      // The fixture resolves every numeric subject to a Bangumi record.
      expect(await harness.model.refreshMetadata('a'), isFalse);
      expect(harness.store.metadata('a')?['provider'], 'ja_wikipedia');
      expect(harness.metadata.artworks, isEmpty);
    },
  );

  testWidgets(
    'changing language rejects a pending cover and separates candidate caches',
    (tester) async {
      final harness = _Harness();
      addTearDown(harness.close);
      addTearDown(() => AppLocale.current = AppLanguage.zh);
      final job = harness.model.matchOnFirstImport(harness.add('a', 'Alpha'));
      harness.metadata.finishSearch(0);
      await tester.pump();
      expect(harness.model.initialMatchCandidates('a', 'Alpha')!.single.id, 1);
      AppLocale.current = AppLanguage.ja;
      expect(harness.model.initialMatchCandidates('a', 'Alpha'), isNull);
      harness.metadata.finishArtwork(0);
      await tester.pump();
      expect(harness.store.metadata('a'), isNull);
      expect(harness.metadata.searches, hasLength(2));
      harness.metadata.searches.last.completed.complete([
        SeriesMetadata({'provider': 'ja_wikipedia', 'id': 2, 'name': 'Alpha'}),
      ]);
      await tester.pump();
      harness.metadata.finishArtwork(1);
      await tester.pump();
      await job;
      expect(harness.model.initialMatchCandidates('a', 'Alpha')!.single.id, 2);
      expect(harness.store.metadata('a')?['provider'], 'ja_wikipedia');
      AppLocale.current = AppLanguage.zh;
      expect(harness.model.initialMatchCandidates('a', 'Alpha')!.single.id, 1);
      expect(harness.store.metadata('a')?['provider'], 'ja_wikipedia');
    },
  );

  testWidgets('partial results cannot establish a unique automatic match', (
    tester,
  ) async {
    final harness = _Harness();
    addTearDown(harness.close);
    final job = harness.model.matchOnFirstImport(harness.add('a', 'Alpha'));
    harness.metadata.searches.single.completed.complete(
      PartialMetadataResults([_metadata(1, 'Alpha')]),
    );
    await tester.pump();
    await job;
    expect(harness.model.initialMatchCandidates('a', 'Alpha'), isNull);
    expect(harness.metadata.artworks, isEmpty);
    expect(harness.store.metadata('a'), isNull);
  });

  testWidgets(
    'automatic matches serialize search and cover downloads and coalesce a series',
    (tester) async {
      final harness = _Harness();
      addTearDown(harness.close);
      final a = harness.add('a', 'Alpha');
      final b = harness.add('b', 'Beta');
      final c = harness.add('c', 'Gamma');
      final first = harness.model.matchOnFirstImport(a);
      final duplicate = harness.model.matchOnFirstImport(a);
      final second = harness.model.matchOnFirstImport(b);
      final third = harness.model.matchOnFirstImport(c);
      expect(identical(first, duplicate), isTrue);
      expect(harness.metadata.searches.map((request) => request.query), [
        'Alpha',
      ]);
      for (var index = 0; index < 3; index++) {
        harness.metadata.finishSearch(index);
        await tester.pump();
        expect(harness.metadata.artworks, hasLength(index + 1));
        expect(harness.metadata.searches, hasLength(index + 1));
        harness.metadata.finishArtwork(index);
        await tester.pump();
      }
      await Future.wait([first, duplicate, second, third]);
      expect(harness.metadata.maximumActive, 1);
      expect(harness.metadata.searches.map((request) => request.query), [
        'Alpha',
        'Beta',
        'Gamma',
      ]);
      expect(harness.store.metadata('a')?['id'], 1);
      expect(harness.store.metadata('b')?['id'], 2);
      expect(harness.store.metadata('c')?['id'], 3);
    },
  );

  testWidgets(
    'reading pauses new searches and the cover stage until reading ends',
    (tester) async {
      final harness = _Harness()..reading = true;
      addTearDown(harness.close);
      final first = harness.model.matchOnFirstImport(harness.add('a', 'Alpha'));
      final second = harness.model.matchOnFirstImport(harness.add('b', 'Beta'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(harness.metadata.searches, isEmpty);
      harness.reading = false;
      await tester.pump(const Duration(milliseconds: 250));
      expect(harness.metadata.searches, hasLength(1));
      harness.reading = true;
      harness.metadata.finishSearch(0);
      await tester.pump();
      expect(harness.metadata.artworks, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(harness.metadata.artworks, isEmpty);
      harness.reading = false;
      await tester.pump(const Duration(milliseconds: 250));
      expect(harness.metadata.artworks, hasLength(1));
      harness.reading = true;
      harness.metadata.finishArtwork(0);
      await tester.pump();
      await first;
      expect(harness.store.metadata('a')?['id'], 1);
      expect(harness.metadata.searches, hasLength(1));
      harness.reading = false;
      await tester.pump(const Duration(milliseconds: 250));
      expect(harness.metadata.searches, hasLength(2));
      harness.stop();
      await second;
      harness.metadata.finishSearch(1);
      await tester.pump();
      expect(harness.metadata.artworks, hasLength(1));
    },
  );

  testWidgets(
    'manual binding and removal invalidate queued and stale automatic results',
    (tester) async {
      final harness = _Harness();
      addTearDown(harness.close);
      final first = harness.model.matchOnFirstImport(harness.add('a', 'Alpha'));
      final queued = harness.model.matchOnFirstImport(harness.add('b', 'Beta'));
      final manualB = harness.model.bindMetadata(
        'b',
        _metadata(901, 'Manual Beta'),
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(harness.metadata.artworks.single.value.id, 901);
      harness.metadata.finishArtwork(0);
      await tester.pump();
      await manualB;
      await queued;
      expect(harness.store.metadata('b')?['id'], 901);
      harness.metadata.finishSearch(0);
      await tester.pump();
      expect(harness.metadata.artworks[1].value.id, 1);
      final manualA = harness.model.bindMetadata(
        'a',
        _metadata(902, 'Manual Alpha'),
      );
      await tester.pump(const Duration(milliseconds: 1));
      expect(harness.metadata.artworks[2].value.id, 902);
      harness.metadata.finishArtwork(2);
      await tester.pump();
      await manualA;
      expect(harness.store.metadata('a')?['id'], 902);
      harness.model.removeMetadata('a');
      harness.metadata.finishArtwork(1);
      await tester.pump();
      await first;
      expect(harness.store.metadata('a'), isNull);
      expect(harness.metadata.searches, hasLength(1));
    },
  );

  testWidgets(
    'dispose releases callers and prevents pending results from writing',
    (tester) async {
      final harness = _Harness();
      addTearDown(harness.close);
      final first = harness.model.matchOnFirstImport(harness.add('a', 'Alpha'));
      final queued = harness.model.matchOnFirstImport(harness.add('b', 'Beta'));
      harness.stop();
      await Future.wait([first, queued]);
      harness.metadata.finishSearch(0);
      await tester.pump();
      expect(harness.metadata.artworks, isEmpty);
      expect(harness.model.initialMatchCandidates('a', 'Alpha'), isNull);
      expect(harness.store.metadata('a'), isNull);
      expect(harness.metadata.searches, hasLength(1));
    },
  );

  testWidgets(
    'failure and a renamed series do not block the remaining import queue',
    (tester) async {
      final harness = _Harness();
      addTearDown(harness.close);
      final a = harness.add('a', 'Alpha');
      final b = harness.add('b', 'Beta');
      final c = harness.add('c', 'Gamma');
      final jobs = [
        for (final series in [a, b, c])
          harness.model.matchOnFirstImport(series),
      ];
      harness.metadata.searches[0].completed.completeError(
        StateError('offline'),
      );
      await tester.pump();
      expect(harness.metadata.searches[1].query, 'Beta');
      harness.catalog.saveSeries(
        Series(id: b.id, title: '人工更名', createdAt: b.createdAt),
      );
      harness.metadata.finishSearch(1);
      await tester.pump();
      expect(harness.metadata.artworks, isEmpty);
      expect(harness.metadata.searches[2].query, 'Gamma');
      harness.metadata.finishSearch(2);
      await tester.pump();
      harness.metadata.finishArtwork(0);
      await tester.pump();
      await Future.wait(jobs);
      expect(harness.store.metadata('a'), isNull);
      expect(harness.store.metadata('b'), isNull);
      expect(harness.store.metadata('c')?['id'], 3);
      expect(harness.catalog.findSeries(b.id)?.title, '人工更名');
      expect(harness.metadata.maximumActive, 1);
    },
  );

  testWidgets('disposing a reading-paused queue cancels its resume timer', (
    tester,
  ) async {
    final harness = _Harness()..reading = true;
    addTearDown(harness.close);
    final job = harness.model.matchOnFirstImport(harness.add('a', 'Alpha'));
    harness.stop();
    await job;
    harness.reading = false;
    await tester.pump(const Duration(seconds: 1));
    expect(harness.metadata.searches, isEmpty);
  });
}

SeriesMetadata _metadata(int id, String title) => SeriesMetadata({
  'id': id,
  'name': title,
  'name_cn': title,
  'summary': 'Summary $id',
});

class _Harness {
  _Harness() {
    catalog = SqliteLibraryCatalog(database);
    store = DiscoveryStore(database);
    model = ComicDiscovery(
      store: store,
      registry: SourceRegistry([]),
      catalog: catalog,
      importer: AddRemotePublication(
        catalog: catalog,
        validateFirstPage: (_) async {},
      ),
      metadata: metadata,
      isReading: () => reading,
    );
  }
  final database = sqlite3.openInMemory();
  final metadata = _ControlledMetadata();
  late final SqliteLibraryCatalog catalog;
  late final DiscoveryStore store;
  late final ComicDiscovery model;
  bool reading = false, stopped = false;
  Series add(String id, String title) {
    final series = Series(id: SeriesId(id), title: title);
    catalog.add(
      LibraryEntry(
        series: series,
        publication: Publication(
          id: PublicationId('volume-$id'),
          seriesId: series.id,
          title: 'Volume',
        ),
        document: Document(
          id: DocumentId('document-$id'),
          format: DocumentFormat.cbz,
          pageCount: 1,
        ),
      ),
    );
    return series;
  }

  void stop() {
    if (stopped) return;
    stopped = true;
    model.dispose();
  }

  void close() {
    stop();
    catalog.close();
  }
}

class _Search {
  _Search(this.query);
  final String query;
  final completed = Completer<List<SeriesMetadata>>();
}

class _Artwork {
  _Artwork(this.value);
  final SeriesMetadata value;
  final completed = Completer<SeriesMetadata>();
}

class _ControlledMetadata implements SeriesMetadataProvider {
  final searches = <_Search>[];
  final artworks = <_Artwork>[];
  int active = 0, maximumActive = 0;
  void _begin() {
    active++;
    if (active > maximumActive) maximumActive = active;
  }

  void finishSearch(int index) => searches[index].completed.complete([
    _metadata(index + 1, searches[index].query),
  ]);
  void finishArtwork(int index) =>
      artworks[index].completed.complete(artworks[index].value);
  @override
  Future<List<SeriesMetadata>> search(
    String query, {
    bool refresh = false,
  }) async {
    final request = _Search(query);
    searches.add(request);
    _begin();
    try {
      return await request.completed.future;
    } finally {
      active--;
    }
  }

  @override
  Future<SeriesMetadata> subject(String link, {bool refresh = false}) async =>
      _metadata(int.parse(link), 'Manual');
  @override
  Future<SeriesMetadata> artwork(SeriesMetadata value) async {
    final request = _Artwork(value);
    artworks.add(request);
    _begin();
    try {
      return await request.completed.future;
    } finally {
      active--;
    }
  }
}
