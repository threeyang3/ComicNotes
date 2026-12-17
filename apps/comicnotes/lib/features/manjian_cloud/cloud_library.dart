import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart'
    show SourceRegistry;
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show SourceAccountStore;
import '../sync/source_sync_configs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../privacy/private_library_store.dart';
import '../reader/epub_reader_state.dart';
import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import '../sync/epub_study_sync_data.dart';
import '../sync/library_sync_codec.dart';
import '../sync/notes_sync_data.dart';
import '../sync/organization_cover_assets.dart';
import '../sync/personal_data_sync_data.dart';
import '../web_comics/web_comic_store.dart';
import 'cloud_api.dart';

part 'cloud_identity.dart';
part 'cloud_extras.dart';

typedef _Json = Map<String, dynamic>;
const _capacity = CloudApiException('libraryCapacity');
const _maxBytes = 16 * 1024 * 1024;

String _pack(_Json snapshot) {
  final bytes = utf8.encode(jsonEncode(snapshot));
  if (bytes.length > _maxBytes) throw _capacity;
  final payload = base64Encode(gzip.encode(bytes));
  if (payload.length > 4194304) throw _capacity;
  return payload;
}

Future<_Json> _unpack(String payload) async {
  if (payload.length > 4194304) throw _capacity;
  final bytes = BytesBuilder(copy: false);
  await for (final part in Stream<List<int>>.value(
    base64Decode(payload),
  ).transform(gzip.decoder)) {
    if (bytes.length + part.length > _maxBytes) throw _capacity;
    bytes.add(part);
  }
  final data = jsonDecode(utf8.decode(bytes.takeBytes())) as _Json;
  if (!((data['version'] == 1 && data.length == 11) ||
      (data['version'] == 2 && data.length == 12 && data['extras'] is _Json))) {
    throw const FormatException('Invalid library snapshot');
  }
  return data;
}

// Positive membership checks also exclude dangling notes and online catalog
// resources. An edition shared with a private series stays off the wire.
class _Scope {
  _Scope(this.books, this.series, this.publications);
  final List<LibraryEntry> books;
  final Set<String> series, publications;
  late final documents = books.map((e) => e.document.id.value).toSet();

  bool personal(PersonalDataVersion row) {
    if (row.kind == 'personal-review') {
      final id = jsonDecode(row.id);
      return switch (id) {
        ['series', final String key] => series.contains(key),
        ['publication', final String key] => publications.contains(key),
        _ => false,
      };
    }
    final v = row.value;
    if (row.kind == 'vocabulary') {
      return v == null ||
          v['documentId'] == null ||
          documents.contains(v['documentId']);
    }
    if (row.kind == 'translation-correction') {
      return documents.contains((jsonDecode(row.id) as List).first);
    }
    return row.kind == 'reading-time' &&
        (v == null ||
            (series.contains(v['seriesId']) &&
                publications.contains(v['publicationId']) &&
                documents.contains(v['documentId'])));
  }

  List<Object?> fields(OrganizationSnapshot snapshot) {
    final rows = snapshot.toJson() as List;
    // Exclude all companion fields of a link containing an access token.
    final blocked = <(String, String)>{};
    for (final row in rows) {
      final path = row[0] as List;
      if (path.first == 'series_related_links' &&
          path.last == 'url' &&
          (row[1] as List).any((head) => !_safeLink(head[1]))) {
        blocked.add((path[1], path[2]));
      }
    }
    return [
      for (final row in rows)
        if (allowField(row[0] as List) &&
            (row[0][0] != 'series_related_links' ||
                !blocked.contains((row[0][1], row[0][2]))))
          row,
    ];
  }

  bool allowField(List path) {
    return switch (path[0]) {
      'series' ||
      'series_aliases' ||
      'series_related_links' ||
      'series_remarks' ||
      'want_to_read_series' => series.contains(path[1]),
      'publications' || 'publication_remarks' => publications.contains(path[1]),
      'documents' || 'document_editions' => documents.contains(path[1]),
      'shelves' => true,
      'shelf_series' => series.contains(path[2]),
      'shelf_documents' || 'shelf_exclusions' => documents.contains(path[2]),
      _ => false,
    };
  }
}

const _appearance = {
  'theme',
  'skin',
  'liquidGlass',
  'liquidGlassBackground',
  'volumeReadingStyle',
  'startupPage',
  'communityTagVisibility',
  'communityTagLimit',
  'seriesRatingSource',
  'seriesReadingStatusSource',
  'showPublicationStatusOnCovers',
  'libraryListView',
  'libraryCoverWidth',
  'mediaLibraryCoverWidth',
  'homeLayout',
  'homeCoverWidth',
  'showHomeComicTitles',
  'homeProgressStyle',
  'seriesDetailStyle',
  'seriesVolumeLayout',
};

