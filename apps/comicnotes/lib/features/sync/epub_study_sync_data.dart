import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/foundation.dart';

import '../light_novel/light_novel_store.dart';
import '../reader/epub_reader_state.dart';
import 'reading_data_versions.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

export 'reading_data_versions.dart'
    show ReadingDataIdentity, ReadingDataVersion;

/// An additive sidecar keeps older, strictly validated sync envelopes intact.
/// Preferences, module enablement, account credentials and OPDS-only records
/// never enter this transport. Both local files already belong to full backup.
final class EpubStudySyncData extends ChangeNotifier {
  EpubStudySyncData({
    required this.epub,
    required this.lightNovels,
    required this.catalog,
  }) {
    _epubVersion = epub.syncVersionToken;
    _noteVersion = lightNovels.syncVersionToken;
    epub.resolveLocalDocument = _resolveLocalDocument;
    lightNovels.localNoteView = _localNoteView;
    epub.addListener(_changed);
    lightNovels.addListener(_changed);
  }

  static const maximumManifestBytes = 8 * 1024 * 1024;
  final EpubReaderStateStore epub;
  final LightNovelStore lightNovels;
  final SqliteLibraryCatalog catalog;
  bool _disposed = false;
  late Object _epubVersion, _noteVersion;

  String _resolveLocalDocument(String documentId, String fingerprint) =>
      catalog
          .lookupReadingDataAlias(DocumentId(documentId), fingerprint)
          ?.value ??
      documentId;

  LightNovelTextNote _localNoteView(LightNovelTextNote note) {
    final localId = _resolveLocalDocument(
      note.documentId.value,
      note.fingerprint,
    );
    if (localId == note.documentId.value) return note;
    final entry = catalog.summaryForDocument(DocumentId(localId));
    if (entry == null || entry.document.fingerprint != note.fingerprint) {
      return note;
    }
    return LightNovelTextNote.fromJson({
      ...note.toJson(),
      'seriesId': entry.series.id.value,
      'publicationId': entry.publication.id.value,
      'anchor': note.anchor.copyWith(documentId: DocumentId(localId)).toJson(),
    });
  }

  List<List<ReadingDataVersion>> get conflicts {
    final eligible = _eligibility();
    return List.unmodifiable([
      ...epub.syncConflicts.where((rows) => eligible(rows.first)),
      ...lightNovels.syncConflicts.where((rows) => eligible(rows.first)),
    ]);
  }

  Object get syncVersionToken {
    _requireReadable();
    return (epub.syncVersionToken, lightNovels.syncVersionToken);
  }

  bool get hasRecords {
    _requireReadable();
    final eligible = _eligibility();
    return epub.syncVersions.any(eligible) ||
        lightNovels.syncVersions.any(eligible);
  }

  bool Function(ReadingDataVersion) _eligibility() {
    final allowed = <String, bool>{};
    return (row) =>
        _fingerprint.hasMatch(row.identity.fingerprint) &&
        allowed.putIfAbsent(
          row.identity.documentId,
          () => !catalog.onlineCatalogs.isCatalogDocument(
            DocumentId(row.identity.documentId),
          ),
        );
  }

  String encode() {
    _requireReadable();
    final eligible = _eligibility();
    final records =
        [
          ...epub.syncVersions.where(eligible),
          ...lightNovels.syncVersions.where(eligible),
        ]..sort((a, b) {
          final identity = a.identity.key.compareTo(b.identity.key);
          return identity == 0 ? a.key.compareTo(b.key) : identity;
        });
    final text = jsonEncode({
      'format': 'manjian-reading-data',
      'version': 1,
      'records': [for (final row in records) row.toJson()],
    });
    // Reuse the public decoder before any upload, including every bound.
    decode(text);
    return text;
  }

