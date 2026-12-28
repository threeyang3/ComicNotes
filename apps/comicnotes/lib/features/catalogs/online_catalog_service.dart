import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:crypto/crypto.dart';

import '../offline/download_queue.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'cloud_series_import.dart';

/// A binding only; construction performs no network or credential reads.
/// The normal document opener remains responsible for local replicas and the
/// shared persistent Range cache. Catalog discovery is deliberately separate.
class OnlineCatalogService {
  OnlineCatalogService({
    required this.catalog,
    required this.documents,
    required this.registry,
    required this.opener,
    required this.downloadQueue,
    required this.readSecret,
    required this.writeSecret,
    required this.deleteSecret,
    this.readManjianBearerToken,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const builtinCloudConnectionId = 'manjian-cloud-opds';
  static const builtinCloudAccountScope = 'manjian:bearer';

  final SqliteLibraryCatalog catalog;
  final SqliteDocumentStore documents;
  final SourceRegistry registry;
  final OpenDocumentUseCase opener;
  final DownloadQueue downloadQueue;
  final Future<String?> Function(String) readSecret;
  final Future<void> Function(String, String) writeSecret;
  final Future<void> Function(String) deleteSecret;
  final FutureOr<String?> Function()? readManjianBearerToken;
  // A saved catalog ID alone cannot authorize an account token. The signed-in
  // account must first confirm its own server for this application session.
  Uri? _cloudCatalog;
  final DateTime Function() _now;
  final _sessions = <String, SourceSession>{};
  final _generations = <String, int>{};
  final _vaultQueues = <String, CommitQueue>{};
  final _preparationQueues = <String, CommitQueue>{};
  final _preparing = <String, Future<CatalogResource>>{};
  final _preparedObservations =
      <
        DocumentId,
        ({
          String connectionId,
          int generation,
          CatalogEntry entry,
          DateTime observedAt,
        })
      >{};
  final _access = <String, ({CatalogEntry entry, DateTime? observedAt})>{};
  final _accessRefreshes = <String, _CatalogAccessRefresh>{};
  int _runningAccessRefreshes = 0;
  static const _accessLifetime = Duration(seconds: 30);
  bool _disposed = false;
  SqliteCatalogStore get store => catalog.onlineCatalogs;

  static final _environments = Expando<OnlineCatalogService>();
  static OnlineCatalogService? maybeOf(LibraryCatalog catalog) =>
      _environments[catalog];
  void attach() {
    _checkAlive();
    _environments[catalog] = this;
    store.backfillSyncFeedUris = _backfillSyncFeedUris;
    // Restore only lazy registry bindings, so an explicitly resumed download
    // does not require visiting the browser first. _activate performs no
    // credential reads, creates no HTTP client and starts no queue work.
    for (final connection in store.connections) {
      if (isBuiltinCloudConnection(connection.id)) continue;
      if (store.isConnected(connection.id)) _activate(connection);
    }
  }

  /// Existing document opens pay only this prefix check, no extra SQL or I/O.
  bool ownsDocument(DocumentId id) => id.value.startsWith('opds-');

  static bool isBuiltinCloudConnection(String connectionId) =>
      connectionId == builtinCloudConnectionId;

  bool isReadOnlyMetadataDocument(DocumentId id) =>
      ownsDocument(id) &&
      store.resourceForDocument(id)?.connectionId == builtinCloudConnectionId;

  CatalogConnection? syncBuiltinCloudConnection({
    required bool signedIn,
    required String origin,
  }) {
    if (_disposed) return null;
    final base = signedIn ? Uri.tryParse(origin.trim()) : null;
    final existing = store.connectionById(builtinCloudConnectionId);
    if (base != null &&
        base.scheme == 'https' &&
        base.host.isNotEmpty &&
        base.userInfo.isEmpty &&
        !base.hasQuery &&
        !base.hasFragment &&
        (base.path.isEmpty || base.path == '/') &&
        (existing == null ||
            (existing.uri == base.resolve('/v1/opds/catalog') &&
                existing.accountScope == builtinCloudAccountScope))) {
      final connection = CatalogConnection(
        id: builtinCloudConnectionId,
        name: tr('漫笺云端漫画库'),
        uri: base.resolve('/v1/opds/catalog'),
        accountScope: builtinCloudAccountScope,
        allowInsecureHttp: false,
      );
      if (existing == null ||
          existing.name != connection.name ||
          existing.allowInsecureHttp ||
          !store.isConnected(connection.id)) {
        store.saveConnection(connection, connected: true);
      }
      _cloudCatalog = connection.uri;
      _activate(connection);
      return connection;
    }
    _cloudCatalog = null;
    if (existing != null && store.isConnected(builtinCloudConnectionId)) {
      store.disconnect(builtinCloudConnectionId);
    }
    if (_sessions.containsKey(builtinCloudConnectionId)) {
      _revoke(builtinCloudConnectionId);
    }
    return null;
  }

  static String _digest(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static String accountScope(String username) =>
      username.isEmpty ? 'anonymous' : 'basic:${_digest(username)}';
  static SourceId sourceId(String connectionId) =>
      SourceId('opds-source-$connectionId');
  String _credentialsKey(CatalogConnection connection) =>
      'comicnotes/opds/v1/${connection.id}/${_digest(connection.accountScope)}/auth';
  String _accessKey(String connectionId, String entryId) =>
      'comicnotes/opds/v1/$connectionId/entries/${_digest(entryId)}';
  CommitQueue _vault(String connectionId) =>
      _vaultQueues.putIfAbsent(connectionId, CommitQueue.new);
  void _checkAlive() {
    if (_disposed) {
      throw CatalogException(
        kind: CatalogErrorKind.cancelled,
        message: tr('在线书库会话已关闭。'),
      );
    }
  }

  void _checkGeneration(String connectionId, int generation) {
    _checkAlive();
    if ((_generations[connectionId] ?? 0) != generation) {
      throw CatalogException(
        kind: CatalogErrorKind.cancelled,
        message: tr('连接状态已变化，请重新操作。'),
      );
    }
  }

  /// HTTP consent is connection-specific. Query-bearing connection URLs are
  /// declined because tokens cannot be safely distinguished from public query
  /// parameters; discovered URLs are kept intact in protected access snapshots.
  void validateConnection(CatalogConnection connection) {
    _checkAlive();
    if (connection.id.isEmpty ||
        connection.name.trim().isEmpty ||
        connection.name.length > 120 ||
        connection.uri.hasQuery) {
      throw CatalogException(
        kind: CatalogErrorKind.unsafeUrl,
        message: tr('请填写名称和不含查询参数的 OPDS 地址；账号密码单独保存。'),
      );
    }
    CatalogHttpClient(connection: connection).dispose();
  }

  Future<void> saveConnection(
    CatalogConnection connection, {
    required String username,
    required String password,
  }) async {
    validateConnection(connection);
    if (isBuiltinCloudConnection(connection.id) ||
        username.contains(':') ||
        username.contains('\n') ||
        username.contains('\r') ||
        accountScope(username) != connection.accountScope) {
      throw CatalogException(
        kind: CatalogErrorKind.unsafeUrl,
        message: tr('账号范围不一致；更换账号请添加新的连接。'),
      );
    }
    final previous = store.connectionById(connection.id);
    if (previous != null &&
        (previous.uri != connection.uri ||
            previous.accountScope != connection.accountScope)) {
      throw CatalogException(
        kind: CatalogErrorKind.unsafeUrl,
        message: tr('地址或账号改变时请新建连接，保留原来的阅读记录。'),
      );
    }
    if (username.isNotEmpty && password.isEmpty) {
      throw CatalogException(
        kind: CatalogErrorKind.unauthorized,
        message: tr('请填写密码；密码只保存在系统安全存储中。'),
      );
    }
    if (previous != null) store.disconnect(connection.id);
    _revoke(connection.id);
    final generation = _generations[connection.id]!;
    await _vault(connection.id).run(() async {
      _checkGeneration(connection.id, generation);
      if (username.isEmpty) {
        if (previous != null) await deleteSecret(_credentialsKey(connection));
      } else {
        await writeSecret(
          _credentialsKey(connection),
          jsonEncode({'username': username, 'password': password}),
        );
      }
      if (generation != _generations[connection.id]) {
        // Serialized with newer writes: this cannot erase a newer login.
        await deleteSecret(_credentialsKey(connection));
        _checkGeneration(connection.id, generation);
      }
      try {
        store.saveConnection(connection);
      } catch (_) {
        // A failed first connection has no database owner through which its
        // credential could later be removed. This queue still precedes any
        // newer login, so cleanup cannot delete a later successful write.
        if (previous == null && username.isNotEmpty) {
          await deleteSecret(_credentialsKey(connection));
        }
        rethrow;
      }
    });
  }

  void renameConnection(CatalogConnection connection, String name) {
    final current = _currentConnection(connection);
    final renamed = CatalogConnection(
      id: connection.id,
      name: name.trim(),
      uri: connection.uri,
      accountScope: connection.accountScope,
      allowInsecureHttp: current.allowInsecureHttp,
    );
    validateConnection(renamed);
    store.saveConnection(renamed, connected: store.isConnected(connection.id));
  }

  Future<void> disconnect(CatalogConnection connection) async {
    _checkAlive();
    // Revoke before awaiting Keychain so late responses cannot re-enter this
    // connection, even if the OS temporarily denies credential deletion.
    store.disconnect(connection.id);
    _revoke(connection.id);
    await _vault(connection.id).run(() async {
      await deleteSecret(_credentialsKey(connection));
      var offset = 0;
      while (true) {
        final saved = store.savedEntries(
          connectionId: connection.id,
          limit: 80,
          offset: offset,
        );
        for (final entry in saved) {
          await deleteSecret(_accessKey(connection.id, entry.entryId));
        }
        if (saved.length < 80) break;
        offset += saved.length;
      }
    });
  }

  final _cloudCovers = <Uri, _CloudCoverIndex>{};

  int collectCloudSeries(
    CatalogConnection connection,
    CatalogEntry series,
    List<CatalogEntry> volumes, {
    required bool Function(SeriesId)? isSeriesVisible,
  }) {
    _activate(connection).check();
    return _collectCloudSeries(connection, series, volumes, isSeriesVisible);
  }

  void _revoke(String connectionId) {
    if (isBuiltinCloudConnection(connectionId)) _cloudCovers.clear();
    _generations[connectionId] = (_generations[connectionId] ?? 0) + 1;
    _sessions.remove(connectionId)?.revoke();
    registry.unregister(sourceId(connectionId));
    _access.removeWhere((key, _) => key.startsWith('$connectionId\u0000'));
    _accessRefreshes.removeWhere((key, refresh) {
      if (!key.startsWith('$connectionId\u0000')) return false;
      refresh.cancel();
      return true;
    });
    _preparedObservations.removeWhere(
      (_, value) => value.connectionId == connectionId,
    );
  }

  CatalogConnection _currentConnection(CatalogConnection connection) {
    _checkAlive();
    final current = store.connectionById(connection.id);
    if (current == null ||
        current.uri != connection.uri ||
        current.accountScope != connection.accountScope ||
        current.allowInsecureHttp != connection.allowInsecureHttp) {
      throw CatalogException(
        kind: CatalogErrorKind.cancelled,
        message: tr('连接配置已变化，请重新选择当前连接。'),
      );
    }
    return current;
  }

  SourceSession _activate(CatalogConnection connection) {
    _currentConnection(connection);
    if (!store.isConnected(connection.id) ||
        (isBuiltinCloudConnection(connection.id) &&
            (connection.uri != _cloudCatalog ||
                connection.accountScope != builtinCloudAccountScope ||
                connection.allowInsecureHttp))) {
      throw CatalogException(
        kind: CatalogErrorKind.unauthorized,
        message: tr('连接已断开。请重新连接原账号；个人记录仍然保留。'),
      );
    }
    final existing = _sessions[connection.id];
    if (existing?.active == true) return existing!;
    final session = SourceSession();
    _sessions[connection.id] = session;
    registry.register(
      CatalogFileStorageSource(
        id: sourceId(connection.id),
        displayName: connection.name,
        session: session,
        createClient: () => _client(connection),
        resolve: (locator) => _resolveFile(connection, session, locator),
        resolveCancellable: (locator, cancellation) =>
            _resolveFile(connection, session, locator, cancellation),
      ),
    );
    return session;
  }

  Future<CatalogFileResource> _resolveFile(
    CatalogConnection connection,
    SourceSession session,
    SourceLocator locator, [
    CancellationToken? cancellation,
  ]) async {
    cancellation?.throwIfCancelled();
    session.check();
    final resource = store.resourceForDocument(DocumentId(locator.value));
    if (resource == null || resource.connectionId != connection.id) {
      throw CatalogException(
        kind: CatalogErrorKind.notFound,
        message: tr('在线文件绑定不可用，原记录仍保留。'),
      );
    }
    _requireCurrentResource(resource);
    final entry = await _freshFileAccess(
      connection,
      resource.entryId,
      cancellation: cancellation,
    );
    cancellation?.throwIfCancelled();
    session.check();
    _requireCurrentResource(resource);
    final choice = choices(
      entry,
    ).where((choice) => choice.resourceKey == resource.resourceKey).firstOrNull;
    if (choice?.link == null) {
      throw CatalogException(
        kind: CatalogErrorKind.unavailable,
        message: tr('原来选定的文件入口已不可用，请刷新条目后核对。'),
      );
    }
    return CatalogFileResource(
      uri: choice!.link!.uri,
      name: '${entry.title}.${choice.format.name}',
      mediaType: choice.link!.mediaType,
    );
  }

  CatalogHttpClient _client(
    CatalogConnection connection, {
    void Function(Future<String?>)? onAuthorizationRead,
  }) {
    final isBuiltinCloud = isBuiltinCloudConnection(connection.id);
    final generation = _generations[connection.id] ?? 0;
    Future<String?>? cachedAuthorization;
    Future<String?> authorization() async {
      if (isBuiltinCloud) {
        _checkGeneration(connection.id, generation);
        final token = await readManjianBearerToken?.call();
        _checkGeneration(connection.id, generation);
        if (token == null || token.isEmpty) {
          throw CatalogException(
            kind: CatalogErrorKind.unauthorized,
            message: tr('请先登录漫笺账号以访问云端漫画库。'),
          );
        }
        return 'Bearer $token';
      }
      if (connection.accountScope == 'anonymous') return null;
      final encoded = await readSecret(_credentialsKey(connection));
      if (encoded == null) {
        throw CatalogException(
          kind: CatalogErrorKind.unauthorized,
          message: tr('请重新输入此连接的用户名和密码。'),
        );
      }
      late final Map json;
      try {
        json = jsonDecode(encoded) as Map;
      } catch (_) {
        throw CatalogException(
          kind: CatalogErrorKind.unauthorized,
          message: tr('保存的凭据无法读取，请重新连接。'),
        );
      }
      final username = json['username'];
      final password = json['password'];
      if (username is! String ||
          password is! String ||
          username.contains(':') ||
          username.contains('\r') ||
          username.contains('\n')) {
        throw CatalogException(
          kind: CatalogErrorKind.unauthorized,
          message: tr('保存的凭据无法读取，请重新连接。'),
        );
      }
      if (accountScope(username) != connection.accountScope) {
        throw CatalogException(
          kind: CatalogErrorKind.unauthorized,
          message: tr('保存的账号与连接不一致，请重新连接。'),
        );
      }
      return 'Basic ${base64Encode(utf8.encode('$username:$password'))}';
    }

    return CatalogHttpClient(
      connection: connection,
      allowTrustedBaiduRedirect: isBuiltinCloud,
      authorizationProvider: () {
        final cached = cachedAuthorization;
        if (cached != null) return cached;
        final pending = authorization();
        // Only user-configured OPDS credentials require a vault read. Cloud
        // tokens live in memory and may rotate while a browser stays open.
        if (!isBuiltinCloud) cachedAuthorization = pending;
        onAuthorizationRead?.call(pending);
        return pending;
      },
    );
  }

  CatalogBrowserSession browser(CatalogConnection connection) {
    final session = _activate(connection);
    final http = _client(connection);
    final remove = session.cancellation.onCancel(http.dispose);
    return CatalogBrowserSession(connection, http, remove);
  }

  // Older releases retained the observed feed page only in the protected
  // access snapshot. Recover one bounded batch at sync time. The store checks
  // the origin and strips ineligible locations before persisting any hint.
  // Never read the login record, start a session or contact the server here.
  Future<void> _backfillSyncFeedUris({required void Function() guard}) async {
    guard();
    if (_disposed) return;
    for (final (connectionId, entryId) in store.pendingSyncFeedUris(
      limit: 24,
    )) {
      guard();
      if (_disposed) return;
      if (!store.isConnected(connectionId)) continue;
      final generation = _generations[connectionId];
      Uri? source;
      try {
        final raw = await readSecret(_accessKey(connectionId, entryId));
        if (raw != null && utf8.encode(raw).length <= 128 * 1024) {
          if (jsonDecode(raw) case {
            'id': final String id,
            'identityIsStable': true,
            'sourceUri': final String uri,
          } when id == entryId) {
            source = Uri.tryParse(uri);
          }
        }
      } on FormatException {
        // Corrupted protected metadata is not a reason to lose the book.
      } on Exception {
        // A locked credential store can be retried by a later sync.
        guard();
        return;
      }
      guard();
      if (_disposed) return;
      if (_generations[connectionId] == generation &&
          store.isConnected(connectionId)) {
        store.saveSyncFeedUri(connectionId, entryId, source);
      }
    }
  }

  void _cacheAccess(
    String connectionId,
    CatalogEntry entry, {
    DateTime? observedAt,
  }) {
    final key = '$connectionId\u0000${entry.id}';
    _access.remove(key);
    _access[key] = (entry: entry, observedAt: observedAt);
    while (_access.length > 24) {
      _access.remove(_access.keys.first);
    }
  }

  Future<CatalogEntry> _freshFileAccess(
    CatalogConnection connection,
    String entryId, {
    CancellationToken? cancellation,
  }) {
    cancellation?.throwIfCancelled();
    final key = '${connection.id}\u0000$entryId';
    final cached = _access[key];
    final observedAt = cached?.observedAt;
    if (observedAt != null) {
      final age = _now().difference(observedAt);
      if (!age.isNegative && age < _accessLifetime) {
        return Future.value(cached!.entry);
      }
    }
    // HEAD, Range and full GET share one recent observation. Reading a saved
    // Keychain snapshot does not renew its age, nor does merely resolving it.
    return refreshAccessEntry(connection, entryId, cancellation: cancellation);
  }

  Future<CatalogSavedEntry> remember(
    CatalogConnection connection,
    CatalogEntry entry, {
    bool? favorite,
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final session = _activate(connection);
    final generation = _generations[connection.id] ?? 0;
    if (entry.id.isEmpty ||
        entry.id.length > 8192 ||
        entry.title.length > 4096) {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('条目标识或标题超出保存限制。'),
      );
    }
    final snapshot = jsonEncode(entry.toJson());
    if (utf8.encode(snapshot).length > 128 * 1024) {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('条目资料过大，未保存不受限的来源快照。'),
      );
    }
    final key = _accessKey(connection.id, entry.id);
    return _vault(connection.id).run(() async {
      // Cancelled observations never begin a delayed vault write.
      // A vault/metadata commit already in progress remains atomic. Explicit
      // favorite/prepare actions keep their existing uncancelled semantics.
      cancellation?.throwIfCancelled();
      session.check();
      _checkGeneration(connection.id, generation);
      final existed = store.savedEntry(connection.id, entry.id) != null;
      await writeSecret(key, snapshot);
      if (!session.active || generation != (_generations[connection.id] ?? 0)) {
        await deleteSecret(key);
        session.check();
        _checkGeneration(connection.id, generation);
      }
      try {
        // The store projects display metadata and a safe feed locator. The
        // links themselves remain exclusively in the vault and memory.
        final saved = store.remember(connection, entry, favorite: favorite);
        _cacheAccess(connection.id, entry, observedAt: _now());
        return saved;
      } catch (_) {
        // A failed first retention must not leave an unindexed access secret.
        // Existing records still own their protected access material.
        if (!existed) await deleteSecret(key);
        rethrow;
      }
    });
  }

  Future<CatalogEntry> accessEntry(
    CatalogConnection connection,
    String entryId, {
    CancellationToken? cancellation,
  }) => _accessEntry(connection, entryId, cancellation: cancellation);

  Future<CatalogEntry> _accessEntry(
    CatalogConnection connection,
    String entryId, {
    CancellationToken? cancellation,
    bool allowFeedRecovery = false,
  }) async {
    cancellation?.throwIfCancelled();
    final session = _activate(connection);
    final cached = _access['${connection.id}\u0000$entryId'];
    if (cached != null) return cached.entry;
    final encoded = await readSecret(_accessKey(connection.id, entryId));
    cancellation?.throwIfCancelled();
    session.check();
    if (encoded == null) {
      if (allowFeedRecovery) {
        // A new device receives metadata, never an access snapshot. Only
        // refreshAccessEntry can use this seed and must find the exact Atom ID
        // before caching the freshly issued links. Legacy rows can also be
        // recovered if that ID is present in the connection's root feed.
        final saved = store.savedEntry(connection.id, entryId);
        if (saved != null && saved.entry.identityIsStable) {
          return CatalogEntry(
            id: entryId,
            title: saved.entry.title,
            sourceUri:
                store.syncFeedUri(connection.id, entryId) ?? connection.uri,
          );
        }
      }
      throw CatalogException(
        kind: CatalogErrorKind.unavailable,
        message: tr('阅读入口需要重新获取。请浏览原书库并打开同一条目，已有记录会保留。'),
      );
    }
    late final CatalogEntry entry;
    try {
      if (utf8.encode(encoded).length > 128 * 1024) {
        throw const FormatException();
      }
      entry = CatalogEntry.fromJson(
        Map<String, dynamic>.from(jsonDecode(encoded) as Map),
      );
    } catch (_) {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('保存的阅读入口无法读取，请从原目录重新打开。'),
      );
    }
    if (entry.id != entryId) {
      throw CatalogException(
        kind: CatalogErrorKind.invalidResponse,
        message: tr('保存的访问入口不匹配，未打开其他漫画。'),
      );
    }
    _cacheAccess(connection.id, entry);
    return entry;
  }

  /// Refresh one explicitly known entry or its original feed page. There is
  /// never a recursive scan, next-page loop, or lookup by title. Access URLs
  /// remain protected and observations never rewrite a document's page map.
  Future<CatalogEntry> refreshAccessEntry(
    CatalogConnection connection,
    String entryId, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    _activate(connection);
    final key = '${connection.id}\u0000$entryId';
    var task = _accessRefreshes[key];
    if (task?.cancelled == true) {
      _accessRefreshes.remove(key);
      task = null;
    }
    if (task == null) {
      // Cancelled requests can still be waiting on a platform read or leaving
      // a vault commit. Keep them counted even if a retry replaces the key.
      if (_runningAccessRefreshes >= 24) {
        throw CatalogException(
          kind: CatalogErrorKind.unavailable,
          message: tr('正在刷新的阅读入口过多，请稍后重试。'),
        );
      }
      _runningAccessRefreshes++;
      Future<void>? pendingProtectedRead;
      task = _CatalogAccessRefresh(
        (owner) => _refreshAccessEntry(
          connection,
          entryId,
          cancellation: owner,
          onProtectedRead: (read) {
            // Snapshot and credential reads are sequential. Cancellation cannot
            // interrupt the current native read, so retain its slot separately
            // from the caller's timely cancellation or HTTP failure.
            pendingProtectedRead = read.then<void>(
              (_) {},
              onError: (Object _) {},
            );
          },
        ),
        (completed) {
          if (identical(_accessRefreshes[key], completed)) {
            _accessRefreshes.remove(key);
          }
          if (pendingProtectedRead case final pending?) {
            unawaited(
              pending.whenComplete(() {
                _runningAccessRefreshes--;
              }),
            );
          } else {
            _runningAccessRefreshes--;
          }
        },
      );
      _accessRefreshes[key] = task;
    }
    return task.wait(cancellation);
  }

  Future<CatalogEntry> _refreshAccessEntry(
    CatalogConnection connection,
    String entryId, {
    required CancellationToken cancellation,
    required void Function(Future<Object?>) onProtectedRead,
  }) async {
    final session = _activate(connection);
    final generation = _generations[connection.id] ?? 0;
    final operation = CancellationController();
    final stopSession = session.cancellation.onCancel(operation.cancel);
    final stopCaller = cancellation.onCancel(operation.cancel);
    CatalogHttpClient? http;
    try {
      final snapshot = _accessEntry(
        connection,
        entryId,
        cancellation: operation.token,
        allowFeedRecovery: true,
      );
      onProtectedRead(snapshot);
      final previous = await operation.token.wait(snapshot);
      operation.token.throwIfCancelled();
      session.check();
      _checkGeneration(connection.id, generation);
      http = _client(connection, onAuthorizationRead: onProtectedRead);
      final client = OpdsCatalogClient(http);
      late final CatalogEntry fresh;
      // Re-request signed detail links from the original directory when
      // possible. A previously granted link may already have expired.
      final feedUri = previous.detailUri?.hasQuery == true
          ? store.syncFeedUri(connection.id, entryId)
          : null;
      if (previous.detailUri != null && feedUri == null) {
        fresh = await client.details(previous, cancellation: operation.token);
      } else {
        if (!previous.identityIsStable) {
          throw CatalogException(
            kind: CatalogErrorKind.unavailable,
            message: tr('来源未提供稳定条目标识，无法自动重新定位；请从原目录重新选择。已保存记录仍保留。'),
          );
        }
        final page = await client.browse(
          uri: feedUri ?? previous.sourceUri,
          cancellation: operation.token,
        );
        final observed = page.entries
            .where((entry) => entry.identityIsStable && entry.id == entryId)
            .singleOrNull;
        if (observed == null) {
          throw CatalogException(
            kind: CatalogErrorKind.unavailable,
            message: tr('原目录页中已找不到此条目，请重新浏览原书库；已保存记录仍保留。'),
          );
        }
        // An abbreviated entry can advertise one format in the feed and
        // expose the previously read format only in its complete entry.
        final observedEntry = await client.details(
          observed,
          cancellation: operation.token,
        );
        fresh = previous.mergeDetails(observedEntry);
      }
      operation.token.throwIfCancelled();
      session.check();
      _checkGeneration(connection.id, generation);
      await remember(connection, fresh, cancellation: operation.token);
      operation.token.throwIfCancelled();
      session.check();
      _checkGeneration(connection.id, generation);
      return fresh;
    } finally {
      http?.dispose();
      stopCaller();
      stopSession();
    }
  }

  List<CatalogReadChoice> choices(CatalogEntry entry) {
    final choices = <CatalogReadChoice>[];
    if (entry.pse != null) {
      choices.add(
        CatalogReadChoice(
          resourceKey: 'pse',
          label: tr('按页在线阅读'),
          format: DocumentFormat.remotePages,
        ),
      );
    }
    final byFormat = <DocumentFormat, List<CatalogLink>>{};
    for (final link in entry.acquisitions) {
      final format = switch (link.mimeType) {
        'application/vnd.comicbook+zip' ||
        'application/x-cbz' ||
        'application/zip' => DocumentFormat.cbz,
        'application/pdf' => DocumentFormat.pdf,
        'application/epub+zip' => DocumentFormat.epub,
        _ => null,
      };
      if (format != null) byFormat.putIfAbsent(format, () => []).add(link);
    }
    for (final item in byFormat.entries) {
      // OPDS 1.2 gives these links no resource ID. Until the user can verify a
      // stable binding, ambiguous same-format variants remain unavailable.
      if (item.value.length != 1) continue;
      for (final link in item.value) {
        choices.add(
          CatalogReadChoice(
            resourceKey: 'file:${item.key.name}',
            label: item.key == DocumentFormat.epub
                ? tr('图片 EPUB')
                : item.key.name.toUpperCase(),
            format: item.key,
            link: link,
          ),
        );
      }
    }
    return choices;
  }

  Future<CatalogResource> prepare(
    CatalogConnection connection,
    CatalogEntry entry,
    CatalogReadChoice choice, {
    bool newVersion = false,
  }) {
    final session = _activate(connection);
    final generation = _generations[connection.id] ?? 0;
    final valid = choices(entry).any(
      (candidate) =>
          candidate.resourceKey == choice.resourceKey &&
          candidate.format == choice.format &&
          candidate.link?.uri == choice.link?.uri,
    );
    if (!valid) {
      throw CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: tr('当前条目没有可确认的阅读入口。'),
      );
    }
    final key =
        '${connection.id}\u0000${entry.id}\u0000${choice.resourceKey}\u0000$generation\u0000$newVersion\u0000${entry.pse?.count}';
    final pending = _preparing[key];
    if (pending != null) return pending;
    late final Future<CatalogResource> prepared;
    prepared =
        _prepare(
          connection,
          entry,
          choice,
          session,
          generation,
          newVersion,
        ).whenComplete(() {
          if (identical(_preparing[key], prepared)) _preparing.remove(key);
        });
    _preparing[key] = prepared;
    return prepared;
  }

