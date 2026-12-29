import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/foundation.dart';

import '../privacy/private_library_store.dart';
import '../privacy/privacy_space_controller.dart';
import 'drive_sync_report.dart';
import 'library_sync_codec.dart';
import 'epub_study_sync_data.dart';
import 'notes_sync_data.dart';
import 'opds_sync.dart';
import 'personal_data_exchange.dart';
import 'personal_data_sync_data.dart';
import 'organization_cover_assets.dart';
import 'quark_source_sync_configs.dart';
import 'reading_data_versions.dart';
import 'reading_progress_sync.dart';
import 'source_sync_configs.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

class NutstoreSyncTarget {
  const NutstoreSyncTarget(
    this.sourceId,
    this.directory,
    this.deviceId, {
    this.incremental = false,
  });
  final SourceId sourceId;
  final SourceLocator directory;
  final String deviceId;
  final bool incremental;
  String get syncDirectoryName => incremental
      ? WebDavSyncStorage.incrementalDirectoryName
      : WebDavSyncStorage.compatibleDirectoryName;

  String get displayPath {
    try {
      return Uri.decodeFull(directory.value.replaceFirst('webdav:', ''));
    } on FormatException {
      return directory.value;
    }
  }
}

class NutstoreSyncController extends ChangeNotifier
    implements DriveConflictResolver {
  static const _forbiddenRetryDelay = Duration(hours: 6);
  static String get _forbiddenMessage => tr(
    '坚果云拒绝同步（HTTP 403）。请检查账户流量额度和目录权限。'
    '自动重试已推迟 6 小时，恢复后可点「立即同步」。',
  );

  NutstoreSyncController({
    required this.settings,
    required this.notes,
    required this.catalog,
    required this.accounts,
    required this.registry,
    this.onLibraryMerged,
    this.onAccountsMerged,
    this.quarkAccountSyncEnabled = false,
    this.folderSource,
    this.canUseBackend,
    this.reviewPrivacy,
  }) {
    if (folderSource == null) notes.store.onChanged = schedule;
    _chapterChanges = catalog.chapterDirectoryChanges.listen((_) => schedule());
    _changes = registry.changes.listen((_) {
      if (_disposed) return;
      if (folderSource == null && reconcileRemoteReferences() > 0) {
        libraryRevision++;
        catalog.organizationDidMerge();
      }
      if (target == null) return;
      notifyListeners();
      schedule();
    });
  }

  final File settings;
  final PrivacySpaceController? reviewPrivacy;
  @override
  Listenable? get reviewVisibility => reviewPrivacy ?? _privateLibrary;

  @override
  OrganizationConflictContext? reviewSubject(
    List<OrganizationConflict> conflicts,
  ) {
    final privacy = _privateLibrary;
    if (_disposed ||
        privacy?.unavailable == true ||
        reviewPrivacy?.unavailable == true) {
      return null;
    }
    final locked = reviewPrivacy?.unlocked == true
        ? const <SeriesId>{}
        : (privacy?.hiddenSeriesIds ??
              reviewPrivacy?.hiddenSeriesIds ??
              const <SeriesId>{});
    return catalog.organization.reviewSubject(
      conflicts,
      hiddenSeries: locked.map((id) => id.value).toSet(),
      encodeCover: _covers.forComparison,
    );
  }

  @override
  Future<Uint8List?> reviewCover(String digest) => _covers.readAsync(digest);
  final WebDavStorageSource? folderSource;
  final bool Function()? canUseBackend;
  String get _service => folderSource == null ? '坚果云' : 'iCloud Drive';
  late final _covers = OrganizationCoverAssets(settings.parent);
  late final _incrementalBases = PersistentRangeCache(
    Directory('${settings.parent.path}/nutstore-bases-cache'),
    maxBytes: 64 * 1024 * 1024,
    maxPendingBytes: WebDavSyncStorage.maximumManifestBytes + 32,
  );

  DriveSyncReport? _lastReport;
  DriveSyncReport? get lastReport => _lastReport;

  @override
  List<NotesSyncConflict> get noteConflicts => notes.conflicts;

  @override
  List<OrganizationConflict> get organizationConflicts => [
    ...catalog.organization.conflicts,
    ...catalog.remarkOrganization.conflicts,
  ];

  @override
  void resolveOrganizationConflict(OrganizationConflict conflict, int choice) {
    final current = target;
    if (busy || current == null) throw StateError(tr('请先启用同步'));
    final organization =
        conflict.table == 'series_remarks' ||
            conflict.table == 'publication_remarks'
        ? catalog.remarkOrganization
        : catalog.organization;
    organization.capture(current.deviceId, encodeCover: _covers.encode);
    organization.resolve(
      conflict,
      choice,
      current.deviceId,
      encodeCover: _covers.encode,
      decodeCover: _covers.decode,
      retiredDocuments: catalog
          .exportLibraryDeletions()
          .map((id) => id.value)
          .toSet(),
    );
    libraryRevision++;
    catalog.organizationDidChange();
    notifyListeners();
    schedule();
  }

  @override
  Future<void> resolveNoteConflict(
    AnnotationId id, {
    String? contentSelection,
    String? trashSelection,
  }) async {
    final current = target;
    if (busy || current == null || !canChooseFolder(current.sourceId)) {
      throw StateError(
        folderSource == null ? tr('请先连接坚果云同步账号') : tr('请先启用 iCloud Drive 同步'),
      );
    }
    _configuring = true;
    notifyListeners();
    try {
      final source = _syncSource(current.sourceId);
      final storage = source.syncStorage(
        current.directory,
        incremental: current.incremental,
      );
      await notes.resolveConflict(
        id,
        contentSelection: contentSelection,
        trashSelection: trashSelection,
        fetchAsset: (digest) => storage.readImage(
          digest,
          cancellation: source.session.cancellation,
        ),
      );
      notesRevision++;
      schedule();
    } finally {
      _configuring = false;
      if (!_disposed) notifyListeners();
    }
  }

  EpubStudySyncData? _readingData;
  EpubStudySyncData? get readingData => _readingData;

  void attachReadingData(EpubStudySyncData? data) {
    if (_disposed || identical(data, _readingData)) return;
    _readingData?.removeListener(_readingDataChanged);
    _readingData = data;
    data?.addListener(_readingDataChanged);
    if (data != null) schedule();
  }

  void _readingDataChanged() {
    if (_disposed) return;
    notifyListeners();
    schedule();
  }

  PrivateLibraryStore? _privateLibrary;
  int? _lastPrivateLibraryRevision;

  void attachPrivateLibrary(PrivateLibraryStore? data) {
    if (_disposed || identical(data, _privateLibrary)) return;
    _privateLibrary?.removeListener(_privateLibraryChanged);
    _privateLibrary = data;
    _lastPrivateLibraryRevision = data?.localRevision;
    data?.addListener(_privateLibraryChanged);
    if (data != null) schedule();
  }

  void _privateLibraryChanged() {
    final revision = _privateLibrary?.localRevision;
    if (_disposed || _lastPrivateLibraryRevision == revision) return;
    _lastPrivateLibraryRevision = revision;
    schedule();
  }

  PersonalDataSyncData? _personalData;
  final _personalExchange = PersonalDataExchange();
  StreamSubscription<PersonalDataChange>? _personalDataChanges;
  PersonalDataSyncData? get personalData => _personalData;

  void attachPersonalData(PersonalDataSyncData? data) {
    if (_disposed || identical(data, _personalData)) return;
    unawaited(_personalDataChanges?.cancel());
    _personalData = data;
    _personalExchange.clear();
    _personalDataChanges = data?.changes.listen((change) {
      if (_disposed || !identical(data, _personalData)) return;
      notifyListeners();
      // Imported projections refresh UI without creating an upload loop.
      if (!change.local) return;
      if (change.kinds.length == 1 && change.kinds.contains('reading-time')) {
        _schedule(const Duration(minutes: 2), debounce: false);
      } else {
        schedule();
      }
    });
    if (data != null) schedule();
  }

  int reconcileRemoteReferences() => catalog.reconcileRemoteReferences(
    _authorizedRemoteSources(),
    allowQuarkLocal: quarkAccountSyncEnabled,
  );

  Map<(String, String), SourceId> _authorizedRemoteSources() {
    final connected = <(String, String), List<SourceId>>{};
    for (final account in accounts.all()) {
      final localQuark = account.authProfileId == quarkLocalAuthProfileId;
      final allowLocal =
          quarkAccountSyncEnabled &&
          localQuark &&
          account.provider == 'quark' &&
          account.enabled &&
          account.lifecycle == SourceLifecycle.configured &&
          isPortableQuarkPinVerifier(account.quarkPinVerifier);
      if ((!_v2RemoteProvider(account.provider) &&
              account.provider != 'quark' &&
              account.provider != '115') ||
          (localQuark && !allowLocal) ||
          !LibraryRemoteReference.hasPortableAccount(
            account.provider,
            account.accountId,
            allowQuarkLocal: allowLocal,
          )) {
        continue;
      }
      if (!registry.contains(account.id)) continue;
      connected
          .putIfAbsent((account.provider, account.accountId), () => [])
          .add(account.id);
    }
    return {
      for (final entry in connected.entries)
        if (entry.value.length == 1) entry.key: entry.value.single,
    };
  }

  final NotesSyncData notes;
  final SqliteLibraryCatalog catalog;
  final SourceAccountStore accounts;
  final SourceRegistry registry;
  final VoidCallback? onLibraryMerged;
  final VoidCallback? onAccountsMerged;
  final bool quarkAccountSyncEnabled;
  late final StreamSubscription<void> _changes;
  late final StreamSubscription<void> _chapterChanges;
  Timer? _outbound, _poll;
  CancellationController? _operation;
  bool _configuring = false;
  Duration? _scheduleAfterSync;
  bool _pollingPaused = false;
  bool _disposed = false;
  NutstoreSyncTarget? _lastTarget;
  ({
    WebDavStorageSource source,
    SourceLocator directory,
    WebDavSyncStorage store,
  })?
  _syncStorage;
  NutstoreSyncTarget? target;
  DateTime? lastSyncedAt;
  DateTime? _lastSuccessfulSyncAt;
  DateTime? _automaticRetryAfter;

  /// The most recent run for this target without errors or partial results.
  DateTime? get lastSuccessfulSyncAt => _lastSuccessfulSyncAt;

  /// Cutoff of the library state confirmed in this device's published snapshot.
  DateTime? lastPublishedSnapshotAt;
  String? message;
  int libraryRevision = 0;
  int notesRevision = 0;

  bool get busy => _operation != null || _configuring;
  bool get syncing => _operation != null;
  bool get wasConfigured => _lastTarget != null;

  bool get _automaticRetryDeferred =>
      _automaticRetryAfter?.isAfter(DateTime.now()) ?? false;

  bool get canMigrateToIncremental {
    final current = target;
    return folderSource == null &&
        current != null &&
        !current.incremental &&
        canChooseFolder(current.sourceId);
  }

  bool canChooseFolder(SourceId id) {
    if (canUseBackend?.call() == false) return false;
    if (folderSource case final source?) return id == source.id;
    return registry.contains(id) &&
        accounts.all().any(
          (row) => row.id == id && row.provider == 'nutstore',
        ) &&
        registry.require(id) is WebDavStorageSource;
  }

  WebDavStorageSource _syncSource(SourceId id) =>
      folderSource ?? registry.require(id) as WebDavStorageSource;

  Future<void> restore() async {
    if (!settings.existsSync()) return;
    try {
      final value = jsonDecode(await settings.readAsString());
      if (value case {
        'version': 1,
        'source': final String source,
        'directory': final String directory,
        'device': final String device,
      } when _uuid.hasMatch(device)) {
        if (_disposed) return;
        _lastTarget = NutstoreSyncTarget(
          SourceId(source),
          SourceLocator(directory),
          device,
          incremental: value['incremental'] == true,
        );
        final savedSuccess = value['lastSuccessfulSyncAt'];
        _lastSuccessfulSyncAt = savedSuccess is String
            ? DateTime.tryParse(savedSuccess)
            : null;
        if (value['enabled'] != false) {
          target = _lastTarget;
          final savedRetry = value['automaticRetryAfter'];
          _automaticRetryAfter = savedRetry is String
              ? DateTime.tryParse(savedRetry)
              : null;
          if (_automaticRetryDeferred) message = _forbiddenMessage;
          _startPolling();
        }
        notifyListeners();
        schedule();
        return;
      }
      throw const FormatException('Invalid Nutstore sync setting');
    } catch (_) {
      if (_disposed) return;
      message = trf('{_service}同步设置无法读取，请重新选择目录。', {'_service': _service});
      notifyListeners();
    }
  }

  Future<void> chooseFolder(
    SourceId source,
    SourceLocator directory, {
    bool incremental = false,
    bool resetSyncHistory = false,
  }) async {
    if (busy || _disposed || !canChooseFolder(source)) return;
    final current = target;
    if (incremental &&
        current != null &&
        !current.incremental &&
        current.sourceId == source &&
        current.directory == directory) {
      await migrateToIncremental();
      return;
    }
    _configuring = true;
    notifyListeners();
    try {
      final selected = NutstoreSyncTarget(
        source,
        directory,
        _lastTarget?.deviceId ?? generateUuidV4(),
        incremental: incremental,
      );
      final lastSuccess =
          !resetSyncHistory &&
              _lastTarget?.sourceId == source &&
              _lastTarget?.directory == directory &&
              _lastTarget?.incremental == incremental
          ? _lastSuccessfulSyncAt
          : null;
      await _saveTarget(
        selected,
        enabled: true,
        lastSuccessfulSyncAt: lastSuccess,
      );
      if (_disposed) return;
      _syncStorage = null;
      _lastTarget = target = selected;
      _lastSuccessfulSyncAt = lastSuccess;
      _automaticRetryAfter = null;
      lastSyncedAt = null;
      _lastReport = null;
      lastPublishedSnapshotAt = null;
      message = null;
      _startPolling();
    } on FileSystemException {
      message = trf('无法保存{_service}同步设置，请检查本机资料库权限。', {'_service': _service});
      return;
    } finally {
      _configuring = false;
      if (!_disposed) notifyListeners();
    }
    await syncNow();
  }

  Future<void> disable() async {
    final current = target;
    if (busy || _disposed || current == null) return;
    _configuring = true;
    notifyListeners();
    try {
      await _saveTarget(
        current,
        enabled: false,
        lastSuccessfulSyncAt: _lastSuccessfulSyncAt,
      );
      if (_disposed) return;
      _outbound?.cancel();
      _poll?.cancel();
      target = null;
      _syncStorage = null;
      _automaticRetryAfter = null;
      message = null;
      lastSyncedAt = null;
      _lastReport = null;
      lastPublishedSnapshotAt = null;
    } on FileSystemException {
      message = trf('无法停用{_service}同步，请检查本机资料库权限。', {'_service': _service});
    } finally {
      _configuring = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _saveTarget(
    NutstoreSyncTarget value, {
    required bool enabled,
    required DateTime? lastSuccessfulSyncAt,
    DateTime? automaticRetryAfter,
  }) async {
    final temp = File('${settings.path}.tmp');
    await temp.parent.create(recursive: true);
    await temp.writeAsString(
      jsonEncode({
        'version': 1,
        'source': value.sourceId.value,
        'directory': value.directory.value,
        'device': value.deviceId,
        if (value.incremental) 'incremental': true,
        'enabled': enabled,
        if (lastSuccessfulSyncAt != null)
          'lastSuccessfulSyncAt': lastSuccessfulSyncAt
              .toUtc()
              .toIso8601String(),
        if (automaticRetryAfter != null)
          'automaticRetryAfter': automaticRetryAfter.toUtc().toIso8601String(),
      }),
      flush: true,
    );
    await temp.rename(settings.path);
  }

  Future<void> _saveSyncStatus(NutstoreSyncTarget current) async {
    try {
      await _saveTarget(
        current,
        enabled: true,
        lastSuccessfulSyncAt: _lastSuccessfulSyncAt,
        automaticRetryAfter: _automaticRetryAfter,
      );
    } on FileSystemException {
      // Keep the status available in this session if persistence fails.
    }
  }

  /// Pauses periodic sync while keeping manual and change-driven sync available.
  void setPollingPaused(bool paused) {
    if (_disposed || _pollingPaused == paused) return;
    _pollingPaused = paused;
    _startPolling();
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = null;
    if (_disposed || _pollingPaused || target == null) return;
    _poll = Timer.periodic(
      const Duration(minutes: 2),
      (_) => unawaited(_syncNow(automatic: true)),
    );
  }

  void schedule() => _schedule(const Duration(seconds: 8));

  void _schedule(Duration delay, {bool debounce = true}) {
    final current = target;
    if (_disposed || current == null || !canChooseFolder(current.sourceId)) {
      return;
    }
    if (_operation != null) {
      final scheduled = _scheduleAfterSync;
      if (scheduled == null || delay < scheduled) _scheduleAfterSync = delay;
      return;
    }
    if (_automaticRetryDeferred || !debounce && _outbound?.isActive == true) {
      return;
    }
    _outbound?.cancel();
    _outbound = Timer(delay, () {
      _outbound = null;
      unawaited(_syncNow(automatic: true));
    });
  }

  Future<void> syncNow() => _syncNow(automatic: false);

  Future<void> migrateToIncremental() =>
      _syncNow(automatic: false, migrate: true);

  Future<void> _syncNow({required bool automatic, bool migrate = false}) async {
    final current = target;
    if (_disposed ||
        busy ||
        current == null ||
        (automatic && _automaticRetryDeferred)) {
      return;
    }
    if (!canChooseFolder(current.sourceId)) {
      message = folderSource == null
          ? tr('等待连接原来的坚果云账号。')
          : tr('请重新授权访问原来的 iCloud Drive 文件夹。');
      notifyListeners();
      return;
    }
    if (migrate && current.incremental) return;
    _outbound?.cancel();
    _outbound = null;
    final source = _syncSource(current.sourceId);
    final operation = _operation = CancellationController();
    final token = operation.token;
    final removeSession = source.session.cancellation.onCancel(
      operation.cancel,
    );
    message = null;
    final oldPublishedAt = lastPublishedSnapshotAt;
    final oldReport = _lastReport;
    notifyListeners();
    try {
      final previous = _syncStorage;
      final store =
          previous != null &&
              identical(previous.source, source) &&
              previous.directory == current.directory &&
              previous.store.incremental == current.incremental
          ? previous.store
          : source.syncStorage(
              current.directory,
              incremental: current.incremental,
              basesCache: current.incremental ? _incrementalBases : null,
            );
      _syncStorage = (
        source: source,
        directory: current.directory,
        store: store,
      );
      if (migrate) {
        await _migrate(store, source, current, token);
        return;
      }
      await store.ensureDirectories(cancellation: token);
      await _exchange(store, current.deviceId, token);
      token.throwIfCancelled();
      final completedAt = lastSyncedAt = DateTime.now();
      final hadRetryDelay = _automaticRetryAfter != null;
      _automaticRetryAfter = null;
      if (message == null) _lastSuccessfulSyncAt = completedAt;
      if (message == null || hadRetryDelay) await _saveSyncStatus(current);
    } on SourceException catch (error) {
      if (_isForbidden(error)) {
        _automaticRetryAfter = DateTime.now().add(_forbiddenRetryDelay);
        _outbound?.cancel();
        message = _forbiddenMessage;
        await _saveSyncStatus(current);
      } else if (folderSource != null && error.message == 'cloud_pending') {
        message = tr('iCloud Drive 正在下载同步文件，请稍后重试。');
      } else {
        message = switch (error.kind) {
          SourceErrorKind.unauthorized =>
            folderSource == null
                ? tr('坚果云连接已失效，请重新连接。')
                : tr('iCloud Drive 授权已失效，请重新选择文件夹。'),
          SourceErrorKind.offline => tr('当前离线，本机改动会保留。'),
          SourceErrorKind.timeout => trf('{_service}响应超时，请稍后重试。', {
            '_service': _service,
          }),
          SourceErrorKind.cancelled =>
            folderSource == null
                ? tr('同步已中断，请确认坚果云连接。')
                : tr('同步已中断，请确认 iCloud Drive 访问状态。'),
          _ => trf('{_service}未能完成读写，请稍后重试。', {'_service': _service}),
        };
      }
    } on FormatException {
      message = tr('同步已暂停。目录中有无法识别或已损坏的同步文件，原文件已保留。');
    } catch (_) {
      message = tr('同步未完成，本机资料可继续使用。');
    } finally {
      if (migrate && identical(target, current)) {
        lastPublishedSnapshotAt = oldPublishedAt;
        _lastReport = oldReport;
        message = trf('迁移未完成，仍使用兼容同步。\n{message}', {
          'message': message ?? '',
        }).trimRight();
      }
      removeSession();
      _operation = null;
      if (_scheduleAfterSync case final delay?) {
        _scheduleAfterSync = null;
        _schedule(delay);
      }
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _migrate(
    WebDavSyncStorage compatible,
    WebDavStorageSource source,
    NutstoreSyncTarget current,
    CancellationToken token,
  ) async {
    final imported = await _exchange(
      compatible,
      current.deviceId,
      token,
      publish: false,
    );
    if (!imported) {
      message ??= tr('兼容目录的资料未能完整读取。');
      return;
    }
    final incremental = source.syncStorage(
      current.directory,
      incremental: true,
      basesCache: _incrementalBases,
    );
    message = null;
    await incremental.ensureDirectories(cancellation: token);
    final published = await _exchange(
      incremental,
      current.deviceId,
      token,
      migrationSource: compatible,
    );
    if (!published) {
      message ??= tr('增量基准未能完整发布。');
      return;
    }
    token.throwIfCancelled();
    final selected = NutstoreSyncTarget(
      current.sourceId,
      current.directory,
      current.deviceId,
      incremental: true,
    );
    final completedAt = DateTime.now();
    final lastSuccess = message == null ? completedAt : _lastSuccessfulSyncAt;
    // Commit the mode only after both directories have been handled.
    await _saveTarget(
      selected,
      enabled: true,
      lastSuccessfulSyncAt: lastSuccess,
    );
    if (_disposed) return;
    _syncStorage = (
      source: source,
      directory: current.directory,
      store: incremental,
    );
    _lastTarget = target = selected;
    _lastSuccessfulSyncAt = lastSuccess;
    _automaticRetryAfter = null;
    lastSyncedAt = completedAt;
  }

  Future<bool> _exchange(
    WebDavSyncStorage store,
    String device,
    CancellationToken token, {
    bool publish = true,
    WebDavSyncStorage? migrationSource,
  }) async {
    final ownName = 'manjian-progress-$device.json';
    final names = await store.listSyncManifests(cancellation: token);
    final snapshotsByName = <String, _NutstoreSnapshot>{};
    String? ownText;
    // Validate the complete input before applying any record or publishing.
    for (final name in {...names.library, ownName}) {
      final bytes = await store.readManifest(name, cancellation: token);
      if (bytes == null) {
        if ((!publish || migrationSource != null) &&
            names.library.contains(name)) {
          message = tr('同步清单在迁移期间发生变化，请重试。');
          return false;
        }
        continue;
      }
      final text = utf8.decode(bytes);
      snapshotsByName[name] = await compute(
        _NutstoreSnapshot.decode,
        text,
        debugLabel: 'Decode library sync manifest',
      );
      token.throwIfCancelled();
      if (name == ownName) ownText = text;
    }
    final snapshots = snapshotsByName.values;
    final pan115Name = 'manjian-115-$device.json';
    final pan115 = await _readReferenceSidecar(
      store,
      names.pan115,
      pan115Name,
      snapshotsByName,
      token,
      provider: '115',
    );
    final quarkName = 'manjian-quark-$device.json';
    final quark = await _readReferenceSidecar(
      store,
      names.quark,
      quarkName,
      snapshotsByName,
      token,
    );
    final quarkLocalName = 'manjian-quark-local-$device.json';
    final quarkLocal = quarkAccountSyncEnabled
        ? await _readReferenceSidecar(
            store,
            names.quarkLocal,
            quarkLocalName,
            snapshotsByName,
            token,
            local: true,
          )
        : const _RemoteReferenceExchange();
    Iterable<LibraryRemoteReference> referencesFor(
      _NutstoreSnapshot snapshot,
    ) => [
      ...snapshot.remoteReferences,
      ...?pan115.incoming[snapshot]?.references,
      ...?quark.incoming[snapshot]?.references,
      ...?quarkLocal.incoming[snapshot]?.references,
    ];
    final relocationName = 'manjian-relocations-$device.json';
    final relocations = await _readRemoteRelocations(
      store,
      names.relocations,
      relocationName,
      token,
    );
    token.throwIfCancelled();
    final privateLibrary = _privateLibrary;
    final privateName = 'manjian-private-library-$device.json';
    final ownPrivacy = privateLibrary == null
        ? null
        : await _mergePrivateLibrary(
            privateLibrary,
            store,
            privateName,
            names.privateLibrary,
            [
              ...snapshotsByName.keys,
              for (final name in names.opds)
                name.replaceFirst('manjian-opds-', 'manjian-progress-'),
            ],
            token,
          );
    if (privateLibrary != null) {
      privateLibrary.linkVerifiedSeries(
        _privateSeriesLinks(
          privateLibrary.hiddenSeriesIds,
          snapshots,
          catalog.organizationDocumentAliases(),
        ),
      );
    }

    Future<Uint8List?> fetchAsset(String digest) async =>
        await store.readImage(digest, cancellation: token) ??
        await migrationSource?.readImage(digest, cancellation: token);

    final coverDigests = {
      for (final snapshot in snapshots) ...snapshot.organization.coverDigests,
    };
    final coversToRestore = await _covers.findMissing(coverDigests);
    token.throwIfCancelled();
    var restoredCovers = 0;
    var missingCovers = 0;
    for (final digest in coversToRestore) {
      try {
        final bytes = await fetchAsset(digest);
        if (bytes != null && _covers.write(digest, bytes)) {
          restoredCovers++;
        } else {
          missingCovers++;
        }
      } on SourceException catch (error) {
        if (error.kind != SourceErrorKind.integrity) rethrow;
        missingCovers++;
      } on FileSystemException {
        missingCovers++;
      }
    }

    final previousNotes = [for (final snapshot in snapshots) snapshot.notes];
    final noteChanges = await notes.merge(
      previousNotes,
      fetchAsset: fetchAsset,
      onCommittedChange: () => notesRevision++,
    );
    token.throwIfCancelled();

    final tombstones = <DocumentId>{
      for (final snapshot in snapshots) ...snapshot.libraryDeleted,
    };
    final incomingLibrary = <LibraryEntry>[
      for (final snapshot in snapshots) ...snapshot.library,
    ];
    final remoteReferences = <DocumentId, List<LibraryRemoteReference>>{};
    for (final snapshot in snapshots) {
      for (final reference in referencesFor(snapshot)) {
        remoteReferences
            .putIfAbsent(DocumentId(reference.documentId), () => [])
            .add(reference);
      }
    }
    final incomingProgress = <ProgressSyncIdentity, ProgressSyncValue>{};
    var configChanges = 0;
    for (final snapshot in snapshots) {
      mergeLatestReadingProgress(incomingProgress, snapshot.progress);
      configChanges += mergeSourceSyncConfigs(accounts, snapshot.accounts);
    }
    // Capture user changes against the last materialized baseline before
    // inserting any peer record. Applying peer state never advances clocks.
    final journal = await catalog.organization.prepareForExchange();
    token.throwIfCancelled();
    final capturedAt = DateTime.now().toUtc();
    final result = catalog.commitOrganizationChanges(() {
      journal.capture(device, encodeCover: _covers.encode);
      final deletions = tombstones.isEmpty
          ? 0
          : catalog.mergeLibraryDeletions(tombstones);
      final additions = incomingLibrary.isEmpty
          ? 0
          : catalog.mergeLibraryEntries(
              incomingLibrary,
              portableReferences: remoteReferences,
            );
      final aliases = catalog.organizationDocumentAliases();
      // Document deduplication proves the previous local identity. The
      // organization merge may subsequently reassign its publication.
      final privateLinks = privateLibrary == null
          ? const <(SeriesId, SeriesId)>{}
          : _privateSeriesLinks(
              privateLibrary.hiddenSeriesIds,
              snapshots,
              aliases,
            );
      final exclusions = {
        for (final snapshot in snapshots)
          snapshot: catalog.rejectedOrganizationDocuments(
            snapshot.library,
            aliases,
          ),
      };
      final organization = journal.merge(
        snapshots.map(
          (snapshot) => catalog.remapOrganizationIdentities(
            snapshot.organization.excludingDocuments(exclusions[snapshot]!),
          ),
        ),
        encodeCover: _covers.encode,
        decodeCover: _covers.decode,
        documentAliases: aliases,
        retiredDocuments: catalog
            .exportLibraryDeletions()
            .map((id) => id.value)
            .toSet(),
      );
      // Apply verified source moves first. An old V2 snapshot can still list
      // the retired source as a normal reference.
      final relocated = catalog.mergeRemoteRelocations([
        ...relocations.incoming,
        for (final snapshot in snapshots)
          for (final relocation
              in quark.incoming[snapshot]?.relocations ??
                  const <LibraryRemoteRelocation>[])
            if (!exclusions[snapshot]!.contains(relocation.documentId.value))
              relocation,
      ]);
      final references = catalog.mergeRemoteReferences([
        for (final snapshot in snapshots)
          for (final reference in referencesFor(snapshot))
            if (!exclusions[snapshot]!.contains(reference.documentId))
              reference,
      ], allowQuarkLocal: quarkAccountSyncEnabled);
      final bound = catalog.reconcileAndExportRemoteReferences(
        _authorizedRemoteSources(),
        allowQuarkLocal: quarkAccountSyncEnabled,
      );
      final progress = catalog.mergeReadingProgress(incomingProgress);
      final outgoing = journal.capture(device, encodeCover: _covers.encode);
      final latest = {...incomingProgress};
      mergeLatestReadingProgress(latest, catalog.exportReadingProgress());
      final reading = (
        progress: latest,
        entries: catalog
            .exportLibraryEntries(includeSynced: true)
            .toList(growable: false),
        deleted: catalog.exportLibraryDeletions().toList(growable: false),
      );
      if (privateLibrary != null) {
        privateLibrary.linkVerifiedSeries({
          ...privateLinks,
          ..._privateSeriesLinks(
            privateLibrary.hiddenSeriesIds,
            snapshots,
            aliases,
          ),
        });
      }
      return (
        reading: reading,
        accounts: exportSourceSyncConfigs(accounts),
        library:
            deletions +
            additions +
            organization +
            relocated +
            references +
            bound.bindings,
        progress: progress,
        outgoing: outgoing,
        remoteReferences: bound.references,
      );
    }, notify: false);
    if (result.library + result.progress + configChanges + restoredCovers > 0) {
      libraryRevision++;
      catalog.organizationDidMerge();
    }
    if (result.library > 0) onLibraryMerged?.call();
    if (configChanges > 0) onAccountsMerged?.call();
    var missingLocalAttachments = 0;
    if (publish) {
      for (final digest in result.outgoing.coverDigests.toSet()) {
        final bytes = await _covers.readAsync(digest);
        token.throwIfCancelled();
        if (bytes == null) continue;
        try {
          await store.writeImage(digest, bytes, cancellation: token);
        } on SourceException catch (error) {
          if (error.kind != SourceErrorKind.integrity) rethrow;
          missingCovers++;
        }
      }

      final outgoingNotes = await notes.snapshot(
        previous: previousNotes,
        uploadAsset: (digest, bytes) =>
            store.writeImage(digest, bytes, cancellation: token),
        recoverConflictAsset: migrationSource == null
            ? null
            : (digest) =>
                  migrationSource.readImage(digest, cancellation: token),
      );
      missingLocalAttachments = outgoingNotes.missingAttachments;
      token.throwIfCancelled();
      if (privateLibrary != null) {
        await _publishPrivateLibrary(
          privateLibrary,
          store,
          privateName,
          ownPrivacy,
          token,
        );
      }
      final bytes = await compute(_encodeChangedLibraryManifest, (
        reading: result.reading,
        organization: result.outgoing,
        references: result.remoteReferences,
        notes: outgoingNotes,
        accounts: result.accounts,
        previous: ownText,
      ), debugLabel: 'Encode library sync manifest');
      token.throwIfCancelled();
      if (bytes != null) {
        await store.writeManifest(
          ownName,
          bytes,
          replaceExisting: ownText != null,
          cancellation: token,
        );
      }
      lastPublishedSnapshotAt = capturedAt;
    }
    // Publish the privacy companion before making new OPDS memberships visible.
    final opds = await OpdsSync(catalog, notes, _personalData).exchangeFolder(
      store,
      names.opds,
      device,
      token,
      publish: publish,
      fetchAsset: fetchAsset,
      migrationSource: migrationSource,
    );
    token.throwIfCancelled();
    if (opds.changed > 0) {
      libraryRevision++;
      notesRevision++;
    }
    final allRemoteAssetsAvailable =
        noteChanges.pendingAttachments +
            opds.pendingAttachments +
            missingCovers ==
        0;
    final unresolvedNotes = noteConflicts.length;
    final unresolvedLibrary = catalog.organization.conflicts.length;
    if (noteChanges.conflicts + opds.conflicts > 0 || unresolvedNotes > 0) {
      message = tr('检测到笔记编辑冲突，可在同步设置中选择版本。');
    } else if (unresolvedLibrary > 0) {
      message = tr('检测到书库整理冲突，可在同步设置中选择版本。');
    } else if (!allRemoteAssetsAvailable || missingLocalAttachments > 0) {
      message = tr('部分笔记图片或封面暂不可用，稍后会再次检查。');
    }
    var pan115SyncComplete = false;
    try {
      if (publish) {
        await _publishReferenceSidecar(
          store,
          pan115Name,
          (
            references: result.remoteReferences
                .where((link) => link.provider == '115')
                .toList(),
            relocations: const <LibraryRemoteRelocation>[],
          ),
          pan115,
          token,
          provider: '115',
        );
      }
      pan115SyncComplete = !pan115.incomplete;
    } catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
    }
    if (!pan115SyncComplete) {
      final warning = tr('部分115网盘来源未能同步。可稍后点「立即同步」重试。');
      message = message == null ? warning : '$message\n$warning';
    }
    var quarkSyncComplete = false;
    try {
      if (publish) {
        await _publishReferenceSidecar(
          store,
          quarkName,
          (
            references: result.remoteReferences
                .where((link) => link.provider == 'quark' && !link.isQuarkLocal)
                .toList(),
            relocations: catalog.exportRemoteRelocations(provider: 'quark'),
          ),
          quark,
          token,
        );
      }
      quarkSyncComplete = !quark.incomplete;
    } catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
    }
    if (!quarkSyncComplete) {
      final warning = tr('部分夸克网盘来源未能同步。可稍后点「立即同步」重试。');
      message = message == null ? warning : '$message\n$warning';
    }
    var accountSyncComplete = !quarkAccountSyncEnabled;
    var localSyncComplete = !quarkAccountSyncEnabled;
    if (quarkAccountSyncEnabled) {
      try {
        accountSyncComplete = await _exchangeQuarkAccountConfigs(
          store,
          names.quarkAccounts,
          'manjian-quark-accounts-$device.json',
          token,
          publish: publish,
        );
      } catch (error) {
        if (_isForbidden(error)) rethrow;
        token.throwIfCancelled();
      }
      if (!accountSyncComplete) {
        final warning = tr('部分夸克账号配置未能同步。可稍后点「立即同步」重试。');
        message = message == null ? warning : '$message\n$warning';
      }
      try {
        if (publish) {
          await _publishReferenceSidecar(
            store,
            quarkLocalName,
            (
              references: result.remoteReferences
                  .where((link) => link.isQuarkLocal)
                  .toList(),
              relocations: const <LibraryRemoteRelocation>[],
            ),
            quarkLocal,
            token,
            local: true,
          );
        }
        localSyncComplete = !quarkLocal.incomplete;
      } catch (error) {
        if (_isForbidden(error)) rethrow;
        token.throwIfCancelled();
      }
      if (!localSyncComplete) {
        final warning = tr('部分通过连接密码绑定的夸克卷册未能同步。可稍后点「立即同步」重试。');
        message = message == null ? warning : '$message\n$warning';
      }
    }
    var relocationSyncComplete = false;
    try {
      if (publish) {
        await _publishRemoteRelocations(
          store,
          relocationName,
          relocations,
          token,
        );
      }
      relocationSyncComplete = !relocations.incomplete;
    } catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
    }
    if (!relocationSyncComplete) {
      final warning = tr('部分网盘换源记录未能同步。可稍后点「立即同步」重试。');
      message = message == null ? warning : '$message\n$warning';
    }
    var chapterSyncComplete = false;
    try {
      chapterSyncComplete = await _exchangeChapterDirectories(
        store,
        names.chapters,
        'manjian-chapters-$device.json',
        token,
        editorialNames: names.chapterEdits,
        ownEditorialName: 'manjian-chapter-edits-$device.json',
        publish: publish,
      );
    } catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
    }
    if (!chapterSyncComplete) {
      final warning = tr('部分章节目录未能同步，已保留原有目录。可稍后点「立即同步」重试。');
      message = message == null ? warning : '$message\n$warning';
    }
    var remarkSyncComplete = false;
    try {
      remarkSyncComplete = await _exchangeRemarks(
        store,
        names.remarks,
        'manjian-remarks-$device.json',
        device,
        snapshotsByName,
        token,
        publish: publish,
      );
    } catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
    }
    final unresolvedRemarks = remarkSyncComplete
        ? catalog.remarkOrganization.conflicts.length
        : 0;
    if (!remarkSyncComplete) {
      final warning = tr('部分卷册或系列备注未能同步，已保留原有内容。可稍后点「立即同步」重试。');
      message = message == null ? warning : '$message\n$warning';
    } else if (unresolvedRemarks > 0) {
      final warning = tr('检测到备注编辑冲突，可在同步设置的「检查书库整理冲突」中选择版本。');
      message = message == null ? warning : '$message\n$warning';
    }
    var readingDataComplete = false;
    try {
      readingDataComplete = await _exchangeReadingData(
        store,
        names.readingData,
        'manjian-reading-data-$device.json',
        token,
        publish: publish,
      );
    } catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
    }
    final unresolvedReading = readingDataComplete
        ? _readingData?.conflicts.length ?? 0
        : 0;
    if (!readingDataComplete) {
      final warning = tr('部分 EPUB 阅读位置、书签或文字笔记未能同步，已保留原资料。可稍后重试。');
      message = message == null ? warning : '$message\n$warning';
    } else if (unresolvedReading > 0) {
      final warning = tr('检测到 EPUB 书签或文字笔记冲突，可在同步设置中检查保留的版本。');
      message = message == null ? warning : '$message\n$warning';
    }
    String? personalDataWarning;
    try {
      if (_personalData case final data?) {
        final result = await _personalExchange.run(
          store,
          data,
          names.personalData,
          'manjian-personal-data-$device.json',
          token,
          publish: publish,
          stillCurrent: () => !_disposed && identical(_personalData, data),
        );
        if (result.changed) notesRevision++;
        personalDataWarning = result.warning;
      }
    } catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
      personalDataWarning = PersonalDataExchangeIssue.incomplete.message;
    }
    final unresolvedPersonal = personalDataWarning == null
        ? _personalData?.conflicts.length ?? 0
        : 0;
    if (personalDataWarning case final warning?) {
      message = message == null ? warning : '$message\n$warning';
    } else if (unresolvedPersonal > 0) {
      final warning = tr('检测到个人资料编辑冲突，可在同步设置的「检查个人资料冲突」中核对保留的版本。');
      message = message == null ? warning : '$message\n$warning';
    }
    if (publish) {
      token.throwIfCancelled();
      _lastReport = DriveSyncReport(
        updatedNotes: noteChanges.changed + opds.updatedNotes,
        pendingAssets:
            noteChanges.pendingAttachments +
            opds.pendingAttachments +
            missingCovers +
            missingLocalAttachments,
        conflicts:
            unresolvedNotes +
            unresolvedLibrary +
            unresolvedRemarks +
            unresolvedReading +
            unresolvedPersonal,
      );
    }
    return allRemoteAssetsAvailable &&
        personalDataWarning == null &&
        readingDataComplete &&
        pan115SyncComplete &&
        quarkSyncComplete &&
        accountSyncComplete &&
        localSyncComplete &&
        relocationSyncComplete &&
        chapterSyncComplete &&
        remarkSyncComplete;
  }

  Set<(SeriesId, SeriesId)> _privateSeriesLinks(
    Set<SeriesId> hidden,
    Iterable<_NutstoreSnapshot> snapshots,
    Map<String, String> aliases,
  ) {
    if (hidden.isEmpty) return const {};
    final localSeries = <String, SeriesId?>{};
    final links = <(SeriesId, SeriesId)>{};
    for (final snapshot in snapshots) {
      for (final entry in snapshot.library) {
        final peer = entry.series.id;
        final document = entry.document.id.value;
        final aliasedDocument = aliases[document];
        if (aliasedDocument == null && !hidden.contains(peer)) continue;
        final local = aliasedDocument ?? document;
        final series = localSeries.putIfAbsent(
          local,
          () => catalog.summaryForDocument(DocumentId(local))?.series.id,
        );
        if (series == null || series == peer) continue;
        if (aliasedDocument == null &&
            !series.value.startsWith('sync-series-')) {
          continue;
        }
        if (!catalog.acceptsOrganizationDocument(entry.document, aliases)) {
          continue;
        }
        links.add((peer, series));
      }
    }
    return links;
  }

  Future<Uint8List?> _mergePrivateLibrary(
    PrivateLibraryStore privacy,
    WebDavSyncStorage store,
    String ownName,
    List<String> listed,
    Iterable<String> libraryNames,
    CancellationToken token,
  ) async {
    if (privacy.unavailable) {
      throw const FormatException('Local privacy state is unavailable');
    }
    Uint8List? own;
    final incoming = <PrivateLibrarySnapshot>[];
    // Check the source devices directly as well as the directory listing.
    // Folder providers may advertise a newly written file one listing late.
    final expected = listed.toSet();
    for (final name in {
      ...expected,
      ownName,
      for (final name in libraryNames)
        name.replaceFirst(_libraryManifestPrefix, 'manjian-private-library-'),
    }) {
      final bytes = await store.readPrivateLibraryManifest(
        name,
        cancellation: token,
      );
      if (bytes == null) {
        if (expected.contains(name)) {
          throw const FormatException(
            'Could not read a listed privacy snapshot',
          );
        }
        continue;
      }
      incoming.add(PrivateLibrarySnapshot.decode(bytes));
      if (name == ownName) own = bytes;
    }
    token.throwIfCancelled();
    _requirePrivateLibrary(privacy);
    // Apply by stable series ID before notes and books become visible locally.
    privacy.mergeSnapshots(incoming);
    return own;
  }

  Future<void> _publishPrivateLibrary(
    PrivateLibraryStore privacy,
    WebDavSyncStorage store,
    String ownName,
    Uint8List? own,
    CancellationToken token,
  ) async {
    while (true) {
      token.throwIfCancelled();
      _requirePrivateLibrary(privacy);
      final revision = privacy.localRevision;
      final snapshot = privacy.snapshot;
      if (snapshot.isEmpty) return;
      final outgoing = snapshot.encode();
      if (!listEquals(own, outgoing)) {
        await store.writePrivateLibraryManifest(
          ownName,
          outgoing,
          replaceExisting: own != null,
          cancellation: token,
        );
        own = outgoing;
      }
      if (revision == privacy.localRevision) return;
    }
  }

  void _requirePrivateLibrary(PrivateLibraryStore privacy) {
    if (_disposed || !identical(privacy, _privateLibrary)) {
      throw StateError('Privacy store changed during sync');
    }
  }

  static final _libraryManifestPrefix = RegExp(r'^manjian-(?:progress-)?');

  Future<bool> _exchangeReadingData(
    WebDavSyncStorage store,
    List<String> names,
    String ownName,
    CancellationToken token, {
    required bool publish,
  }) async {
    final data = _readingData;
    if (data == null) return true;
    if (names.isEmpty && !data.hasRecords) return true;
    var incoming = ReadingDataVersions.bootstrap(const []);
    final (:ownText, :canPublish, :incomplete) = await _readSidecarManifests(
      names,
      ownName,
      token,
      read: store.readReadingDataManifest,
      decode: EpubStudySyncData.decode,
      collect: (_, rows) {
        // Each device publishes a complete snapshot. Fold it into bounded,
        // immutable state immediately, so repeated mirrored manifests cannot
        // accumulate unbounded duplicate payloads before local preflight.
        incoming = incoming.merge(rows);
        return true;
      },
    );
    token.throwIfCancelled();
    // The UI owner may have changed while a slow provider downloaded files.
    if (!identical(data, _readingData)) return false;
    if (data.merge(incoming.versions)) notesRevision++;
    if (!publish) return !incomplete;
    if (canPublish && (data.hasRecords || ownText != null)) {
      final text = data.encode();
      if (text != ownText) {
        await store.writeReadingDataManifest(
          ownName,
          utf8.encode(text),
          replaceExisting: ownText != null,
          cancellation: token,
        );
      }
    }
    return !incomplete;
  }

  Future<bool> _exchangeRemarks(
    WebDavSyncStorage store,
    List<String> names,
    String ownName,
    String device,
    Map<String, _NutstoreSnapshot> librarySnapshots,
    CancellationToken token, {
    required bool publish,
  }) async {
    // Separate from V2: older clients strictly validate organization fields.
    final organization = catalog.remarkOrganization;
    final local = organization.capture(device, encodeCover: _covers.encode);
    if (names.isEmpty && local.isEmpty) return true;
    final incoming = <OrganizationSnapshot>[];
    final (:ownText, :canPublish, :incomplete) = await _readSidecarManifests(
      names,
      ownName,
      token,
      read: store.readRemarkManifest,
      decode: _decodeRemarkManifest,
      collect: (name, snapshot) {
        final suffix = name.substring('manjian-remarks-'.length);
        final evidence =
            librarySnapshots['manjian-progress-$suffix'] ??
            librarySnapshots['manjian-$suffix'];
        if (evidence == null) return false;
        incoming.add(
          catalog.remapOrganizationIdentities(
            snapshot,
            identityEvidence: evidence.organization,
          ),
        );
        return true;
      },
    );
    token.throwIfCancelled();
    // Edits made while manifests were downloading must get their own revision.
    organization.capture(device, encodeCover: _covers.encode);
    final changes = organization.merge(
      incoming,
      encodeCover: _covers.encode,
      decodeCover: _covers.decode,
    );
    if (changes > 0) {
      libraryRevision++;
      catalog.organizationDidMerge();
      onLibraryMerged?.call();
    }
    if (!publish) return !incomplete;
    final outgoing = organization.capture(device, encodeCover: _covers.encode);
    if (canPublish && (!outgoing.isEmpty || ownText != null)) {
      final text = jsonEncode({'version': 1, 'remarks': outgoing.toJson()});
      if (text != ownText) {
        _decodeRemarkManifest(text);
        await store.writeRemarkManifest(
          ownName,
          utf8.encode(text),
          replaceExisting: ownText != null,
          cancellation: token,
        );
      }
    }
    return !incomplete;
  }

  Future<bool> _exchangeQuarkAccountConfigs(
    WebDavSyncStorage store,
    List<String> names,
    String ownName,
    CancellationToken token, {
    required bool publish,
  }) async {
    if (names.isEmpty && exportQuarkSourceSyncConfigs(accounts).isEmpty) {
      return true;
    }

    final incoming = <List<Object?>>[];
    final (:ownText, :canPublish, :incomplete) = await _readSidecarManifests(
      names,
      ownName,
      token,
      read: store.readQuarkAccountManifest,
      decode: _decodeQuarkAccountManifest,
      collect: (_, rows) {
        incoming.add(rows);
        return true;
      },
    );

    token.throwIfCancelled();
    var merged = 0;
    for (final rows in incoming) {
      merged += mergeQuarkSourceSyncConfigs(accounts, rows);
    }
    if (merged > 0) onAccountsMerged?.call();
    if (!publish) return !incomplete;
    final outgoing = exportQuarkSourceSyncConfigs(accounts);
    if (!canPublish || (outgoing.isEmpty && ownText == null)) {
      return !incomplete;
    }
    final text = jsonEncode({'version': 1, 'accounts': outgoing});
    if (text != ownText) {
      validateQuarkSourceSyncConfigs(outgoing);
      await store.writeQuarkAccountManifest(
        ownName,
        utf8.encode(text),
        replaceExisting: ownText != null,
        cancellation: token,
      );
    }
    return !incomplete;
  }

  Future<_RemoteReferenceExchange> _readReferenceSidecar(
    WebDavSyncStorage store,
    List<String> names,
    String ownName,
    Map<String, _NutstoreSnapshot> snapshots,
    CancellationToken token, {
    bool local = false,
    String provider = 'quark',
  }) async {
    if (names.isEmpty && !catalog.hasRemoteReferences(provider)) {
      return const _RemoteReferenceExchange();
    }
    final incoming = <_NutstoreSnapshot, _ReferenceSnapshot>{};
    final (:ownText, :canPublish, :incomplete) = await _readSidecarManifests(
      names,
      ownName,
      token,
      read: provider == '115'
          ? store.readPan115Manifest
          : (name, {cancellation}) => store.readQuarkManifest(
              name,
              local: local,
              cancellation: cancellation,
            ),
      decode: (text) =>
          _decodeReferenceSidecar(text, provider: provider, local: local),
      collect: (name, snapshot) {
        // The sidecar can lag its device's V2 snapshot after a deletion or
        // interrupted sync. Only use references for that snapshot's books.
        final prefix = local ? 'manjian-quark-local-' : 'manjian-$provider-';
        final owner = snapshots[name.replaceFirst(prefix, 'manjian-progress-')];
        if (owner == null) return true;
        final documents = {
          for (final entry in owner.library) entry.document.id.value,
        };
        incoming[owner] = (
          references: [
            for (final link in snapshot.references)
              if (documents.contains(link.documentId)) link,
          ],
          relocations: [
            for (final relocation in snapshot.relocations)
              if (documents.contains(relocation.documentId.value)) relocation,
          ],
        );
        return true;
      },
    );
    return _RemoteReferenceExchange(
      incoming: incoming,
      ownText: ownText,
      canPublish: canPublish,
      incomplete: incomplete,
    );
  }

  Future<void> _publishReferenceSidecar(
    WebDavSyncStorage store,
    String ownName,
    _ReferenceSnapshot snapshot,
    _RemoteReferenceExchange exchange,
    CancellationToken token, {
    bool local = false,
    String provider = 'quark',
  }) async {
    if (!exchange.canPublish ||
        (snapshot.references.isEmpty &&
            snapshot.relocations.isEmpty &&
            exchange.ownText == null)) {
      return;
    }
    final text = jsonEncode({
      'version': 1,
      'remoteReferences': snapshot.references
          .map((link) => link.toJson())
          .toList(),
      if (provider == 'quark' && !local)
        'relocations': snapshot.relocations
            .map((relocation) => relocation.toJson())
            .toList(),
    });
    if (text == exchange.ownText) return;
    _decodeReferenceSidecar(text, local: local, provider: provider);
    if (provider == '115') {
      await store.writePan115Manifest(
        ownName,
        utf8.encode(text),
        replaceExisting: exchange.ownText != null,
        cancellation: token,
      );
      return;
    }
    await store.writeQuarkManifest(
      ownName,
      utf8.encode(text),
      local: local,
      replaceExisting: exchange.ownText != null,
      cancellation: token,
    );
  }

  Future<_RelocationExchange> _readRemoteRelocations(
    WebDavSyncStorage store,
    List<String> names,
    String ownName,
    CancellationToken token,
  ) async {
    final incoming = <LibraryRemoteRelocation>[];
    if (names.isEmpty && catalog.exportRemoteRelocations().isEmpty) {
      return const _RelocationExchange();
    }
    final (:ownText, :canPublish, :incomplete) = await _readSidecarManifests(
      names,
      ownName,
      token,
      read: store.readRelocationManifest,
      decode: _decodeRelocationManifest,
      collect: (_, entries) {
        incoming.addAll(entries);
        return true;
      },
    );
    return _RelocationExchange(
      incoming: incoming,
      ownText: ownText,
      canPublish: canPublish,
      incomplete: incomplete,
    );
  }

  Future<void> _publishRemoteRelocations(
    WebDavSyncStorage store,
    String ownName,
    _RelocationExchange exchange,
    CancellationToken token,
  ) async {
    if (!exchange.canPublish) return;
    // Export after merging so this device can relay a verified move even
    // after the originating device's snapshot disappears.
    final outgoing = catalog.exportRemoteRelocations();
    if (outgoing.isEmpty && exchange.ownText == null) return;
    final text = jsonEncode({
      'version': 1,
      'relocations': outgoing.map((relocation) => relocation.toJson()).toList(),
    });
    if (text == exchange.ownText) return;
    _decodeRelocationManifest(text);
    await store.writeRelocationManifest(
      ownName,
      utf8.encode(text),
      replaceExisting: exchange.ownText != null,
      cancellation: token,
    );
  }

  Future<bool> _exchangeChapterDirectories(
    WebDavSyncStorage store,
    List<String> names,
    String ownName,
    CancellationToken token, {
    required List<String> editorialNames,
    required String ownEditorialName,
    required bool publish,
  }) async {
    // Both existing formats are strict: the V2 library manifest and the
    // six-element chapter tuples must remain readable by older clients. The
    // optional edit companion uses this same worker, identity and merge path.
    if (names.isEmpty &&
        editorialNames.isEmpty &&
        catalog.exportChapterDirectories().isEmpty) {
      return true;
    }
    final incoming = <LibraryChapterDirectory>[];
    bool collectDirectories(String _, List<LibraryChapterDirectory> entries) {
      incoming.addAll(entries);
      return true;
    }

    final legacy = await _readSidecarManifests(
      names,
      ownName,
      token,
      read: store.readChapterManifest,
      decode: _decodeChapterManifest,
      collect: collectDirectories,
      tolerateMissing: true,
    );
    final edits = await _readSidecarManifests(
      editorialNames,
      ownEditorialName,
      token,
      read: store.readChapterEditsManifest,
      decode: _decodeChapterEditsManifest,
      collect: collectDirectories,
      tolerateMissing: true,
    );
    token.throwIfCancelled();
    if (incoming.isNotEmpty && catalog.mergeChapterDirectories(incoming) > 0) {
      libraryRevision++;
      catalog.organizationDidMerge();
    }
    final outgoing = catalog.exportChapterDirectories();
    if (publish &&
        legacy.canPublish &&
        (outgoing.isNotEmpty || legacy.ownText != null)) {
      final text = jsonEncode({
        'version': 1,
        'directories': outgoing.map((directory) => directory.toJson()).toList(),
      });
      if (text != legacy.ownText) {
        _decodeChapterManifest(text);
        await store.writeChapterManifest(
          ownName,
          utf8.encode(text),
          replaceExisting: legacy.ownText != null,
          cancellation: token,
        );
      }
    }
    final editorial = [
      for (final directory in outgoing) ?directory.toEditorialJson(),
    ];
    if (publish &&
        edits.canPublish &&
        (editorial.isNotEmpty || edits.ownText != null)) {
      final text = jsonEncode({'version': 1, 'directories': editorial});
      if (text != edits.ownText) {
        _decodeChapterEditsManifest(text);
        await store.writeChapterEditsManifest(
          ownEditorialName,
          utf8.encode(text),
          replaceExisting: edits.ownText != null,
          cancellation: token,
        );
      }
    }
    if (outgoing.any(
      (directory) => directory.editorial?.hasConflicts == true,
    )) {
      final warning = tr('检测到目录或资料的并发修订，已保留各版本，请在「整理资料与目录」中比较并确认。');
      message = message == null ? warning : '$message\n$warning';
    }
    return !legacy.incomplete && !edits.incomplete;
  }

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  @override
  void dispose() {
    _disposed = true;
    _syncStorage = null;
    _readingData?.removeListener(_readingDataChanged);
    _privateLibrary?.removeListener(_privateLibraryChanged);
    _privateLibrary = null;
    unawaited(_personalDataChanges?.cancel());
    _readingData = null;
    _operation?.cancel();
    _outbound?.cancel();
    _poll?.cancel();
    if (notes.store.onChanged == schedule) notes.store.onChanged = null;
    unawaited(_changes.cancel());
    unawaited(_chapterChanges.cancel());
    super.dispose();
  }
}

