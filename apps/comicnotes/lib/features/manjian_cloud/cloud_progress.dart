import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

import '../privacy/private_library_store.dart';

/// Only a per-account edition identifier and reading position cross the wire.
/// No remote row can create a book, supply a path or change its visibility.
class CloudProgressStore {
  const CloudProgressStore({required this.catalog, required this.privacy});

  final SqliteLibraryCatalog catalog;
  final PrivateLibraryStore privacy;

  static const _maxPage = 9999999;
  static const _maxSafeInt = 9007199254740991;
  static final _id = RegExp(r'^[0-9a-f]{64}$');

  void _checkAccess(String accountId) {
    if (accountId.trim().isEmpty) throw ArgumentError('Missing account ID');
    if (privacy.unavailable) throw StateError(tr('本机隐私空间资料无法读取。'));
  }

  static String _key(String accountId, ProgressSyncIdentity edition) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            'manjian-progress-v1',
            accountId,
            edition.format,
            edition.fingerprint,
            edition.pageCount,
          ]),
        ),
      )
      .toString();

  List<Map<String, Object>> exportRows(String accountId) {
    _checkAccess(accountId);
    final progress = catalog.exportReadingProgress(
      excludedSeries: privacy.hiddenSeriesIds,
      includeStableCatalog: true,
    );
    final latest = DateTime.now()
        .add(const Duration(minutes: 5))
        .microsecondsSinceEpoch;
    final rows = <Map<String, Object>>[];
    for (final entry in progress.entries) {
      final position = entry.value;
      final updated = position.updatedAt.microsecondsSinceEpoch;
      if (updated <= 0 || updated > latest || position.pageIndex > _maxPage) {
        continue;
      }
      rows.add({
        'id': _key(accountId, entry.key),
        'page': position.pageIndex,
        'completed': position.completed,
        'updated': updated,
      });
    }
    return rows;
  }

  int mergeRows(String accountId, List<Map<String, Object?>> rows) {
    _checkAccess(accountId);
    if (rows.isEmpty) return 0;
    final incoming = <String, ProgressSyncValue>{};
    for (final row in rows) {
      if (row
          case {
            'id': final String id,
            'page': final int page,
            'completed': final bool completed,
            'updated': final int updated,
          }
          when row.length == 4 &&
              _id.hasMatch(id) &&
              !incoming.containsKey(id) &&
              page >= 0 &&
              page <= _maxPage &&
              updated > 0 &&
              updated <= _maxSafeInt) {
        incoming[id] = (
          pageIndex: page,
          completed: completed,
          updatedAt: DateTime.fromMicrosecondsSinceEpoch(updated, isUtc: true),
        );
      } else {
        throw const FormatException('Invalid cloud reading progress');
      }
    }
    // Recheck visibility at merge time, after all network requests finish.
    return catalog.mergeMatchingReadingProgress(
      (edition) {
        final position = incoming[_key(accountId, edition)];
        if (position != null && position.pageIndex >= edition.pageCount) {
          throw const FormatException('Cloud page outside local edition');
        }
        return position;
      },
      excludedSeries: privacy.hiddenSeriesIds,
      includeStableCatalog: true,
    );
  }
}
