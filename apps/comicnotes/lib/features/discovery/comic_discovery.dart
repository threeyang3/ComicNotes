import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart'
    show SqliteLibraryCatalog;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import '../library/document_edition_editor.dart' show fileEdition;
import '../library/edition_tags.dart';
import '../library/import_title.dart';
import '../library/volume_display_name.dart';
import '../sources/remote_import_titles.dart';
import '../sources/source_errors.dart';
import 'bangumi_account.dart';
import 'discovery_store.dart';
import 'japanese_metadata_provider.dart';
import 'scan_report.dart';
import 'series_metadata.dart';
import 'wikipedia_publication_service.dart';

typedef _ScanEdition = ({EditionIdentity identity, String? recorded});
typedef _ScanFolder = ({String locator, String name, List<String> directories});

class ScanItem {
  ScanItem(this.data);
  final Map<String, dynamic> data;
  String get locator => data['locator'] as String;
  String get name => data['name'] as String;
  String get series => data['series'] as String;
  String get title => data['title'] as String;
  String get ruleKey => data['rule'] as String;
  String get state => data['state'] as String;
  String? get edition => normalizeDocumentEdition(data['edition'] as String?);
  int? get number => data['number'] as int?;
  String? get target => data['target'] as String?;
  bool get isMissing => state == 'missing' || missingAt != null;
  DateTime? get lastSeenAt => _date('lastSeenAt');
  DateTime? get missingAt => _date('missingAt');
  Map<String, dynamic>? get sourceChange =>
      data['sourceChange'] as Map<String, dynamic>?;
  bool get hasUnacknowledgedChange =>
      !isMissing && state == 'changed' && data['changeAcknowledged'] != true;
  bool get pending => !isMissing && (state == 'pending' || state == 'conflict');

  DateTime? _date(String key) => DateTime.tryParse(data[key] as String? ?? '');

  _ScanEdition get _scanEdition {
    final recorded = edition;
    return (
      recorded: recorded,
      identity: editionIdentityForSource(
        recorded,
        fileName: data['editionManual'] == true ? null : name,
      ),
    );
  }
}

class ComicDiscovery extends ChangeNotifier {
  ComicDiscovery({
    required this.store,
    required this.registry,
    required this.catalog,
    required this.importer,
    required this.metadata,
    this.bangumiAccount,
    this.wikipedia,
    this.onRegistered,
    this.isReading,
  });
  final DiscoveryStore store;
  final SourceRegistry registry;
  final LibraryCatalog catalog;
  final AddRemotePublication importer;
  final SeriesMetadataProvider metadata;
  final BangumiAccount? bangumiAccount;
  final WikipediaPublicationService? wikipedia;
  final VoidCallback? onRegistered;
  final bool Function()? isReading;
  CancellationController? _operation;
  bool _disposed = false;
  bool get busy => _operation != null;
  String progress = '';
  String? error;
  final candidates = <String, List<SeriesMetadata>>{};
  final matchingErrors = <String, String>{};
  final selectedMetadata = <String, SeriesMetadata>{};
  // One automatic request at a time, including artwork. A queued task keeps
  // only a series identity/title and, after search, its selected candidate.
  final _initialMatches = <String, _InitialMetadataMatch>{};
  _InitialMetadataMatch? _activeInitialMatch;
  Timer? _initialMatchResume;
  String groupKey(String root, String series) =>
      '${AppLocale.current.code}\n$root\n$series';
  List<ScanItem> items(String root) =>
      store.items(root).map(ScanItem.new).toList();
  void changed() {
    if (_disposed) return;
    notifyListeners();
    _pumpInitialMatches();
  }

  void cancel() => _operation?.cancel();
  void save(String root, ScanItem item) {
    store.saveItem(root, item.data);
    changed();
  }

  void acknowledgeChange(String root, ScanItem item) {
    if (busy || !item.hasUnacknowledgedChange) return;
    item.data['changeAcknowledged'] = true;
    save(root, item);
  }

  void setExcluded(String root, ScanItem item, bool excluded) {
    if (busy || (excluded ? !item.pending : item.state != 'excluded')) return;
    item.data['state'] = excluded ? 'excluded' : 'pending';
    item.data.remove('message');
    save(root, item);
  }

  void remove(String root) {
    if (busy) return;
    store.remove(root);
    changed();
  }