// A rejected peer sidecar leaves its exchange incomplete. A rejected own
// sidecar also blocks publication so it can be recovered without overwriting it.
Future<({String? ownText, bool canPublish, bool incomplete})>
_readSidecarManifests<T>(
  List<String> listed,
  String ownName,
  CancellationToken token, {
  required Future<Uint8List?> Function(
    String name, {
    CancellationToken? cancellation,
  })
  read,
  required T Function(String text) decode,
  required bool Function(String name, T value) collect,
  bool tolerateMissing = false,
}) async {
  String? ownText;
  var canPublish = true;
  var incomplete = false;

  void reject(String name) {
    incomplete = true;
    if (name == ownName) canPublish = false;
  }

  for (final name in {...listed, ownName}) {
    try {
      final bytes = await read(name, cancellation: token);
      if (bytes == null) {
        if (!tolerateMissing && listed.contains(name)) reject(name);
        continue;
      }
      final text = utf8.decode(bytes);
      final value = decode(text);
      if (name == ownName) ownText = text;
      if (!collect(name, value)) reject(name);
    } on FormatException {
      reject(name);
    } on SourceException catch (error) {
      if (_isForbidden(error)) rethrow;
      token.throwIfCancelled();
      reject(name);
    }
  }
  return (ownText: ownText, canPublish: canPublish, incomplete: incomplete);
}