  static List<ReadingDataVersion> decode(String text) {
    if (utf8.encode(text).length > maximumManifestBytes) {
      throw FormatException(tr('EPUB 阅读资料超过 8 MiB 同步上限。'));
    }
    final value = jsonDecode(text);
    if (value is! Map ||
        value.length != 3 ||
        value['format'] != 'manjian-reading-data' ||
        value['version'] != 1) {
      throw const FormatException('Unknown EPUB reading data manifest');
    }
    final rows = ReadingDataVersions.decodeRows(value['records']);
    for (final row in rows) {
      if (!_fingerprint.hasMatch(row.identity.fingerprint)) {
        throw const FormatException(
          'EPUB sync requires an immutable fingerprint',
        );
      }
      if (row.identity.kind == 'text-note') {
        LightNovelStore.validateSyncVersion(row);
      } else {
        EpubReaderStateStore.validateSyncVersion(row);
      }
    }
    // Validate clock collisions, duplicate identities and aggregate conflicts
    // across the complete manifest before either local file may be changed.
    ReadingDataVersions.bootstrap(const []).merge(rows);
    return rows;
  }

  bool merge(Iterable<ReadingDataVersion> versions) {
    _requireReadable();
    final rows = versions.where(_eligibility()).toList();
    for (final row in rows) {
      if (row.identity.kind == 'text-note') {
        LightNovelStore.validateSyncVersion(row);
      } else {
        EpubReaderStateStore.validateSyncVersion(row);
      }
    }
    // Validate both materialized states before the first write. A semantic
    // failure in notes must not partially import otherwise valid locations.
    final applyEpub = epub.prepareSyncVersions(
      rows.where((row) => row.identity.kind != 'text-note'),
    );
    final applyNotes = lightNovels.prepareSyncVersions(
      rows.where((row) => row.identity.kind == 'text-note'),
    );
    // Each owner persists its data and revision clocks in one atomic write.
    // An actual disk failure in the second file is retryable and idempotent;
    // the caller must not report success or replace its remote manifest.
    final epubChanged = applyEpub();
    final notesChanged = applyNotes();
    return epubChanged || notesChanged;
  }

  void resolve(ReadingDataVersion choice, {Set<String>? expectedKeys}) {
    _requireReadable();
    if (expectedKeys != null) {
      final versions = choice.identity.kind == 'text-note'
          ? lightNovels.syncVersions
          : epub.syncVersions;
      final current = versions
          .where((row) => row.identity.key == choice.identity.key)
          .map((row) => row.key)
          .toSet();
      // Both this check and the owning store's atomic write are synchronous.
      // An unchanged chosen key alone cannot acknowledge an unseen third edit.
      if (!setEquals(current, expectedKeys)) {
        throw StateError(tr('候选已在别处更新，请重新打开并核对全部版本。'));
      }
    }
    if (choice.identity.kind == 'text-note') {
      lightNovels.resolveSyncConflict(choice.identity.key, choice.key);
    } else {
      epub.resolveSyncConflict(choice.identity.key, choice.key);
    }
  }

  void _requireReadable() {
    if (_disposed) throw StateError(tr('阅读资料同步已关闭。'));
    if (epub.syncError case final error?) throw StateError(error);
    if (!lightNovels.canWrite) {
      throw StateError(lightNovels.loadError ?? tr('轻小说资料已关闭。'));
    }
  }

  void _changed() {
    if (_disposed) return;
    final nextEpub = epub.syncVersionToken,
        nextNotes = lightNovels.syncVersionToken;
    if (identical(nextEpub, _epubVersion) &&
        identical(nextNotes, _noteVersion)) {
      return;
    }
    _epubVersion = nextEpub;
    _noteVersion = nextNotes;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    epub.removeListener(_changed);
    if (epub.resolveLocalDocument == _resolveLocalDocument) {
      epub.resolveLocalDocument = null;
    }
    if (lightNovels.localNoteView == _localNoteView) {
      lightNovels.localNoteView = null;
    }
    lightNovels.removeListener(_changed);
    super.dispose();
  }
}

final _fingerprint = RegExp(r'^epub-text-v1:[a-f0-9]{64}$');
