import 'dart:io';

import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/scan_report.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'reopen recovers interrupted work and preserves complete scan time',
    () async {
      final directory = await Directory.systemTemp.createTemp('scan-report-');
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/database.sqlite';
      final db = sqlite3.open(path);
      migrateComicNotesDatabase(db);
      final store = DiscoveryStore(db);
      final scanningRoot = store.add('source', 'scanning', 'Scanning');
      final matchingRoot = store.add('source', 'matching', 'Matching');
      final completedAt = DateTime.utc(2026, 11, 1, 9);

      final first = store.beginScan(scanningRoot.id)
        ..outcome = ScanOutcome.complete
        ..finishedAt = completedAt
        ..lastCompleteAt = completedAt;
      expect(first.baseline, isTrue);
      store.saveScanReport(scanningRoot.id, first);

      final scanning = store.beginScan(scanningRoot.id)
        ..discovered.add('new-file');
      expect(scanning.baseline, isFalse);
      expect(scanning.lastCompleteAt, completedAt);
      store.saveScanReport(scanningRoot.id, scanning);
      final matching = store.beginScan(matchingRoot.id)
        ..outcome = ScanOutcome.complete
        ..finishedAt = completedAt
        ..lastCompleteAt = completedAt
        ..followUpPending = true;
      store.saveScanReport(matchingRoot.id, matching);
      db.dispose();

      final reopenedDb = sqlite3.open(path);
      addTearDown(reopenedDb.dispose);
      final reopened = DiscoveryStore(reopenedDb);
      final recoveredScan = reopened.scanReport(scanningRoot.id)!;
      expect(recoveredScan.outcome, ScanOutcome.interrupted);
      expect(recoveredScan.finishedAt, isNull);
      expect(recoveredScan.lastCompleteAt, completedAt);
      expect(recoveredScan.discovered, {'new-file'});
      final recoveredMatch = reopened.scanReport(matchingRoot.id)!;
      expect(recoveredMatch.outcome, ScanOutcome.complete);
      expect(recoveredMatch.finishedAt, completedAt);
      expect(recoveredMatch.lastCompleteAt, completedAt);
      expect(recoveredMatch.followUpPending, isFalse);
      expect(recoveredMatch.followUpInterrupted, isTrue);
    },
  );

  test('scan batches are atomic and reports follow the root lifecycle', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    final store = DiscoveryStore(db);
    final root = store.add('source', 'folder', 'Folder');
    final report = store.beginScan(root.id)
      ..outcome = ScanOutcome.partial
      ..discovered.add('new-file');
    final validItem = {'locator': 'new-file', 'status': 'pending'};

    expect(
      () => store.saveScanBatch(root.id, report, [validItem, {}]),
      throwsA(isA<SqliteException>()),
    );
    expect(store.items(root.id), isEmpty);
    expect(store.scanReport(root.id)!.outcome, ScanOutcome.running);

    store.saveScanBatch(root.id, report, [validItem]);
    expect(store.items(root.id), [validItem]);
    expect(store.scanReport(root.id)!.outcome, ScanOutcome.partial);
    expect(store.scanReport(root.id)!.discovered, {'new-file'});
    expect(store.beginScan(root.id).baseline, isTrue);

    store.remove(root.id);
    expect(store.scanReport(root.id), isNull);
    expect(store.items(root.id), isEmpty);
  });
}