bool _isForbidden(Object error) =>
    error is SourceException && error.kind == SourceErrorKind.forbidden;

bool _v2RemoteProvider(String provider) =>
    provider == 'baidu' || provider == 'onedrive';

OrganizationSnapshot _decodeRemarkManifest(String text) {
  final value = jsonDecode(text);
  if (value
      case final Map<String, Object?> object &&
          {'version': 1, 'remarks': final List<Object?> remarks}
      when object.length == 2) {
    return OrganizationSnapshot.fromJson(remarks, remarks: true);
  }
  throw const FormatException('Invalid library remarks manifest');
}

List<Object?> _decodeQuarkAccountManifest(String text) {
  final payload = jsonDecode(text);
  if (payload
      case final Map<String, Object?> object &&
          {'version': 1, 'accounts': final List<Object?> rows}
      when object.length == 2) {
    validateQuarkSourceSyncConfigs(rows);
    return rows;
  }
  throw const FormatException('Invalid Quark account manifest');
}

typedef _ReferenceSnapshot = ({
  List<LibraryRemoteReference> references,
  List<LibraryRemoteRelocation> relocations,
});

class _RemoteReferenceExchange {
  const _RemoteReferenceExchange({
    this.incoming = const {},
    this.ownText,
    this.canPublish = true,
    this.incomplete = false,
  });