  Future<CatalogResource> _prepare(
    CatalogConnection connection,
    CatalogEntry entry,
    CatalogReadChoice choice,
    SourceSession session,
    int generation,
    bool newVersion,
  ) async {
    await remember(connection, entry);
    session.check();
    _checkGeneration(connection.id, generation);
    return _preparationQueues.putIfAbsent(connection.id, CommitQueue.new).run(
      () async {
        session.check();
        _checkGeneration(connection.id, generation);
        final existing = store.resourceFor(
          connection.id,
          entry.id,
          choice.resourceKey,
        );
        if (existing != null && !newVersion) {
          if (choice.format != existing.format ||
              choice.format == DocumentFormat.remotePages &&
                  existing.pageCount != entry.pse?.count) {
            throw CatalogContentChangedException();
          }
          _rememberPrepared(existing, entry, generation);
          return existing;
        }
        final id = DocumentId('opds-${generateUuidV4()}');
        final version = generateUuidV4();
        late final Document document;
        List<DocumentPage> pages = const [];
        if (choice.format == DocumentFormat.remotePages) {
          final http = _client(connection);
          final opened = RemotePagesDocument.open(
            id: id,
            resourceId:
                '${connection.id}\u0000${entry.id}\u0000${choice.resourceKey}',
            contentVersion: version,
            stream: entry.pse!,
            http: http,
          );
          try {
            pages = opened.documentPages;
            document = Document(
              id: id,
              title: entry.title,
              format: choice.format,
              pageCount: opened.pageCount,
              fingerprint: opened.fingerprint,
              pages: pages,
            );
          } finally {
            await opened.close();
          }
        } else {
          document = Document(
            id: id,
            title: entry.title,
            format: choice.format,
            pageCount: 0,
          );
        }
        session.check();
        _checkGeneration(connection.id, generation);
        // The technical document and its sole remote replica are one short SQL
        // commit. Network and platform-vault operations remain outside it.
        final resource = catalog.commitOrganizationChanges(() {
          if (choice.format != DocumentFormat.remotePages) {
            return store.registerCatalogFile(
              connection,
              entry,
              document: document,
              contentVersion: version,
            );
          }
          return store.registerDocument(
            connection,
            entry,
            resourceKey: choice.resourceKey,
            contentVersion: version,
            document: document,
            pages: pages,
          );
        }, notify: false);
        _rememberPrepared(resource, entry, generation);
        return resource;
      },
    );
  }

