import 'dart:developer' show Timeline;

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'personal_data_sync_data.dart';

enum PersonalDataExchangeIssue {
  incomplete('部分个人资料未能同步，本机改动和原远端文件已保留。可稍后重试。'),
  invalid('部分个人资料同步文件无法识别或校验失败。请保留原文件，并核对来源设备后重试。'),
  capacity('个人资料超过同步容量，本机资料和删除记录已保留。请在同步设置检查冲突，释放容量后重试。');

  const PersonalDataExchangeIssue(this.message);
  final String message;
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
    String? ownDigest;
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
            readChunk: (digest) =>
                storage.readPersonalDataChunk(digest, cancellation: token),
            cancellation: token,
          );
          if (!stillCurrent() || !data.available) return stopped();
          if (!digests.contains(verified.digest)) {
            candidate = candidate.merge(verified.versions);
            digests.add(verified.digest);
          }
          if (name == ownName) ownDigest = verified.digest;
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

      if (publish && canPublish && (ownDigest != null || data.hasRecords)) {
        final outgoing = data.encodePublication();
        if (outgoing.digest != ownDigest) {
          if (outgoing.chunks.isNotEmpty) {
            await storage.writePersonalDataChunks(
              outgoing.chunks,
              cancellation: token,
            );
            token.throwIfCancelled();
            if (!stillCurrent() || !data.available) return stopped();
          }
          await storage.writePersonalDataManifest(
            ownName,
            outgoing.manifest,
            replaceExisting: ownDigest != null,
            cancellation: token,
          );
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