class CloudLibrary {
  CloudLibrary({
    required this.catalog,
    required this.privacy,
    required this.notes,
    required this.personal,
    required this.reader,
    required this.app,
    required this.covers,
    required this.webPath,
    this.accounts,
    this.registry,
    this.refreshSources,
  });
  final SqliteLibraryCatalog catalog;
  final PrivateLibraryStore privacy;
  final NotesSyncData notes;
  final PersonalDataSyncData personal;
  final ReaderPreferencesStore reader;
  final AppPreferencesStore app;
  final OrganizationCoverAssets covers;
  final String webPath;
  final SourceAccountStore? accounts;
  final SourceRegistry? registry;
  final VoidCallback? refreshSources;
  EpubStudySyncData? study;

  _Scope _scope([Set<String> removed = const {}]) {
    final hidden = privacy.hiddenSeriesIds;
    final all = catalog.exportLibraryEntries(includeSynced: true).toList();
    final blocked = {
      for (final e in all)
        if (hidden.contains(e.series.id) ||
            removed.contains(e.document.id.value))
          e.document.id,
    };
    final books = all.where((e) => !blocked.contains(e.document.id)).toList();
    return _Scope(
      books,
      {
        for (final s in catalog.readSeriesMetadata(includeCatalogOnly: false))
          if (!hidden.contains(s.id)) s.id.value,
      },
      {
        for (final e in books) e.publication.id.value,
        for (final p in catalog.readPublicationsWithoutDocuments(
          includeCatalogOnly: false,
        ))
          if (!hidden.contains(p.seriesId)) p.id.value,
      },
    );
  }

  _Json _settings(_Scope scope) => {
    'overrides': reader.accountOverrides(scope.series),
    'reader': reader.defaults.toJson(),
    'epub': reader.epub.settings.toJson(),
    'app': app.value.toJson()..removeWhere((k, _) => !_appearance.contains(k)),
  };

  String? syncedSettings;
  int snapshotBytes = 0, coverBytes = 0;
  String _digest(Object? settings) =>
      sha256.convert(utf8.encode(jsonEncode(settings))).toString();

  Future<void> exchange(
    CloudApi api,
    String token, {
    required bool useLocalSettings,
    required bool Function() active,
    String? previousSettings,
  }) async {
    final data = study;
    if (data == null || !personal.available) {
      throw const CloudApiException('libraryUnavailable');
    }
    var changed = false;
    void invalidate() => changed = true;
    void guard() {
      if (changed || privacy.unavailable || !active() || data != study) {
        throw const CloudApiException('privacy');
      }
      if (!personal.available) {
        throw const CloudApiException('libraryUnavailable');
      }
    }

    privacy.addListener(invalidate);
    try {
      guard();
      final peer = await api.readLibrary(token);
      final incoming = peer.payload.isEmpty
          ? null
          : await compute(_unpack, peer.payload);
      guard();
      final web = WebComicStore(webPath);
      try {
        final removed = <String>{
          if (incoming != null)
            for (final id in decodeLibraryDeletions(incoming['removed']))
              id.value,
          if (incoming != null)
            ...catalog
                .exportLibraryDeletions()
                .map((id) => id.value)
                .toSet()
                .intersection(
                  decodeLibraryEntries(
                    incoming['books'],
                  ).map((e) => e.document.id.value).toSet(),
                ),
        };
        if (incoming != null) {
          // A device that has not edited preferences follows the cloud.
          // A local edit since the previous successful exchange publishes them.
          final edited =
              previousSettings != null &&
              _digest(_settings(_scope(removed))) != previousSettings;
          await _merge(
            incoming,
            web,
            data,
            useLocalSettings || edited,
            guard,
            removed,
          );
        }
        guard();
        final next = _snapshot(web, data, removed);
        final payload = await compute(_pack, next);
        guard();
        if (peer.payload != payload) {
          await api.writeLibrary(token, peer.revision, payload);
        }
        snapshotBytes =
            payload.length ~/ 4 * 3 -
            (payload.endsWith('==')
                ? 2
                : payload.endsWith('=')
                ? 1
                : 0);
        syncedSettings = _digest(next['settings']);
        guard();
        await _syncCovers(
          api,
          token,
          peer.revision + (peer.payload == payload ? 0 : 1),
          next,
          incoming,
          guard,
        );
      } finally {
        web.close();
      }
    } finally {
      privacy.removeListener(invalidate);
    }
  }