  ComicRoot add(String source, String locator, String name) {
    final root = store.add(source, locator, name);
    changed();
    return root;
  }

  Future<void> _yield(CancellationToken token) async {
    token.throwIfCancelled();
    while (isReading?.call() == true) {
      progress = tr('阅读中，扫描已暂停');
      changed();
      await Future<void>.delayed(const Duration(milliseconds: 250));
      token.throwIfCancelled();
    }
    await Future<void>.delayed(Duration.zero);
  }

  Future<void> scan(ComicRoot root) async {
    if (busy) return;
    final ScanReport report;
    try {
      report = store.beginScan(root.id);
    } catch (e) {
      error = sourceMessage(e);
      changed();
      return;
    }
    final op = _operation = CancellationController();
    error = null;
    try {
      changed();
      final seen = <String>{};
      final visited = <String>{};
      final prior = {for (final item in items(root.id)) item.locator: item};
      final binding = SourceBinding(
        registry,
        registry.require(SourceId(root.sourceId)),
      );
      final queue = Queue<_ScanFolder>()
        ..add((locator: root.locator, name: root.name, directories: const []));
      while (queue.isNotEmpty) {
        await _yield(op.token);
        binding.check(op.token);
        final folder = queue.removeFirst();
        if (!visited.add(folder.locator)) continue;
        progress = trf('已扫描 {visitedLength} 个目录 · 找到 {seenLength} 个文件', {
          'visitedLength': visited.length,
          'seenLength': seen.length,
        });
        changed();
        List<SourceEntry> files;
        try {
          files = await const BrowseDirectory().execute(
            binding,
            SourceLocator(folder.locator),
            cancellation: op.token,
          );
        } catch (e) {
          binding.check(op.token);
          report.issues.add('${folder.name}：${sourceMessage(e)}');
          store.saveScanReport(root.id, report);
          continue;
        }
        var directories = folder.directories;
        if (folder.locator == root.locator &&
            files.any(
              (entry) => providerDirectoryNames(
                entry.path,
                entryName: entry.name,
              ).isEmpty,
            )) {
          directories = await _scanRootDirectories(binding, root, op.token);
        }
        final observed = <Map<String, dynamic>>[];
        try {
          for (final file in files) {
            binding.check(op.token);
            if (file.kind == SourceEntryKind.directory) {
              final providerNames = providerDirectoryNames(
                file.path,
                entryName: file.name,
              );
              queue.add((
                locator: file.locator.value,
                name: file.name,
                directories: providerNames.isEmpty
                    ? [file.name, ...directories]
                    : providerNames,
              ));
              continue;
            }
            if (remoteDocumentFormat(file.name) == null ||
                !seen.add(file.locator.value)) {
              continue;
            }
            observed.add(
              _observe(
                root,
                folder.locator,
                directories,
                file,
                prior[file.locator.value],
                report,
              ),
            );
          }
        } finally {
          store.saveScanBatch(root.id, report, observed);
        }
      }
      binding.check(op.token);
      final finished = report.finishedAt = DateTime.now().toUtc();
      final complete = report.issues.isEmpty;
      report.outcome = complete ? ScanOutcome.complete : ScanOutcome.partial;
      report.followUpPending = true;
      final missing = <Map<String, dynamic>>[];
      if (complete) {
        report.lastCompleteAt = finished;
        for (final item in prior.values) {
          if (seen.contains(item.locator) || item.isMissing) continue;
          item.data['missingAt'] = finished.toIso8601String();
          if (item.state != 'excluded') report.missing.add(item.locator);
          missing.add(item.data);
        }
      }
      store.saveScanBatch(root.id, report, missing);

      final pending = <ScanItem>[];
      final byNumber = <int, List<ScanItem>>{};
      for (final item in items(root.id)) {
        if (!item.pending) continue;
        // Only observed files may be imported. On a partial scan an unseen
        // candidate can still conflict with one targeting the same volume.
        if (seen.contains(item.locator)) pending.add(item);
        if (item.number case final number?) {
          (byNumber[number] ??= []).add(item);
        }
      }
      _markVolumeConflicts(root, pending);
      for (final item in pending) {
        await _yield(op.token);
        binding.check(op.token);
        final target = store.rule(root.id, item.ruleKey);
        if (target == null ||
            target.isEmpty ||
            item.number == null ||
            item.data['assignmentManual'] == true ||
            (item.target != null && item.target != target)) {
          continue;
        }
        // Recheck the target after each yield and each successful import.
        // A volume check needs neither other series nor individual page maps.
        final library = catalog;
        final existing = library is SqliteLibraryCatalog
            ? library.summariesForSeries(SeriesId(target))
            : library.browseEntries.where((e) => e.series.id.value == target);
        if (existing.isEmpty) continue;
        item.data['target'] = target;
        if (_conflict(root, item, target, existing, byNumber[item.number]!)) {
          item.data['state'] = 'conflict';
          item.data['message'] = tr('同卷号存在其他文件，请确认版本或分组。');
          store.saveItem(root.id, item.data);
          continue;
        }
        try {
          await _register(
            root,
            binding,
            item,
            target,
            op.token,
            report: report,
          );
        } catch (e) {
          binding.check(op.token);
          item.data['message'] = sourceMessage(e);
          store.saveItem(root.id, item.data);
        }
      }
      store.finishScan(
        root.id,
        complete: complete,
        added: report.autoAdded.length,
      );
      error = complete ? null : report.issues.join('\n');
      changed();
      final groups = pending
          .where((i) => i.pending)
          .map((i) => i.series)
          .toSet();
      for (final title in groups) {
        await _yield(op.token);
        binding.check(op.token);
        progress = trf('匹配作品：{title}', {'title': title});
        changed();
        await lookup(root.id, title, token: op.token);
        if (matchingErrors.containsKey(groupKey(root.id, title))) {
          report.matchingFailures++;
          store.saveScanReport(root.id, report);
        }
      }
    } catch (e) {
      error = op.token.isCancelled ? tr('扫描已取消，已加入的漫画仍保留。') : sourceMessage(e);
      if (report.outcome == ScanOutcome.running) {
        report.finishedAt = DateTime.now().toUtc();
        report.outcome = op.token.isCancelled
            ? ScanOutcome.cancelled
            : ScanOutcome.failed;
        store.status(
          root.id,
          op.token.isCancelled ? '已取消 · 可重新扫描' : '扫描未完成 · 请重试',
        );
      } else {
        report.followUpInterrupted = true;
        store.status(root.id, '目录扫描已结束 · 后续处理未完成');
      }
    } finally {
      report.followUpPending = false;
      try {
        store.saveScanReport(root.id, report);
      } finally {
        _operation = null;
        progress = '';
        onRegistered?.call();
        changed();
      }
    }
  }