  final Map<_NutstoreSnapshot, _ReferenceSnapshot> incoming;
  final String? ownText;
  final bool canPublish, incomplete;
}

_ReferenceSnapshot _decodeReferenceSidecar(
  String text, {
  required String provider,
  bool local = false,
}) {
  final payload = jsonDecode(text);
  final supportsMoves = provider == 'quark' && !local;
  if (payload
      case final Map<String, Object?> object &&
          {'version': 1, 'remoteReferences': final List<Object?> references}
      when object.length == (supportsMoves ? 3 : 2)) {
    final relocations = supportsMoves
        ? object['relocations']
        : const <Object?>[];
    if (relocations is! List<Object?>) {
      throw const FormatException('Invalid remote reference manifest');
    }
    final links = [
      for (final row in references)
        LibraryRemoteReference.fromJson(row, allowQuarkLocal: local),
    ];
    final moves = [
      for (final row in relocations)
        LibraryRemoteRelocation.fromJson(row, provider: 'quark'),
    ];
    if (links.every(
          (link) => link.provider == provider && link.isQuarkLocal == local,
        ) &&
        links.map((link) => link.boundId).toSet().length == links.length &&
        moves.map((move) => move.id).toSet().length == moves.length) {
      return (references: links, relocations: moves);
    }
  }
  throw const FormatException('Invalid remote reference manifest');
}

