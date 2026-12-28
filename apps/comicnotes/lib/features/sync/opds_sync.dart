import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart' show compute;

import 'notes_sync_data.dart';
import 'opds_personal_sync.dart';
import 'personal_data_sync_data.dart';

typedef OpdsSyncJson = Map<String, dynamic>;
typedef _Peer = ({CatalogSyncSnapshot catalog, OpdsSyncJson personal});

/// Drive sync and account sync use the same catalog identities. Attachments
/// travel through the existing immutable image store only for folder sync.
class OpdsSync {
  OpdsSync(
    this.catalog,
    NotesSyncData notes,
    PersonalDataSyncData? personal, {
    this.hidden = const {},
  }) : _personal = OpdsPersonalSync(notes, personal);

  final SqliteLibraryCatalog catalog;
  final OpdsPersonalSync _personal;
  final Set<SeriesId> hidden;
  bool get hasData => catalog.onlineCatalogs.hasSyncData;

  static _Peer _decode(Object? raw, {required bool account}) {
    if (raw is! OpdsSyncJson ||
        raw.length != 4 ||
        raw['format'] != 'manjian-opds' ||
        raw['version'] is! int ||
        raw['version'] != 1 ||
        raw['personal'] is! OpdsSyncJson) {
      throw const FormatException('Invalid OPDS manifest');
    }
    final books = CatalogSyncSnapshot.decode(raw['catalog']);
    OpdsPersonalSync.validate(
      raw['personal'],
      account: account,
      scope: NotesSyncScope(books.documents, books.publications, books.series),
    );
    return (catalog: books, personal: raw['personal'] as OpdsSyncJson);
  }

  static void validate(Object? data, {required bool account}) {
    _decode(data, account: account);
  }

  Future<OpdsSyncJson?> snapshot({
    required bool account,
    Iterable<OpdsSyncJson> previous = const [],
    Future<void> Function(String, Uint8List)? uploadAsset,
    Future<Uint8List?> Function(String)? recoverConflictAsset,
  }) async {
    final books = catalog.onlineCatalogs.syncSnapshot(hidden: hidden);
    if (books.isEmpty) return null;
    final personal = await _personal.snapshot(
      account: account,
      documents: books.documents,
      series: books.series,
      publications: books.publications,
      previous: previous,
      uploadAsset: uploadAsset,
      recoverConflictAsset: recoverConflictAsset,
    );
    return {
      'format': 'manjian-opds',
      'version': 1,
      'catalog': books.toJson(),
      'personal': personal,
    };
  }

  Future<bool> merge(
    OpdsSyncJson data, {
    required bool account,
    required void Function() guard,
  }) async =>
      (await _merge(
        [_decode(data, account: account)],
        account: account,
        guard: guard,
      )).changed >
      0;

  Future<OpdsMergeResult> _merge(
    List<_Peer> peers, {
    required bool account,
    required void Function() guard,
    Future<Uint8List?> Function(String)? fetchAsset,
  }) async {
    guard();
    final store = catalog.onlineCatalogs;
    final changed = store.mergeSyncSnapshots(
      peers.map((p) => p.catalog),
      hidden: hidden,
    );
    if (changed) catalog.organizationDidMerge();
    guard();
    // Each peer was checked against its own catalog. The database transaction
    // rejected any private or mismatched identity before this point.
    final result = await _personal.merge(
      peers.map((p) => p.personal),
      account: account,
      documents: {for (final p in peers) ...p.catalog.documents},
      series: {for (final p in peers) ...p.catalog.series},
      publications: {for (final p in peers) ...p.catalog.publications},
      fetchAsset: fetchAsset,
    );
    guard();
    return OpdsMergeResult(
      updatedNotes: result.updatedNotes,
      changed: result.changed + (changed ? 1 : 0),
      conflicts: result.conflicts,
      pendingAttachments: result.pendingAttachments,
    );
  }

  static (_Peer, String) _read(Uint8List bytes) {
    final text = utf8.decode(bytes);
    return (_decode(jsonDecode(text), account: false), text);
  }

  static Uint8List? _write((OpdsSyncJson, String?) input) {
    final text = jsonEncode(input.$1);
    if (text == input.$2) return null;
    validate(input.$1, account: false);
    return utf8.encode(text);
  }

  Future<OpdsMergeResult> exchangeFolder(
    WebDavSyncStorage storage,
    List<String> names,
    String device,
    CancellationToken token, {
    required bool publish,
    required Future<Uint8List?> Function(String) fetchAsset,
    WebDavSyncStorage? migrationSource,
  }) async {
    const empty = OpdsMergeResult(
      updatedNotes: 0,
      changed: 0,
      conflicts: 0,
      pendingAttachments: 0,
    );
    if (names.isEmpty && !hasData) return empty;
    final own = 'manjian-opds-$device.json';
    final peers = <_Peer>[];
    String? previous;
    for (final name in {...names, own}) {
      final bytes = await storage.readOpdsManifest(name, cancellation: token);
      token.throwIfCancelled();
      if (bytes == null) {
        if (names.contains(name)) {
          throw const FormatException('Missing OPDS manifest');
        }
        continue;
      }
      final (peer, text) = await compute(_read, bytes);
      peers.add(peer);
      if (name == own) previous = text;
    }
    await catalog.onlineCatalogs.backfillSyncFeedUris?.call(
      guard: token.throwIfCancelled,
    );
    token.throwIfCancelled();
    final result = peers.isEmpty
        ? empty
        : await _merge(
            peers,
            account: false,
            guard: token.throwIfCancelled,
            fetchAsset: fetchAsset,
          );
    if (!publish) return result;
    final out = await snapshot(
      account: false,
      previous: peers.map((p) => p.personal),
      uploadAsset: (digest, bytes) =>
          storage.writeImage(digest, bytes, cancellation: token),
      recoverConflictAsset: migrationSource == null
          ? null
          : (digest) => migrationSource.readImage(digest, cancellation: token),
    );
    if (out == null) return result;
    token.throwIfCancelled();
    final bytes = await compute(_write, (out, previous));
    token.throwIfCancelled();
    if (bytes != null) {
      await storage.writeOpdsManifest(
        own,
        bytes,
        replaceExisting: previous != null,
        cancellation: token,
      );
    }
    return OpdsMergeResult(
      updatedNotes: result.updatedNotes,
      changed: result.changed,
      conflicts: result.conflicts,
      pendingAttachments:
          result.pendingAttachments +
          (out['personal']['missingAttachments'] as int? ?? 0),
    );
  }
}