  void _rememberPrepared(
    CatalogResource resource,
    CatalogEntry entry,
    int generation,
  ) {
    _preparedObservations.remove(resource.documentId);
    _preparedObservations[resource.documentId] = (
      connectionId: resource.connectionId,
      generation: generation,
      entry: entry,
      observedAt: _now(),
    );
    while (_preparedObservations.length > 24) {
      _preparedObservations.remove(_preparedObservations.keys.first);
    }
  }

  void _requireCurrentResource(CatalogResource resource) {
    final latest = store.resourceFor(
      resource.connectionId,
      resource.entryId,
      resource.resourceKey,
    );
    if (latest?.documentId != resource.documentId) {
      throw CatalogContentChangedException();
    }
  }

  bool hasOfflineCopy(DocumentId id) => documents
      .replicasForDocument(id)
      .any(
        (replica) =>
            replica.kind != DocumentReplicaKind.remote &&
            replica.availability == DocumentAvailability.available,
      );

  Future<ComicDocument> open(
    DocumentId id,
    CancellationToken? cancellation,
  ) async {
    _checkAlive();
    cancellation?.throwIfCancelled();
    final resource = store.resourceForDocument(id);
    if (resource == null) {
      throw CatalogException(
        kind: CatalogErrorKind.notFound,
        message: tr('未找到在线漫画的稳定记录。'),
      );
    }
    final connection = store.connectionById(resource.connectionId);
    if (hasOfflineCopy(id)) {
      // Prefer an actual local copy even after disconnect or for an older
      // observation. A stale "available" record may fail locally; only then
      // try the explicit remote path below, once, if this connection is active.
      try {
        return await opener.execute(
          id,
          cancellation: cancellation,
          includeSidecar: false,
        );
      } on SourceException catch (error) {
        cancellation?.throwIfCancelled();
        if (connection == null ||
            !store.isConnected(connection.id) ||
            !const {
              SourceErrorKind.notFound,
              SourceErrorKind.offline,
              SourceErrorKind.unavailable,
              SourceErrorKind.unauthorized,
            }.contains(error.kind)) {
          rethrow;
        }
      }
    }
    _requireCurrentResource(resource);
    if (connection == null) {
      throw CatalogException(
        kind: CatalogErrorKind.notFound,
        message: tr('原连接不可用，已保存的记录仍保留。'),
      );
    }
    final session = _activate(connection);
    final generation = _generations[connection.id] ?? 0;
    final observation = _preparedObservations.remove(id);
    final entry =
        observation != null &&
            observation.connectionId == connection.id &&
            observation.generation == generation &&
            !_now().difference(observation.observedAt).isNegative &&
            _now().difference(observation.observedAt) < _accessLifetime
        ? observation.entry
        : await refreshAccessEntry(
            connection,
            resource.entryId,
            cancellation: cancellation,
          );
    session.check();
    _checkGeneration(connection.id, generation);
    _requireCurrentResource(resource);
    cancellation?.throwIfCancelled();
    // A still-valid preparation may outlive its entry in the access LRU. Give
    // the file resolver that same observation without extending its lifetime.
    if (identical(entry, observation?.entry)) {
      _cacheAccess(connection.id, entry, observedAt: observation!.observedAt);
    }
    if (resource.format == DocumentFormat.remotePages) {
      if (entry.pse == null || entry.pse!.count != resource.pageCount) {
        throw CatalogContentChangedException();
      }
      final http = _client(connection);
      final remove = session.cancellation.onCancel(http.dispose);
      try {
        final document = documents.documentById(id)!;
        final opened = RemotePagesDocument.open(
          id: id,
          resourceId:
              '${connection.id}\u0000${entry.id}\u0000${resource.resourceKey}',
          contentVersion: resource.contentVersion,
          stream: entry.pse!,
          http: http,
          expectedPageCount: resource.pageCount,
          pageMap: document.pages,
          ownerCancellation: cancellation,
        );
        return LeasedDocument(
          SessionDocument(opened, session),
          remove,
          replicaKind: DocumentReplicaKind.remote,
        );
      } catch (_) {
        remove();
        http.dispose();
        rethrow;
      }
    }
    final opened = await opener.execute(
      id,
      cancellation: cancellation,
      includeSidecar: false,
    );
    try {
      session.check();
      _checkGeneration(connection.id, generation);
      _requireCurrentResource(resource);
      cancellation?.throwIfCancelled();
      final stored = documents.documentById(id)!;
      if (stored.needsPreparation) {
        catalog.completePreparation(
          Document(
            id: id,
            title: stored.title,
            format: stored.format,
            pageCount: opened.pageCount,
            fingerprint: opened.fingerprint,
            pages: opened.documentPages,
            createdAt: stored.createdAt,
          ),
          opened.documentPages,
        );
      }
      return opened;
    } catch (_) {
      await opened.close();
      rethrow;
    }
  }