  Future<List<String>> _scanRootDirectories(
    SourceBinding binding,
    ComicRoot root,
    CancellationToken token,
  ) async {
    if (!binding.source.capabilities.stat) return const [];
    final locator = SourceLocator(root.locator);
    try {
      final stat = await binding.source.stat(locator, cancellation: token);
      binding.check(token);
      if (stat.locator != locator || stat.kind != SourceEntryKind.directory) {
        return const [];
      }
      final names = providerDirectoryNames(stat.path, entryName: stat.name);
      if (names.isNotEmpty) return names;
      final name = stat.name;
      return name == null || name.isEmpty || name == '/' ? const [] : [name];
    } catch (_) {
      binding.check(token);
      // Root metadata is optional. The visible descendant names still work.
      return const [];
    }
  }

  Map<String, dynamic> _observe(
    ComicRoot root,
    String parent,
    List<String> directories,
    SourceEntry file,
    ScanItem? old,
    ScanReport report,
  ) {
    final hint = remoteImportTitle(
      file,
      directories,
      fallbackSeriesFolder: parent == root.locator ? root.name : null,
    );
    final library = catalog;
    final source = SourceId(root.sourceId);
    final existing = library is SqliteLibraryCatalog
        ? library.findRemoteSummary(source, file.locator)
        : library.findRemote(source, file.locator);
    final locator = file.locator.value;
    final excluded = old?.state == 'excluded';
    final oldSize =
        old?.data['size'] as int? ?? existing?.document.expectedRemoteSize;
    final oldRevision =
        old?.data['revision'] as String? ??
        existing?.document.expectedRemoteRevision;
    final modified =
        existing != null &&
        !excluded &&
        ((oldRevision != null &&
                file.revision != null &&
                oldRevision != file.revision) ||
            (oldSize != null && file.size != null && oldSize != file.size));
    if (old == null && existing == null) report.discovered.add(locator);
    if (modified) report.changed.add(locator);
    final data = <String, dynamic>{
      ...?old?.data,
      'locator': locator,
      'name': file.name,
      'parent': parent,
      'series': old?.series ?? hint.series,
      'title': old?.title ?? hint.publication,
      'number': old == null ? hint.number : old.number,
      'edition': existing != null
          ? fileEdition(existing)
          : old?.data['editionManual'] == true || old?.edition != null
          ? old!.edition
          : hint.edition,
      'editionManual':
          existing?.editionIsManual ?? old?.data['editionManual'] ?? false,
      'size': file.size ?? oldSize,
      'revision': file.revision ?? oldRevision,
      'rule': old?.ruleKey ?? jsonEncode([parent, matchName(hint.series)]),
      'state': excluded
          ? 'excluded'
          : existing == null
          ? 'pending'
          : modified || old?.state == 'changed'
          ? 'changed'
          : 'imported',
      'target': existing?.series.id.value ?? old?.target,
      'lastSeenAt': report.startedAt.toIso8601String(),
      if (modified) ...{
        'sourceChange': {
          'oldSize': oldSize,
          'newSize': file.size,
          'oldRevision': oldRevision,
          'newRevision': file.revision,
        },
        'changeAcknowledged': false,
        'message': tr('来源元信息发生变化，请核对原文件。'),
      },
    }..remove('missingAt');
    if (!modified &&
        (old?.state == 'conflict' || data['state'] == 'imported')) {
      data.remove('message');
    }
    return data;
  }