class _RelocationExchange {
  const _RelocationExchange({
    this.incoming = const [],
    this.ownText,
    this.canPublish = true,
    this.incomplete = false,
  });

  final List<LibraryRemoteRelocation> incoming;
  final String? ownText;
  final bool canPublish;
  final bool incomplete;
}

List<LibraryRemoteRelocation> _decodeRelocationManifest(String text) {
  final payload = jsonDecode(text);
  if (payload
      case final Map<String, Object?> object &&
          {'version': 1, 'relocations': final List<Object?> relocations}
      when object.length == 2) {
    final result = relocations.map(LibraryRemoteRelocation.fromJson).toList();
    if (result.map((relocation) => relocation.id).toSet().length ==
        result.length) {
      return result;
    }
  }
  throw const FormatException('Invalid remote relocation manifest');
}

List<LibraryChapterDirectory> _decodeChapterManifest(String text) {
  final payload = jsonDecode(text);
  if (payload
      case final Map<String, Object?> object &&
          {'version': 1, 'directories': final List<Object?> directories}
      when object.length == 2) {
    final result = directories.map(LibraryChapterDirectory.fromJson).toList();
    if (result.map((directory) => directory.documentId).toSet().length ==
        result.length) {
      return result;
    }
  }
  throw const FormatException('Invalid chapter directory manifest');
}

