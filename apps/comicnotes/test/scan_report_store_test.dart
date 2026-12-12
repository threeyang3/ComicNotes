import 'dart:io';

import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes/features/discovery/scan_report.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'scan recovery survives language changes and legacy Japanese labels',
    () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      migrateComicNotesDatabase(db);
      final original = AppLocale.current;
      addTearDown(() => AppLocale.current = original);
      AppLocale.current = AppLanguage.ja;
      final store = DiscoveryStore(db);
      final current = store.add('source', 'current', 'Current');
      final legacy = store.add('source', 'old', 'Legacy');
      expect(current.status, '未スキャン');
      store.beginScan(current.id);
      store.status(legacy.id, 'スキャン中');
      expect(store.roots.map((root) => root.status), everyElement('スキャン中'));
      AppLocale.current = AppLanguage.zh;
      expect(store.roots.first.status, '正在扫描');
      final reopened = DiscoveryStore(db);
      final roots = reopened.roots;
      expect(roots.map((root) => root.status), everyElement('扫描中断 · 请重新扫描'));
      expect(reopened.scanReport(current.id)!.outcome, ScanOutcome.interrupted);
      AppLocale.current = AppLanguage.ja;
      expect(roots.first.status, contains('再スキャン'));
    },
  );

  test('completed and partial scan counts follow the current language', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    final original = AppLocale.current;
    addTearDown(() => AppLocale.current = original);
    final store = DiscoveryStore(db);
    final root = store.add('source', 'folder', 'Folder');
    AppLocale.current = AppLanguage.ja;
    store.finishScan(root.id, complete: true, added: 123);
    final complete = store.roots.single;
    expect(complete.status, 'スキャン完了 · 123 ファイルを自動追加');
    store.finishScan(root.id, complete: false, added: 0);
    final partial = store.roots.single;
    expect(partial.status, '一部フォルダ失敗 · 0 ファイルを自動追加');
    store.status(root.id, partial.status);
    AppLocale.current = AppLanguage.zh;
    expect(complete.status, '扫描完成 · 自动加入 123 个文件');
    expect(partial.status, '部分目录失败 · 自动加入 0 个文件');
    expect(store.roots.single.status, partial.status);
  });

  test('a malformed report does not prevent recovery of other directories', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    migrateComicNotesDatabase(db);
    final store = DiscoveryStore(db);
    final damaged = store.add('source', 'damaged', 'Damaged');
    final valid = store.add('source', 'valid', 'Valid');
    store.beginScan(damaged.id);
    store.beginScan(valid.id);
    db.execute('UPDATE comic_scan_reports SET data=? WHERE root_id=?', [
      '{broken',
      damaged.id,
    ]);

    final reopened = DiscoveryStore(db);
    expect(reopened.scanReport(valid.id)!.outcome, ScanOutcome.interrupted);
    expect(() => reopened.beginScan(damaged.id), throwsFormatException);
    expect(
      db.select('SELECT data FROM comic_scan_reports WHERE root_id=?', [
        damaged.id,
      ]).single['data'],
      '{broken',
    );
  });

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