  void _markVolumeConflicts(ComicRoot root, List<ScanItem> pending) {
    final volumes = <(String, int), List<ScanItem>>{};
    for (final item in pending) {
      if (item.number case final number?) {
        (volumes[(item.series, number)] ??= []).add(item);
      }
    }
    // An unknown edition can match multiple editions. Compare within a
    // volume only, without assuming edition equivalence is transitive.
    for (final candidates in volumes.values) {
      if (candidates.length < 2) continue;
      final editions = {
        for (final item in candidates) item.locator: item._scanEdition,
      };
      for (final item in candidates) {
        final edition = editions[item.locator]!;
        final conflict = editions.entries.any(
          (other) =>
              other.key != item.locator && _sameEdition(other.value, edition),
        );
        if (!conflict) continue;
        item.data['state'] = 'conflict';
        item.data['message'] = tr('同卷号存在其他文件，请确认版本或分组。');
        store.saveItem(root.id, item.data);
      }
    }
  }

  bool _sameEdition(_ScanEdition a, _ScanEdition b) {
    if (a.identity.labels.isEmpty ||
        b.identity.labels.isEmpty ||
        listEquals(a.identity.labels, b.identity.labels)) {
      return true;
    }
    // A remote file's region label may be its only hint until preparation
    // exposes the publisher. Retain the match on identical recorded labels.
    return (a.identity.publisher == null) != (b.identity.publisher == null) &&
        a.recorded != null &&
        b.recorded != null &&
        !a.identity.labels.contains('民间') && // l10n-ignore
        !b.identity.labels.contains('民间') && // l10n-ignore
        normalizeDocumentEdition(a.recorded) ==
            normalizeDocumentEdition(b.recorded);
  }

  bool _conflict(
    ComicRoot root,
    ScanItem item,
    String target,
    Iterable<LibraryEntry> existing,
    List<ScanItem> sameNumber,
  ) {
    final edition = item._scanEdition;
    if (existing.any(
      (e) =>
          volumeNumber(e) == item.number &&
          _sameEdition((
            recorded: fileEdition(e),
            identity: editionIdentityForEntry(e),
          ), edition) &&
          (e.replica?.sourceId.value != root.sourceId ||
              e.replica?.locator.value != item.locator),
    )) {
      return true;
    }
    // Entries share the objects mutated by _register. Recheck state and
    // resolve rules here, after the yield, rather than caching either.
    return sameNumber.any(
      (other) =>
          other.locator != item.locator &&
          other.pending &&
          _sameEdition(other._scanEdition, edition) &&
          (other.target ?? store.rule(root.id, other.ruleKey)) == target,
    );
  }