List<LibraryChapterDirectory> _decodeChapterEditsManifest(String text) {
  final payload = jsonDecode(text);
  if (payload
      case final Map<String, Object?> object &&
          {'version': 1, 'directories': final List<Object?> directories}
      when object.length == 2) {
    final result = directories
        .map(LibraryChapterDirectory.fromEditorialJson)
        .toList();
    if (result.every((directory) => directory.editorial!.heads.isNotEmpty) &&
        result.map((directory) => directory.documentId).toSet().length ==
            result.length) {
      return result;
    }
  }
  throw const FormatException('Invalid chapter edits manifest');
}

Uint8List? _encodeChangedLibraryManifest(
  ({
    ({
      Map<ProgressSyncIdentity, ProgressSyncValue> progress,
      List<LibraryEntry> entries,
      List<DocumentId> deleted,
    })
    reading,
    OrganizationSnapshot organization,
    List<LibraryRemoteReference> references,
    NotesSyncManifest notes,
    List<Map<String, Object?>> accounts,
    String? previous,
  })
  snapshot,
) {
  final text = jsonEncode({
    'version': snapshot.notes.version,
    'organization': snapshot.organization.toJson(),
    'remoteReferences': [
      for (final link in snapshot.references)
        if (_v2RemoteProvider(link.provider)) link.toJson(),
    ],
    'notes': snapshot.notes.toJson(),
    'reading': encodeReadingSyncPayload(snapshot.reading.progress, {
      'library': encodeLibraryEntries(snapshot.reading.entries),
      'libraryDeleted': encodeLibraryDeletions(snapshot.reading.deleted),
    }),
    'accounts': snapshot.accounts,
  });
  if (text == snapshot.previous) return null;
  _NutstoreSnapshot.decode(text);
  return utf8.encode(text);
}

