import 'dart:async';
import 'dart:io';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:sqlite3/sqlite3.dart';

import '../features/reading_stats/reading_statistics_store.dart';
import '../features/reviews/personal_review_store.dart';
import '../features/sync/personal_data_sync_data.dart';

String get _capacityMessage => tr(
  '个人资料超过同步容量，已暂停个人资料同步。本机资料及后续修改均保留；'
  '恢复同步前需要核对这些修改，当前不会上传旧记录。',
);

/// Builds the four personal-data owners before any transport can start. A
/// capacity failure rolls back the entire initial backfill and leaves reading
/// and local editing available. Other format or database errors remain errors.
final class PersonalDataStores {
  PersonalDataStores._({
    required this.journal,
    required this.catalog,
    required this.readingStatistics,
    required this.personalReviews,
    required this.syncData,
  });

  final SqlitePersonalDataStore journal;
  final SqliteLibraryCatalog catalog;
  final ReadingStatisticsStore readingStatistics;
  final PersonalReviewStore personalReviews;
  final PersonalDataSyncData syncData;

  static PersonalDataStores open(
    Database database, {
    int maximumStoredBytes = SqlitePersonalDataStore.maximumBytes,
    int maximumStoredVersions = SqlitePersonalDataStore.maximumRecords,
    DateTime Function()? now,
    File? readingRecoveryFile,
  }) {
    final journal = SqlitePersonalDataStore(
      database,
      now: now,
      maximumStoredBytes: maximumStoredBytes,
      maximumStoredVersions: maximumStoredVersions,
    );
    ReadingStatisticsStore? statistics;
    PersonalReviewStore? reviews;
    String? unavailable;
    try {
      if (journal.capacityPaused) {
        unavailable = _capacityMessage;
      } else {
        try {
          journal.transaction(() {
            // A runtime outbox already guards transport. Keep domain owners
            // attached on restart, even if the configured capacity shrank.
            if (!journal.hasPendingReadingTime) journal.verifyCapacity();
            statistics = ReadingStatisticsStore(database, journal);
            reviews = PersonalReviewStore(
              database,
              personalData: journal,
              now: now,
            );
            // These lightweight stores own no stream or database resource.
            // The catalog reuses their committed backfill and takes over the
            // bindings only after every domain has initialized successfully.
            SqliteVocabularyStore(database, personalData: journal);
            SqliteTranslationStore(database, personalData: journal);
          });
        } on PersonalDataCapacityException {
          statistics?.dispose();
          reviews?.dispose();
          statistics = null;
          reviews = null;
          journal.pauseAfterCapacityFailure();
          unavailable = _capacityMessage;
        }
      }
      final attached = unavailable == null ? journal : null;
      final catalog = SqliteLibraryCatalog(database, personalData: attached);
      catalog.vocabulary;
      catalog.translations;
      final reading = statistics ?? ReadingStatisticsStore(database);
      if (readingRecoveryFile != null) {
        reading.openCheckpointRecovery(
          file: readingRecoveryFile,
          writerId: journal.writerId,
        );
      }
      reading.retryCheckpoints();
      return PersonalDataStores._(
        journal: journal,
        catalog: catalog,
        readingStatistics: reading,
        personalReviews: reviews ?? PersonalReviewStore(database, now: now),
        syncData: PersonalDataSyncData(
          journal,
          unavailableReason: unavailable,
          readingCheckpointMessage: () => reading.checkpointStatus.message,
          untrackedCorrections: () =>
              catalog.translations.untrackedCorrectionCount,
        ),
      );
    } catch (_) {
      statistics?.dispose();
      reviews?.dispose();
      unawaited(journal.dispose());
      rethrow;
    }
  }
}