  Future<void> _register(
    ComicRoot root,
    SourceBinding binding,
    ScanItem item,
    String? target,
    CancellationToken token, {
    ScanReport? report,
  }) async {
    final result = await importer.register(
      binding: binding,
      entry: SourceEntry(
        locator: SourceLocator(item.locator),
        name: item.name,
        kind: SourceEntryKind.file,
        size: item.data['size'] as int?,
        revision: item.data['revision'] as String?,
      ),
      title: item.title,
      originalTitle: ImportTitle.fileStem(item.name),
      volumeNumber: item.number,
      edition: item.edition,
      editionIsManual: item.data['editionManual'] == true,
      seriesId: target == null ? null : SeriesId(target),
      newSeriesTitle: item.series,
      notifyNewSeries: false,
      cancellation: token,
    );
    item.data['target'] = result.entry.series.id.value;
    item.data['state'] = 'imported';
    item.data.remove('message');
    if (report == null) {
      store.saveItem(root.id, item.data);
    } else {
      if (result.created) report.autoAdded.add(item.locator);
      store.saveScanBatch(root.id, report, [item.data]);
    }
  }

  Future<List<SeriesMetadata>> searchMetadata(
    String query, {
    bool refresh = false,
  }) async {
    final text = query.trim();
    if (text.isEmpty) return const [];
    final link = text.startsWith(RegExp(r'https?://', caseSensitive: false));
    if (link || int.tryParse(text) != null) {
      return [await metadata.subject(text, refresh: refresh)];
    }
    return metadata.search(text, refresh: refresh);
  }

  String _initialMatchKey(String seriesId, String title) =>
      'first-import-metadata:v3:${AppLocale.current.code}:$seriesId:$title';

  List<SeriesMetadata>? initialMatchCandidates(String seriesId, String title) {
    final cached = store.cached(_initialMatchKey(seriesId, title));
    if (cached is! List) return null;
    return [
      for (final data in cached)
        SeriesMetadata(Map<String, dynamic>.from(data as Map)),
    ];
  }

  Future<void> matchOnFirstImport(Series series) {
    final id = series.id.value;
    final title = series.title.trim();
    if (_disposed || matchName(title).isEmpty || store.metadata(id) != null) {
      return Future.value();
    }
    final existing = _initialMatches[id];
    if (existing != null && existing.title == title) {
      return existing.completed.future;
    }
    _cancelInitialMatch(id);
    final task = _InitialMetadataMatch(series.id, title);
    _initialMatches[id] = task;
    _pumpInitialMatches();
    return task.completed.future;
  }

  bool _initialMatchIsCurrent(_InitialMetadataMatch task) =>
      !_disposed &&
      identical(_initialMatches[task.seriesId.value], task) &&
      catalog.findSeries(task.seriesId)?.title.trim() == task.title &&
      store.metadata(task.seriesId.value) == null;

  void _cancelInitialMatch(String seriesId) {
    final task = _initialMatches.remove(seriesId);
    if (task != null && !task.completed.isCompleted) task.completed.complete();
  }

  void _pumpInitialMatches() {
    if (_disposed || _activeInitialMatch != null) return;
    _initialMatchResume?.cancel();
    _initialMatchResume = null;
    while (_initialMatches.isNotEmpty) {
      final task = _initialMatches.values.first;
      if (task.language != AppLocale.current) {
        task.language = AppLocale.current;
        task.selected = null;
      }
      if (!_initialMatchIsCurrent(task)) {
        _cancelInitialMatch(task.seriesId.value);
        continue;
      }
      // Reading and explicit scans/matches have priority. The timer exists only
      // while there is paused work and is cancelled on disposal or resumption.
      if (busy || isReading?.call() == true) {
        _initialMatchResume = Timer(
          const Duration(milliseconds: 250),
          _pumpInitialMatches,
        );
        return;
      }
      _activeInitialMatch = task;
      unawaited(_runInitialMatchStage(task));
      return;
    }
  }