  _Json _snapshot(
    WebComicStore web,
    EpubStudySyncData data,
    Set<String> removed,
  ) {
    final scope = _scope(removed);
    final writer = personal.store.writerId;
    final org = catalog.organization.capture(
      writer,
      encodeCover: covers.encode,
    );
    final remarks = catalog.remarkOrganization.capture(
      writer,
      encodeCover: covers.encode,
    );
    final reading = jsonDecode(data.encode()) as _Json;
    (reading['records'] as List).removeWhere(
      (r) => !scope.documents.contains(
        ReadingDataVersion.fromJson(r).identity.documentId,
      ),
    );
    final entries = encodeLibraryEntries(scope.books);
    for (final row in entries) {
      row['locations'] = <String>[];
      row.remove('baiduUpload');
    }
    return {
      'version': 2,
      'extras': _extras(scope),
      'books': entries,
      'removed': removed.toList()..sort(),
      'organization': scope.fields(org),
      'remarks': scope.fields(remarks),
      'history': [
        for (final row in catalog.readDocumentProgress(
          includeCatalogDocuments: false,
        ))
          if (scope.documents.contains(row.progress.documentId.value))
            [
              row.progress.documentId.value,
              row.progress.pageIndex,
              row.progress.completed,
              row.progress.updatedAt.microsecondsSinceEpoch,
            ],
      ],
      'personal': {
        'format': 'manjian-personal-data',
        'version': 1,
        'records': [
          for (final v in personal.store.exportVersions().where(scope.personal))
            v.toJson(),
        ],
      },
      'reading': reading,
      'notes': notes
          .textSnapshot(
            (n) =>
                scope.documents.contains(n.documentId.value) &&
                (n.source?.seriesId == null ||
                    scope.series.contains(n.source!.seriesId!.value)) &&
                (n.publicationId == null ||
                    scope.publications.contains(n.publicationId!.value)),
          )
          .toJson(),
      'settings': _settings(scope),
      'web': web.accountRows(),
    };
  }

