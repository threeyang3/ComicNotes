import 'dart:developer' show Timeline, log;

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'personal_data_sync_data.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum PersonalDataExchangeIssue {
  incomplete('部分个人资料未能同步，本机改动和原远端文件已保留。可稍后重试。'),
  invalid('部分个人资料同步文件无法识别或校验失败。请保留原文件，并核对来源设备后重试。'),
  capacity('个人资料超过同步容量，本机资料和删除记录已保留。请在同步设置检查冲突，释放容量后重试。');

  const PersonalDataExchangeIssue(this._message);
  final String _message;
  String get message => tr(_message);
}

/// Exchanges independently verified personal sidecars under one sync target.
/// A superseded or unavailable owner cannot commit or publish a late read.
final class PersonalDataExchange {
  ({PersonalDataSyncData data, Object revision, Set<String> digests})? _applied;

  Future<({bool changed, String? warning})> run(
    WebDavSyncStorage storage,
    PersonalDataSyncData data,
    List<String> listed,
    String ownName,
    CancellationToken token, {
    required bool publish,
    required bool Function() stillCurrent,
  }) async {
    bool changed = false;
    ({bool changed, String? warning}) stopped() => (
      changed: changed,
      warning:
          data.unavailableReason ??
          PersonalDataExchangeIssue.incomplete.message,
    );
    if (!stillCurrent() || !data.available) return stopped();
    if (listed.isEmpty && !data.hasRecords) {
      return (changed: false, warning: null);
    }
    final digests = <String>{};
    var candidate = PersonalDataSnapshot.empty();
    final names = listed.toSet();
    PersonalDataExchangeIssue? issue;
    VerifiedPersonalDataSnapshot? ownHead;
    var canPublish = true;
    void reject(String name, PersonalDataExchangeIssue reason) {
      if (issue == null || reason.index > issue!.index) issue = reason;
      if (name == ownName) canPublish = false;
    }

    try {
      for (final name in {...names, ownName}) {
        try {
          final bytes = await storage.readPersonalDataManifest(
            name,
            cancellation: token,
          );
          token.throwIfCancelled();
          if (!stillCurrent() || !data.available) return stopped();
          if (bytes == null) {
            if (names.contains(name)) {
              reject(name, PersonalDataExchangeIssue.incomplete);
            }
            continue;
          }
          final verified = await data.decodePublication(
            bytes,
            storageScope: storage.personalDataVerificationScope,
            readChunk: (digest) =>
                storage.readPersonalDataChunk(digest, cancellation: token),
            device: name,
            readObject: (id) =>
                storage.readPersonalDataObject(name, id, cancellation: token),
            cancellation: token,
          );
          if (!stillCurrent() || !data.available) return stopped();
          if (digests.add(verified.contentDigest)) {
            candidate = candidate.merge(verified.versions);
          }
          if (name == ownName) ownHead = verified;
        } on PersonalDataCapacityException {
          // Do not merge a subset of the peers merely to fit the local limit.
          rethrow;
        } on FormatException {
          reject(name, PersonalDataExchangeIssue.invalid);
        } on SourceException catch (error) {
          if (error.kind == SourceErrorKind.forbidden ||
              WebDavSyncStorage.isCapacityFailure(error)) {
            rethrow;
          }
          token.throwIfCancelled();
          reject(name, PersonalDataExchangeIssue.incomplete);
        }
      }
      token.throwIfCancelled();
      if (!stillCurrent() || !data.available) return stopped();

      final revision = data.store.mergeRevision;
      final applied = _applied;
      if (revision == null ||
          applied == null ||
          !identical(applied.data, data) ||
          applied.revision != revision ||
          applied.digests.length != digests.length ||
          !applied.digests.every(digests.contains)) {
        changed = Timeline.timeSync(
          'Personal data merge',
          () => data.merge(candidate.versions),
          arguments: {'records': candidate.recordCount},
        );
        final committed = data.store.mergeRevision;
        if (committed != null) {
          _applied = (data: data, revision: committed, digests: digests);
        }
      }

      var referenced = ownHead?.objectReferences;
      if (publish && canPublish && (ownHead != null || data.hasRecords)) {
        final outgoing = data.encodePublication().forDevice(
          ownName,
          previous: ownHead,
        );
        if (outgoing.digest != ownHead?.digest) {
          if (outgoing.objects.isNotEmpty) {
            await storage.writePersonalDataObjects(
              ownName,
              outgoing.objects,
              cancellation: token,
            );
            token.throwIfCancelled();
            if (!stillCurrent() || !data.available) return stopped();
          }
          await storage.writePersonalDataManifest(
            ownName,
            outgoing.manifest,
            replaceExisting: ownHead != null,
            chunked: outgoing.references.isNotEmpty,
            cancellation: token,
          );
          referenced = outgoing.references;
        }
      }
      // V3 paths are scoped to the owner. A corrupt peer head cannot refer to
      // our objects, but our own head must be verified or just committed.
      if (publish && referenced != null && stillCurrent() && data.available) {
        try {
          await storage.collectPersonalDataObjects(
            ownName,
            referenced,
            now: DateTime.now(),
            cancellation: token,
          );
        } on SourceException catch (error) {
          token.throwIfCancelled();
          log('Personal data object maintenance deferred: ${error.kind.name}');
        } on FormatException {
          log('Invalid personal data object maintenance state');
        }
      }
    } on PersonalDataCapacityException {
      issue = PersonalDataExchangeIssue.capacity;
    } on SourceException catch (error) {
      if (!WebDavSyncStorage.isCapacityFailure(error)) rethrow;
      issue = PersonalDataExchangeIssue.capacity;
    } on StateError {
      if (!stillCurrent() || !data.available) return stopped();
      rethrow;
    }
    return (changed: changed, warning: issue?.message);
  }

  void clear() => _applied = null;
}
