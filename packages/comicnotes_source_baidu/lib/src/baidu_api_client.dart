import 'dart:convert';

import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'baidu_credentials.dart';
import 'baidu_error_mapper.dart';
import 'baidu_http_transport.dart';
import 'baidu_read_budget.dart';
import 'refreshing_baidu_credentials.dart';

final class BaiduFileEntry {
  const BaiduFileEntry({
    required this.fsid,
    required this.name,
    required this.path,
    required this.isDirectory,
    this.size,
    this.modifiedAt,
    this.revision,
  });

  final String fsid;
  final String name;
  final String path;
  final bool isDirectory;
  final int? size;
  final DateTime? modifiedAt;
  final String? revision;
}

final class BaiduFileMetadata {
  const BaiduFileMetadata({
    required this.fsid,
    required this.name,
    required this.path,
    required this.size,
    this.modifiedAt,
    this.revision,
    this.dlink,
    this.rawDlink,
  });

  final String fsid;
  final String name;
  final String path;
  final int size;
  final DateTime? modifiedAt;
  final String? revision;
  final Uri? dlink;
  final String? rawDlink;
}

final class BaiduApiClient {
  BaiduApiClient({
    required this.credentials,
    required this.transport,
    Uri? apiBase,
    this.pageSize = 1000,
    this.maxPages = 1000,
  }) : apiBase = apiBase ?? Uri(scheme: 'https', host: 'pan.baidu.com');

  final BaiduCredentialProvider credentials;
  final BaiduHttpTransport transport;
  final Uri apiBase;
  final int pageSize;
  final int maxPages;

  Future<List<BaiduFileEntry>> listDirectory(
    String directory, {
    CancellationToken? cancellation,
  }) async {
    if (pageSize <= 0 || maxPages <= 0) {
      throw ArgumentError('Pagination limits must be positive');
    }
    final result = <String, BaiduFileEntry>{};
    for (var page = 0; page < maxPages; page++) {
      cancellation?.throwIfCancelled();
      final entries = await _directoryPage(
        directory,
        page * pageSize,
        pageSize,
        cancellation,
      );
      cancellation?.throwIfCancelled();
      final previousCount = result.length;
      for (final entry in entries) {
        result.putIfAbsent(entry.fsid, () => entry);
      }
      if (entries.isNotEmpty && result.length == previousCount) {
        throw _listProtocol('Directory pagination made no progress');
      }
      if (entries.length < pageSize) return result.values.toList();
    }
    throw _listProtocol('Directory pagination exceeded page budget');
  }

  /// A directory existence check must not enumerate the entire directory.
  Future<void> checkDirectory(
    String directory, {
    CancellationToken? cancellation,
  }) async {
    await _directoryPage(directory, 0, 1, cancellation);
  }

  // Official ListParams: start is an entry offset, limit is a count.
  // https://pkg.go.dev/github.com/baidu-netdisk/baidu-drive-sdk-go/baidudriver/api#ListParams
  // There is no continuation field; a short (including empty) page ends listing.
  Future<List<BaiduFileEntry>> _directoryPage(
    String directory,
    int start,
    int limit,
    CancellationToken? cancellation,
  ) async {
    final payload = await _getJson(
      Uri(
        scheme: apiBase.scheme,
        host: apiBase.host,
        port: apiBase.port,
        path: '/rest/2.0/xpan/file',
        queryParameters: {
          'method': 'list',
          'dir': directory,
          'start': '$start',
          'limit': '$limit',
          'order': 'name',
          'desc': '0',
        },
      ),
      cancellation: cancellation,
      operation: 'list',
    );
    final entries = payload['list'];
    if (entries is! List || entries.length > limit) {
      throw _listProtocol('Invalid directory list field');
    }
    return [
      for (final raw in entries)
        if (raw is Map<String, dynamic> &&
            '${raw['fsid'] ?? raw['fs_id'] ?? ''}'.isNotEmpty)
          _entryFromJson(raw)
        else
          throw _listProtocol('Invalid directory entry'),
    ];
  }

  static SourceException _listProtocol(String message) => SourceException(
    kind: SourceErrorKind.protocol,
    message: message,
    retryable: false,
  );