  Future<void> _merge(
    _Json raw,
    WebComicStore web,
    EpubStudySyncData data,
    bool useLocalSettings,
    void Function() guard,
    Set<String> removed,
  ) async {
    final allBooks = decodeLibraryEntries(raw['books']);
    final books = allBooks
        .where((b) => !removed.contains(b.document.id.value))
        .toList();
    final scope = _scope();
    final hidden = privacy.hiddenSeriesIds;
    final incomingDocs = {for (final e in allBooks) e.document.id.value};
    final ids = _Identities(scope, books);
    ids.translate(raw);
    final accepted = {...incomingDocs, ...ids.documents.values};
    if (books.any(
      (e) => e.originLocations.isNotEmpty || e.baiduUpload != null,
    )) {
      throw const FormatException('Unexpected source');
    }
    final fingerprints = {
      for (final b in books)
        if (b.document.fingerprint != null) b.document.fingerprint,
    };
    if (books.any((e) => hidden.contains(e.series.id)) ||
        catalog
            .exportLibraryEntries(includeSynced: true)
            .any(
              (e) =>
                  hidden.contains(e.series.id) &&
                  (incomingDocs.contains(e.document.id.value) ||
                      fingerprints.contains(e.document.fingerprint)),
            )) {
      throw const CloudApiException('libraryPrivate');
    }
    final org = OrganizationSnapshot.fromJson(raw['organization']);
    final remarks = OrganizationSnapshot.fromJson(
      raw['remarks'],
      remarks: true,
    );
    final extra = _Extras(raw['extras'] as _Json?, incomingDocs, removed);
    final people = personal.decode(jsonEncode(raw['personal']));
    final reading = EpubStudySyncData.decode(jsonEncode(raw['reading']));
    final text = NotesSyncManifest.fromJson(raw['notes']);
    if (text.assetDigests.isNotEmpty ||
        text.allVersions.any(
          (r) => !accepted.contains(r.note.documentId.value),
        )) {
      throw const FormatException('Invalid note scope');
    }
    final online = raw['web'] as List;
    WebAccountSync.validate(online);
    final history = <DocumentProgress>[];
    for (final row in raw['history'] as List) {
      if (row
          case [
            final String id,
            final int page,
            final bool completed,
            final int date,
          ]
          when page >= 0 &&
              page < 10000000 &&
              date > 0 &&
              date <=
                  DateTime.now()
                      .add(const Duration(minutes: 5))
                      .microsecondsSinceEpoch &&
              incomingDocs.contains(id)) {
        history.add(
          DocumentProgress(
            documentId: DocumentId(id),
            pageIndex: page,
            completed: completed,
            updatedAt: DateTime.fromMicrosecondsSinceEpoch(date, isUtc: true),
          ),
        );
      } else {
        throw const FormatException('Invalid history');
      }
    }
    final settings = raw['settings'] as _Json;
    if (settings['overrides'] is! _Json) {
      throw const FormatException('Missing reader overrides');
    }
    final defaults = ReaderPreferences.fromJson(settings['reader'] as _Json);
    final epub = EpubReaderSettings.fromJson(settings['epub']);
    final appearance = settings['app'] as _Json;
    if (appearance.keys.any((k) => !_appearance.contains(k))) {
      throw const FormatException('Unexpected setting');
    }
    final writer = personal.store.writerId;
    final journal = await catalog.organization.prepareForExchange();
    guard();
    catalog.commitOrganizationChanges(() {
      journal.capture(writer, encodeCover: covers.encode);
      final memos = catalog.remarkOrganization;
      memos.capture(writer, encodeCover: covers.encode);
      // Only retire cloud mirrors. A peer never removes a local source.
      final mirrors = scope.books.where(
        (b) => b.isSyncedOnly && removed.contains(b.document.id.value),
      );
      catalog.mergeLibraryDeletions(mirrors.map((b) => b.document.id).toList());
      catalog.mergeLibraryEntries(books, portableReferences: extra.byDocument);
      final aliases = catalog.organizationDocumentAliases();
      final excluded = catalog.rejectedOrganizationDocuments(books, aliases);
      final allowed = _scope();
      if (excluded.isNotEmpty ||
          books.any(
            (b) => !allowed.documents.contains(
              aliases[b.document.id.value] ?? b.document.id.value,
            ),
          )) {
        throw const CloudApiException('libraryConflict');
      }
      final target = _Scope(
        [...scope.books, ...books],
        {
          ...allowed.series,
          ...books.map((e) => e.series.id.value),
          ...org.seriesCreationTimes.keys.where(
            (id) => !hidden.contains(SeriesId(id)),
          ),
        },
        {
          ...allowed.publications,
          ...books.map((e) => e.publication.id.value),
          for (final e in org.publicationSeries.entries)
            if (!hidden.contains(SeriesId(e.value))) e.key,
        },
      );
      final filtered = OrganizationSnapshot.fromJson(target.fields(org));
      if (hidden.any(
        (id) =>
            org.seriesCreationTimes.containsKey(id.value) ||
            org.publicationSeries.containsValue(id.value),
      )) {
        throw const CloudApiException('libraryPrivate');
      }
      journal.merge(
        [catalog.remapOrganizationIdentities(ids.mapFields(filtered))],
        encodeCover: covers.encode,
        decodeCover: covers.decode,
        documentAliases: aliases,
        retiredDocuments: removed,
      );
      memos.merge(
        [
          ids.mapFields(
            OrganizationSnapshot.fromJson(
              target.fields(remarks),
              remarks: true,
            ),
          ),
        ],
        encodeCover: covers.encode,
        decodeCover: covers.decode,
      );
      catalog.mergeRemoteRelocations(extra.moves);
      catalog.mergeRemoteReferences(extra.references);
      final local = {
        for (final row in catalog.readDocumentProgress())
          row.progress.documentId.value: row.progress,
      };
      for (final item in history) {
        if (removed.contains(item.documentId.value)) continue;
        final id = aliases[item.documentId.value] ?? item.documentId.value;
        final before = local[id];
        if (before == null || before.updatedAt.isBefore(item.updatedAt)) {
          catalog.updateProgress(
            DocumentProgress(
              documentId: DocumentId(id),
              pageIndex: item.pageIndex,
              completed: item.completed,
              updatedAt: item.updatedAt,
            ),
          );
        }
      }
    });
    if (accounts case final store?) {
      if (mergeSourceSyncConfigs(store, extra.configs) > 0) {
        refreshSources?.call();
      }
    }
    catalog.mergeChapterDirectories(extra.chapters);
    catalog.organizationDidMerge();
    final current = _scope(removed);
    personal.merge(people.where(current.personal));
    data.merge(
      reading.where((r) => current.documents.contains(r.identity.documentId)),
    );
    web.mergeAccountRows(online);
    await notes.merge([
      text.restrictTo(current.documents),
    ], fetchAsset: (_) async => null);
    guard();
    if (!useLocalSettings && _digest(_settings(current)) != _digest(settings)) {
      await reader.commitDefaults((_) => defaults);
      guard();
      reader.applyAccountOverrides(
        {
          for (final entry in (settings['overrides'] as _Json).entries)
            ids.series[entry.key] ?? entry.key: entry.value,
        },
        {
          for (final book in books)
            ids.series[book.series.id.value] ?? book.series.id.value,
        }.intersection(current.series),
      );
      reader.epub.saveSettings(epub);
      await reader.flush();
      guard();
      app.applySettings(
        AppPreferences.fromJson({...app.value.toJson(), ...appearance}),
      );
    }
  }
}