class _NutstoreSnapshot {
  const _NutstoreSnapshot(
    this.notes,
    this.progress,
    this.library,
    this.libraryDeleted,
    this.accounts,
    this.organization,
    this.remoteReferences,
  );
  final OrganizationSnapshot organization;
  final List<LibraryRemoteReference> remoteReferences;
  final NotesSyncManifest notes;
  final Map<ProgressSyncIdentity, ProgressSyncValue> progress;
  final List<LibraryEntry> library;
  final List<DocumentId> libraryDeleted;
  final List<Object?> accounts;

  factory _NutstoreSnapshot.decode(String text) {
    final payload = jsonDecode(text);
    if (payload
        case final Map<String, Object?> object &&
            {
              'version': final int version,
              'notes': final Map<String, Object?> notes,
              'reading': final Map<String, Object?> reading,
              'accounts': final List<Object?> accounts,
            }
        when version == 1 && object.length == 4 ||
            (version >= 2 && version <= 4) &&
                object.length == 6 &&
                object['remoteReferences'] is List<Object?>) {
      final organization = version == 1
          ? const OrganizationSnapshot.empty()
          : OrganizationSnapshot.fromJson(object['organization']);
      final library = decodeReadingSyncPayload(reading);
      validateSourceSyncConfigs(accounts);
      final references = version == 1
          ? <LibraryRemoteReference>[]
          : [
              for (final raw in object['remoteReferences'] as List<Object?>)
                LibraryRemoteReference.fromJson(raw),
            ];
      final ids = library.library
          .map((entry) => entry.document.id.value)
          .toSet();
      if (references.any(
        (reference) => !_v2RemoteProvider(reference.provider),
      )) {
        throw const FormatException('Unknown V2 remote reference provider');
      }
      if (references.any((reference) => !ids.contains(reference.documentId))) {
        throw const FormatException(
          'Remote reference without a library document',
        );
      }
      return _NutstoreSnapshot(
        NotesSyncManifest.fromJson(notes, expectedVersion: version),
        library.progress,
        library.library,
        library.libraryDeleted,
        accounts,
        organization,
        references,
      );
    }
    throw const FormatException('Unknown Nutstore sync snapshot');
  }
}

/// Use the same readiness test when presenting a shortcut and invoking it.
/// An existing target can remain configured after its account disconnects.
extension NutstoreSyncActions on NutstoreSyncController {
  bool get canSyncNow {
    final current = target;
    return !busy && current != null && canChooseFolder(current.sourceId);
  }
}