  Future<void> _runInitialMatchStage(_InitialMetadataMatch task) async {
    var finished = false;
    try {
      if (task.selected == null) {
        // A numeric title remains a title, not a Bangumi subject ID.
        final results = await metadata.search(task.title);
        if (!_initialMatchIsCurrent(task) ||
            task.language != AppLocale.current) {
          return;
        }
        if (results is PartialMetadataResults) {
          finished = true;
          return;
        }
        store.cache(_initialMatchKey(task.seriesId.value, task.title), [
          for (final result in results) result.data,
        ]);
        final exact = {
          for (final result in results)
            if (result.matches(task.title)) result.identity: result,
        };
        if (exact.length == 1) {
          task.selected = exact.values.single;
          // Artwork is a separate stage: do not start a cover download if the
          // reader or a manual operation became active during the search.
        } else {
          finished = true;
        }
      } else {
        final selected = await _completeMetadata(task.selected!);
        if (_initialMatchIsCurrent(task) &&
            task.language == AppLocale.current) {
          store.applyMetadata(
            task.seriesId.value,
            selected.data,
            freshSeries: true,
          );
        }
        finished = task.language == AppLocale.current;
      }
    } catch (_) {
      // The file is already registered. Manual matching remains available.
      finished = task.language == AppLocale.current;
    } finally {
      if (identical(_initialMatches[task.seriesId.value], task) &&
          (finished || !_initialMatchIsCurrent(task))) {
        _cancelInitialMatch(task.seriesId.value);
      }
      _activeInitialMatch = null;
      changed();
    }
  }

  Future<void> lookup(
    String root,
    String title, {
    String? query,
    bool refresh = false,
    CancellationToken? token,
  }) async {
    final key = groupKey(root, title);
    try {
      token?.throwIfCancelled();
      final text = (query ?? title).trim();
      if (text.isEmpty) return;
      final values = await searchMetadata(text, refresh: refresh);
      token?.throwIfCancelled();
      if (_disposed) return;
      candidates[key] = values;
      matchingErrors.remove(key);
      final exact = values.where((m) => m.matches(title)).toList();
      selectedMetadata.remove(key);
      if (values is PartialMetadataResults) {
        matchingErrors[key] = tr('在线匹配未完成，可直接入库或重试。');
      } else if (exact.length == 1) {
        selectedMetadata[key] = exact.single;
      }
    } catch (e) {
      token?.throwIfCancelled();
      matchingErrors[key] = tr('在线匹配未完成，可直接入库或重试。');
    }
    changed();
  }

  Future<void> confirm(
    ComicRoot root,
    String title, {
    Set<String>? locators,
  }) async {
    if (busy) return;
    // Import can yield while the user changes language. Keep the exact
    // selection shown at confirmation instead of reading another locale's row.
    final selected = selectedMetadata[groupKey(root.id, title)];
    final op = _operation = CancellationController();
    error = null;
    changed();
    try {
      final binding = SourceBinding(
        registry,
        registry.require(SourceId(root.sourceId)),
      );
      final group = items(root.id)
          .where(
            (i) =>
                i.series == title &&
                i.pending &&
                (locators?.contains(i.locator) ?? true),
          )
          .toList();
      String? newTarget;
      final fresh = group.every((i) => i.target == null);
      for (final item in group) {
        await _yield(op.token);
        binding.check(op.token);
        try {
          await _register(
            root,
            binding,
            item,
            item.target ?? newTarget,
            op.token,
          );
          newTarget ??= item.target;
        } catch (e) {
          binding.check(op.token);
          item.data['message'] = sourceMessage(e);
          store.saveItem(root.id, item.data);
          error = sourceMessage(e);
        }
      }
      // Split groups with a shared rule must never overwrite each other's mapping.
      final byRule = {for (final item in group) item.ruleKey: <ScanItem>[]};
      if (byRule.isNotEmpty) {
        // Imports can yield. Read the saved siblings once after all writes,
        // including files outside this selection that share a rule.
        for (final item in items(root.id)) {
          if (item.state != 'excluded') byRule[item.ruleKey]?.add(item);
        }
      }
      for (final MapEntry(key: key, value: siblings) in byRule.entries) {
        final targets = siblings.map((i) => i.target).toSet();
        if (siblings.every((i) => i.state == 'imported') &&
            targets.length == 1 &&
            targets.single != null) {
          store.saveRule(root.id, key, targets.single!);
        } else {
          store.db.execute(
            'DELETE FROM comic_scan_rules WHERE root_id=? AND rule_key=?',
            [root.id, key],
          );
        }
      }
      if (selected != null) {
        for (final item in group) {
          if (item.target case final target?) _cancelInitialMatch(target);
        }
        await _yield(op.token);
        binding.check(op.token);
        final result = await _completeMetadata(selected, op.token);
        binding.check(op.token);
        for (final target
            in group
                .where((i) => i.state == 'imported')
                .map((i) => i.target)
                .whereType<String>()
                .toSet()) {
          store.applyMetadata(target, result.data, freshSeries: fresh);
        }
      }
    } catch (e) {
      error = op.token.isCancelled ? tr('已取消，已入库的结果保留。') : sourceMessage(e);
    } finally {
      _operation = null;
      onRegistered?.call();
      changed();
    }
  }