  DownloadEnqueueResult enqueue(CatalogResource resource) {
    if (resource.format == DocumentFormat.remotePages) {
      throw CatalogException(
        kind: CatalogErrorKind.unsupported,
        message: tr('此版本只有按页流，不能下载整册；请选择独立的完整文件入口。'),
      );
    }
    _requireCurrentResource(resource);
    _activate(store.connectionById(resource.connectionId)!);
    return downloadQueue.enqueue(
      resource.documentId,
      sourceReplica: DocumentReplicaId(
        'opds-replica-${resource.documentId.value}',
      ),
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final id in {
      ..._sessions.keys,
      ..._generations.keys,
      ..._vaultQueues.keys,
    }) {
      _revoke(id);
    }
    _access.clear();
    _accessRefreshes.clear();
    _preparedObservations.clear();
    _preparing.clear();
    if (identical(_environments[catalog], this)) {
      store.backfillSyncFeedUris = null;
      _environments[catalog] = null;
    }
  }
}

class CatalogReadChoice {
  const CatalogReadChoice({
    required this.resourceKey,
    required this.label,
    required this.format,
    this.link,
  });
  final String resourceKey, label;
  final DocumentFormat format;
  final CatalogLink? link;
}

/// A retained caller owns one wait, not the shared upstream request. The last
/// caller leaving cancels both network I/O and any still-queued metadata commit.
final class _CatalogAccessRefresh {
  _CatalogAccessRefresh(
    Future<CatalogEntry> Function(CancellationToken) action,
    void Function(_CatalogAccessRefresh) onComplete,
  ) {
    future = Future<CatalogEntry>.sync(() => action(_owner.token)).whenComplete(
      () {
        _completed = true;
        onComplete(this);
      },
    );
  }

  final _owner = CancellationController();
  late final Future<CatalogEntry> future;
  int _waiters = 0;
  bool _completed = false;
  bool get cancelled => _owner.token.isCancelled;

  Future<CatalogEntry> wait(CancellationToken? cancellation) async {
    cancellation?.throwIfCancelled();
    _waiters++;
    try {
      return await (cancellation == null ? future : cancellation.wait(future));
    } finally {
      _waiters--;
      if (_waiters == 0 && !_completed) cancel();
    }
  }

  void cancel() => _owner.cancel();
}

class CatalogBrowserSession {
  CatalogBrowserSession(this.connection, this.http, this._release)
    : client = OpdsCatalogClient(http);
  final CatalogConnection connection;
  final CatalogHttpClient http;
  final OpdsCatalogClient client;
  final void Function() _release;
  void dispose() {
    _release();
    http.dispose();
  }
}
