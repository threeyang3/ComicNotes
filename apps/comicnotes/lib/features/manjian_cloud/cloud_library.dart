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
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import '../privacy/private_library_store.dart';
import '../reader/epub_reader_state.dart';
import '../reader/reader_preferences_store.dart';
import '../settings/app_preferences.dart';
import '../sync/epub_study_sync_data.dart';
import '../sync/library_sync_codec.dart';
import '../sync/notes_sync_data.dart';
import '../sync/opds_sync.dart';
import '../sync/organization_cover_assets.dart';
import '../sync/personal_data_sync_data.dart';
import '../web_comics/web_comic_store.dart';
import 'cloud_api.dart';

part 'cloud_identity.dart';
part 'cloud_library_codec.dart';
part 'cloud_library_delta.dart';
part 'cloud_library_import.dart';
part 'cloud_extras.dart';

typedef _Json = Map<String, dynamic>;
const _capacity = CloudApiException('libraryCapacity');
const _maxBytes = 16 * 1024 * 1024;

// Positive membership checks also exclude dangling notes and online catalog
// resources. An edition shared with a private series stays off the wire.
class _Scope {
  _Scope(this.books, this.series, this.publications) {
    documents = books.map((e) => e.document.id.value).toSet();
    verifiedCounts = {
      for (final e in books)
        if (_Identities._strong(e.document))
          e.document.id.value: e.document.pageCount,
    };
  }
  final List<LibraryEntry> books;
  final Set<String> series, publications;
  late final Set<String> documents;
  late final Map<String, int> verifiedCounts;
  _Scope._cached(
    this.series,
    this.publications,
    this.documents,
    this.verifiedCounts,
  ) : books = const [];
  _Scope compact() =>
      _Scope._cached(series, publications, documents, verifiedCounts);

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

  OrganizationSnapshot fields(OrganizationSnapshot snapshot) =>
      snapshot.filtered(allow: allowField, allowRelatedUrl: _safeLink);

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

// The worker committed, but the owner's file revision no longer proves that
// the projection still describes this library. No other domains were applied.
final class _StaleProjection implements Exception {
  const _StaleProjection();
}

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

  _Json _settings(Set<String> series) => {
    'overrides': reader.accountOverrides(series),
    'reader': reader.defaults.toJson(),
    'epub': reader.epub.settings.toJson(),
    'app': app.value.toJson()..removeWhere((k, _) => !_appearance.contains(k)),
  };

  _Checkpoint? _checkpoint;
  void clearCheckpoint() => _checkpoint = null;