  /// True when written, false on failure, and null when another operation owns
  /// the discovery controller.
  Future<bool?> bindMetadata(
    String series,
    SeriesMetadata selected, {
    bool? adoptCover,
    Set<SeriesMetadataField>? fields,
    Set<SeriesMetadataField> overwriteFields = const {},
  }) async {
    if (busy) return null;
    _cancelInitialMatch(series);
    final op = _operation = CancellationController();
    error = null;
    changed();
    try {
      await _yield(op.token);
      final fetchCover =
          adoptCover != false &&
          (fields == null || fields.contains(SeriesMetadataField.cover));
      final value = fetchCover
          ? await _completeMetadata(selected, op.token)
          : selected;
      op.token.throwIfCancelled();
      final applied = store.applyMetadata(
        series,
        value.data,
        adoptCover: adoptCover,
        fields: fields,
        overwriteFields: overwriteFields,
      );
      if (applied &&
          adoptCover == true &&
          value.data['coverLocal'] is! String) {
        error = tr('已匹配资料，封面暂未下载，请稍后重试。');
      }
      return applied;
    } catch (e) {
      error = tr('匹配未完成，请重试。');
      return false;
    } finally {
      _operation = null;
      changed();
    }
  }

  void removeMetadata(String series) {
    if (busy) return;
    _cancelInitialMatch(series);
    store.removeMetadata(series);
    changed();
  }

  void restoreOnlineDescription(String series) {
    if (!busy && store.restoreOnlineDescription(series)) changed();
  }

  Future<bool?> refreshMetadata(String series) async {
    final old = store.metadata(series);
    if (old == null || busy) return null;
    _cancelInitialMatch(series);
    final op = _operation = CancellationController();
    error = null;
    changed();
    try {
      await _yield(op.token);
      final stored = SeriesMetadata(old);
      final provider = metadata;
      final updated = provider is LocaleAwareMetadataProvider
          ? await provider.refreshStored(stored)
          : await provider.subject(
              stored.isJapaneseWikipedia && stored.url.isNotEmpty
                  ? stored.url
                  : '${stored.id}',
              refresh: true,
            );
      if (stored.identity != updated.identity) throw const FormatException();
      final value = await _completeMetadata(updated, op.token);
      op.token.throwIfCancelled();
      if (!stored.matchesStored(store.metadata(series))) return false;
      final previousCount = old['legacyVolumeCount'] ?? old['volumeCount'];
      return store.applyMetadata(series, {
        ...value.data,
        if (old['latestVerifiedVolume'] case final int number)
          'latestVerifiedVolume': number,
        if (previousCount is int && previousCount != value.data['volumeCount'])
          'legacyVolumeCount': previousCount,
      });
    } catch (e) {
      error = tr('在线资料刷新失败，请稍后重试。');
      return false;
    } finally {
      _operation = null;
      changed();
    }
  }

  Future<SeriesMetadata> _completeMetadata(
    SeriesMetadata value, [
    CancellationToken? token,
  ]) async {
    token?.throwIfCancelled();
    try {
      final withCover = await metadata.artwork(value);
      return withCover.identity == value.identity ? withCover : value;
    } catch (_) {
      return value;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _initialMatchResume?.cancel();
    _initialMatchResume = null;
    for (final id in _initialMatches.keys.toList()) {
      _cancelInitialMatch(id);
    }
    cancel();
    bangumiAccount?.dispose();
    if (metadata is BangumiMetadataProvider) {
      (metadata as BangumiMetadataProvider).dispose();
    } else if (metadata is LocaleAwareMetadataProvider) {
      (metadata as LocaleAwareMetadataProvider).dispose();
    }
    super.dispose();
  }
}

final class _InitialMetadataMatch {
  _InitialMetadataMatch(this.seriesId, this.title);
  final SeriesId seriesId;
  final String title;
  final completed = Completer<void>();
  AppLanguage language = AppLocale.current;
  SeriesMetadata? selected;
}