  Future<BaiduFileMetadata> fileMetadata(
    String fsid, {
    bool includeDlink = false,
    CancellationToken? cancellation,
  }) async {
    final payload = await _getJson(
      Uri(
        scheme: apiBase.scheme,
        host: apiBase.host,
        port: apiBase.port,
        path: '/rest/2.0/xpan/multimedia',
        queryParameters: {
          'method': 'filemetas',
          'fsids': jsonEncode([int.parse(fsid)]),
          'dlink': includeDlink ? '1' : '0',
          'extra': '1',
        },
      ),
      cancellation: cancellation,
      operation: 'file metadata',
    );
    final entries = payload['list'];
    if (entries is! List || entries.isEmpty || entries.first is! Map) {
      throw const SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Baidu file metadata returned no file',
        retryable: false,
      );
    }
    return _metadataFromJson(entries.first as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    required CancellationToken? cancellation,
    required String operation,
    bool allowRefresh = true,
  }) async {
    final provider = credentials;
    final lease = provider is RevisionBaiduCredentialProvider
        ? await provider.lease(cancellation: cancellation)
        : null;
    final token =
        lease?.token ??
        await credentials.accessToken(cancellation: cancellation);
    final authorized = _withAccessToken(uri, token);
    BaiduReadBudget.current?.request();
    final response = await transport.getJson(
      authorized,
      headers: const {'User-Agent': 'pan.baidu.com'},
      cancellation: cancellation,
    );
    if (response.statusCode != 200) {
      throw BaiduErrorMapper.fromStatus(response.statusCode, operation);
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.body));
    } on FormatException {
      throw SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Baidu API returned invalid JSON',
        retryable: false,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Baidu API returned a non-object JSON response',
        retryable: false,
      );
    }
    final errno = decoded['errno'];
    if (allowRefresh &&
        (errno == 110 || errno == 111) &&
        provider is RevisionBaiduCredentialProvider &&
        lease != null) {
      await provider.rejectRevision(lease.revision, cancellation: cancellation);
      return _getJson(
        uri,
        cancellation: cancellation,
        operation: operation,
        allowRefresh: false,
      );
    }
    if (errno != null && errno != 0) {
      throw BaiduErrorMapper.fromBaiduError(
        errno,
        decoded['error_msg']?.toString() ?? decoded['show_msg']?.toString(),
        operation,
      );
    }
    return decoded;
  }

  static Uri _withAccessToken(Uri uri, String token) {
    final query = Map<String, String>.from(uri.queryParameters)
      ..['access_token'] = token;
    return uri.replace(queryParameters: query);
  }

  static BaiduFileEntry _entryFromJson(Map<String, dynamic> raw) {
    final fsid = '${raw['fsid'] ?? raw['fs_id'] ?? ''}';
    final path = '${raw['path'] ?? raw['server_filename'] ?? ''}';
    return BaiduFileEntry(
      fsid: fsid,
      name: '${raw['filename'] ?? raw['server_filename'] ?? ''}',
      path: path,
      isDirectory: raw['isdir'] == 1 || raw['isdir'] == true,
      size: _intValue(raw['size']),
      modifiedAt: _dateValue(raw['server_mtime'] ?? raw['local_mtime']),
      revision: raw['md5']?.toString(),
    );
  }

  static BaiduFileMetadata _metadataFromJson(Map<String, dynamic> raw) {
    final fsid = '${raw['fsid'] ?? raw['fs_id'] ?? ''}';
    final size = _intValue(raw['size']);
    if (fsid.isEmpty || size == null) {
      throw const SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Baidu file metadata is missing fsid or size',
        retryable: false,
      );
    }
    final rawDlink = raw['dlink']?.toString();
    return BaiduFileMetadata(
      fsid: fsid,
      name: '${raw['filename'] ?? raw['server_filename'] ?? ''}',
      path: '${raw['path'] ?? ''}',
      size: size,
      modifiedAt: _dateValue(raw['server_mtime'] ?? raw['local_mtime']),
      revision: raw['md5']?.toString(),
      dlink: rawDlink == null || rawDlink.isEmpty
          ? null
          : Uri.tryParse(rawDlink),
      rawDlink: rawDlink,
    );
  }

  static int? _intValue(Object? value) => switch (value) {
    int value => value,
    num value => value.toInt(),
    String value => int.tryParse(value),
    _ => null,
  };

  static DateTime? _dateValue(Object? value) {
    final seconds = _intValue(value);
    return seconds == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }
}