  @visibleForTesting
  int fullExchanges = 0;
  @visibleForTesting
  int stagedImports = 0;
  @visibleForTesting
  int stagedMerges = 0;
  @visibleForTesting
  VoidCallback? beforeStagedImport;
  @visibleForTesting
  int incrementalExchanges = 0;
  @visibleForTesting
  Set<String> lastEncodedSections = const {};
  bool _exchanging = false;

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
    Future<void> Function(String digest)? onCommitted,
  }) async {
    final data = study;
    if (data == null || !personal.available) {
      throw const CloudApiException('libraryUnavailable');
    }
    if (_exchanging) throw const CloudApiException('libraryConflict');
    _exchanging = true;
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
      if (catalog.onlineCatalogs.backfillSyncFeedUris case final backfill?) {
        await backfill(guard: guard);
        guard();
      }
      final session = _digest(token);
      final cached = _checkpoint;
      final last =
          cached != null &&
              identical(cached.api, api) &&
              cached.session == session
          ? cached
          : null;
      final peer = await _readPeer(api, token, last);
      guard();
      final web = WebComicStore(webPath);
      try {
        Future<_PreparedLibrary> prepare(_Checkpoint? checkpoint) =>
            _prepareExchange(
              checkpoint,
              peer,
              web,
              data,
              guard,
              useLocalSettings: useLocalSettings,
              previousSettings: previousSettings,
            );
        late final _PreparedLibrary result;
        try {
          result = await prepare(last);
        } on _StaleProjection {
          // Never accept an unexplained data_version change as our own.
          // Re-read both identities and journals from a fresh transaction.
          // The peer revision is still checked by publish/reconcile.
          guard();
          result = await prepare(null);
        }
        guard();
        final payload = result.frame.payload;
        final publish = payload != peer.payload;
        if (publish) {
          void publishGuard() {
            guard();
            _checkStructure(result.stamp.database);
            if (result.stamp.scope != _scopeDigest()) {
              throw const CloudApiException('libraryConflict');
            }
          }

          await publishLibrary(
            api,
            token,
            peer.revision,
            payload,
            publishGuard,
            patch: result.splice,
          );
        }
        guard();
        final revision = peer.revision + (publish ? 1 : 0);
        snapshotBytes =
            payload.length ~/ 4 * 3 -
            (payload.endsWith('==')
                ? 2
                : payload.endsWith('=')
                ? 1
                : 0);
        syncedSettings = result.stamp.settings;
        _checkpoint = _Checkpoint(
          api,
          session,
          revision,
          result.base,
          result.frame,
          result.proofs,
          result.stamp,
        );
        // Cover transport can fail independently of a committed library.
        await onCommitted?.call(result.stamp.settings);
        guard();
        await _syncCovers(
          api,
          token,
          revision,
          result.base.covers,
          peer.payload.isEmpty,
          guard,
        );
      } finally {
        web.close();
      }
    } on _StaleProjection {
      throw const CloudApiException('libraryConflict');
    } on NotesSyncInterrupted {
      _checkpoint = null;
      throw const CloudApiException('libraryConflict');
    } on CloudApiException catch (error) {
      if (error.code == 'libraryConflict' ||
          error.code == 'privacy' ||
          error.code == 'expired') {
        _checkpoint = null;
      }
      rethrow;
    } finally {
      _exchanging = false;
      privacy.removeListener(invalidate);
    }
  }

  Future<_CatalogProjection?> _merge(
    _Json raw,
    WebComicStore web,
    EpubStudySyncData data,
    bool useLocalSettings,
    void Function() guard,
    Set<String> removed,
    _Identities ids,
    List<LibraryEntry> allBooks,
    _Scope scope, {
    required bool delta,
    bool partial = false,
    Set<String>? changing,
    LibrarySyncRevision? before,
    _StagedImport? staged,
  }) async {
    final originalSettings = _digest(_settings(scope.series));
    final books = allBooks
        .where((b) => !removed.contains(b.document.id.value))
        .toList();
    final hidden = privacy.hiddenSeriesIds;
    final incomingDocs = delta
        ? ids._wire.documents.isEmpty
              ? scope.documents
              : {
                  for (final doc in scope.documents)
                    ids._wire.documents[doc] ?? doc,
                }
        : staged?.incomingDocs ??
              {for (final e in allBooks) e.document.id.value};
    if (delta) {
      ids.clearLookups();
      if (partial) {
        ids.translateCached(raw, scope.verifiedCounts);
      } else {
        if (changing!.any(const {'notes', 'personal', 'reading'}.contains)) {
          ids.translateIncoming(raw, scope.verifiedCounts);
        }
        raw.removeWhere((key, _) => !changing.contains(key));
      }
    } else {
      final bindings = staged?.binding ?? ids.bindPeer(scope, books);
      // Page evidence must still be checked against the owning connection.
      ids.translateIncoming(raw, bindings.verified);
    }
    final accepted = ids.documents.isEmpty
        ? incomingDocs
        : {...incomingDocs, ...ids.documents.values};
    if (books.any(
      (e) => e.originLocations.isNotEmpty || e.baiduUpload != null,
    )) {
      throw const FormatException('Unexpected source');
    }
    if (!delta && staged == null) {
      _checkHidden(catalog, hidden, books, incomingDocs);
    }
    final people = raw.containsKey('personal')
        ? personal.decode(jsonEncode(raw['personal']))
        : null;
    final reading = raw.containsKey('reading')
        ? EpubStudySyncData.decode(jsonEncode(raw['reading']))
        : null;
    final text = raw.containsKey('notes')
        ? NotesSyncManifest.fromJson(raw['notes'])
        : null;
    if (text != null &&
        (text.assetDigests.isNotEmpty ||
            text.deletionDocuments.values.any((id) => !accepted.contains(id)) ||
            text.allVersions.any(
              (r) => !accepted.contains(r.note.documentId.value),
            ))) {
      throw const FormatException('Invalid note scope');
    }
    final online = raw.containsKey('web') ? raw['web'] as List : null;
    if (online != null) WebAccountSync.validate(online);
    final history = staged == null
        ? _readHistory(raw, incomingDocs)
        : const <DocumentProgress>[];
    final settings = raw.containsKey('settings')
        ? raw['settings'] as _Json
        : _settings(scope.series);
    if (settings['overrides'] is! _Json) {
      throw const FormatException('Missing reader overrides');
    }
    final defaults = ReaderPreferences.fromJson(settings['reader'] as _Json);
    final epub = EpubReaderSettings.fromJson(settings['epub']);
    final appearance = settings['app'] as _Json;
    if (appearance.keys.any((k) => !_appearance.contains(k))) {
      throw const FormatException('Unexpected setting');
    }
    _CatalogProjection? projected;
    final _Scope current;
    final LibrarySyncRevision merged;
    if (delta) {
      catalog.commitOrganizationChanges(
        () => _mergeProgress(catalog, history, removed, ids.documents),
        notify: false,
      );
      merged = _revision;
      current = scope;
    } else {
      final extra = _Extras(raw['extras'] as _Json?, incomingDocs, removed);
      final writer = personal.store.writerId;
      int? applied;
      var expectedExternal = before!.external;
      if (staged != null) {
        beforeStagedImport?.call();
        guard();
        _checkStructure(before);
        if (writer != staged.writer ||
            (!staged.rows.isMerge && hidden.isNotEmpty)) {
          throw const CloudApiException('libraryConflict');
        }
        final rows = staged.rows;
        if (catalog.librarySyncFile != null) {
          applied = _revision.local;
          if (!await rows.applyToFile(catalog, writer: writer, guard: guard)) {
            throw const CloudApiException('libraryConflict');
          }
          if (rows.hasChanges) expectedExternal++;
        } else if (!rows.apply(
          catalog,
          onInserted: (writes) => applied = writes,
        )) {
          throw const CloudApiException('libraryConflict');
        }
        guard();
      } else {
        final journal = await catalog.organization.prepareForExchange();
        guard();
        _checkStructure(before);
        _mergeCatalog(
          catalog: catalog,
          journal: journal,
          raw: raw,
          books: books,
          scope: scope,
          hidden: hidden,
          removed: removed,
          ids: ids,
          extra: extra,
          history: history,
          writer: writer,
          encodeCover: covers.encode,
          decodeCover: covers.decode,
        );
      }
      if (accounts case final store?) {
        if (mergeSourceSyncConfigs(store, extra.configs) > 0) {
          refreshSources?.call();
        }
      }
      catalog.mergeChapterDirectories(extra.chapters);
      catalog.organizationDidMerge();
      merged = _revision;
      if (merged.schema != before.schema) {
        throw const CloudApiException('libraryConflict');
      }
      if (merged.external != expectedExternal) {
        if (staged != null &&
            staged.rows.hasChanges &&
            catalog.librarySyncFile != null &&
            personal.store.writerId == writer) {
          throw const _StaleProjection();
        }
        throw const CloudApiException('libraryConflict');
      }
      if (staged != null) {
        if (staged.rows.isMerge) {
          stagedMerges++;
        } else {
          stagedImports++;
        }
      }
      // A listener, source import or chapter update may have invalidated
      // the worker's outbound projection during the commit.
      if (staged != null && merged.local == applied) {
        projected = staged.projection;
        current = projected.scope;
      } else {
        final rows = catalog.accountMembership(hidden, removed);
        current = _Scope._cached(
          rows.series,
          rows.publications,
          rows.documents,
          const {},
        );
      }
    }
    if (people != null) personal.merge(people.where(current.personal));
    if (reading != null) {
      data.merge(
        reading.where((r) => current.documents.contains(r.identity.documentId)),
      );
    }
    if (online != null) web.mergeAccountRows(online);
    if (text != null) {
      await notes.mergeText(
        text,
        documents: current.documents,
        publications: current.publications,
        series: current.series,
        verifiedPages: ids.verifiedPages,
      );
    }
    guard();
    _checkStructure(merged);
    if (raw.containsKey('settings') &&
        !useLocalSettings &&
        originalSettings == _digest(_settings(scope.series)) &&
        _digest(_settings(current.series)) != _digest(settings)) {
      final old = _settings(current.series);
      await reader.commitDefaults((_) {
        guard();
        if (_digest(old) != _digest(_settings(current.series))) {
          throw const CloudApiException('libraryConflict');
        }
        return defaults;
      });
      guard();
      if (_digest({...old, 'reader': defaults.toJson()}) !=
          _digest(_settings(current.series))) {
        throw const CloudApiException('libraryConflict');
      }
      reader.applyAccountOverrides(
        {
          for (final entry in (settings['overrides'] as _Json).entries)
            ids.series[entry.key] ?? entry.key: entry.value,
        },
        {
          if (delta) ...current.series,
          for (final id
              in staged?.incomingSeries ?? books.map((b) => b.series.id.value))
            ids.series[id] ?? id,
        }.intersection(current.series),
      );
      reader.epub.saveSettings(epub);
      await reader.flush();
      guard();
      if (_digest(old['app']) != _digest(_settings(current.series)['app'])) {
        throw const CloudApiException('libraryConflict');
      }
      app.applySettings(
        AppPreferences.fromJson({...app.value.toJson(), ...appearance}),
      );
      _checkStructure(merged);
    }
    return projected;
  }
}
