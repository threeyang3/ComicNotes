import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';

import 'baidu_api_client.dart';
import 'baidu_error_mapper.dart';
import 'baidu_http_transport.dart';
import 'refreshing_baidu_credentials.dart';

/// The SDK's ordinary 4 MiB slice size. Keep at most one slice in memory.
const _sliceBytes = 4 * 1024 * 1024;

final class BaiduFileUploader {
  BaiduFileUploader(this.api, {Uri? sliceBase})
    : _sliceBase = sliceBase ?? Uri.https('d.pcs.baidu.com');

  final BaiduApiClient api;
  final Uri _sliceBase;

  Future<BaiduFileMetadata> uploadFile({
    required String localPath,
    required String remotePath,
    CancellationToken? cancellation,
    void Function(int sent, int total)? onProgress,
  }) async {
    _checkRemotePath(remotePath);
    cancellation?.throwIfCancelled();
    final file = File(localPath);
    RandomAccessFile? input;
    try {
      final info = await file.stat();
      if (info.type != FileSystemEntityType.file || info.size <= 0) {
        throw const SourceException(
          kind: SourceErrorKind.notFound,
          message: 'Local upload file is missing or empty',
          retryable: false,
        );
      }
      final size = info.size;
      final slices = (size + _sliceBytes - 1) ~/ _sliceBytes;
      if (slices > 10000) {
        throw _protocol('Baidu upload file exceeds the slice limit');
      }
      input = await file.open();
      final blocks = <String>[];
      final hash = _FileDigest();
      final whole = md5.startChunkedConversion(hash);
      for (var index = 0; index < slices; index++) {
        cancellation?.throwIfCancelled();
        final length = _sliceLength(size, index);
        final bytes = await input.read(length);
        if (bytes.length != length) throw _changedLocalFile;
        blocks.add(md5.convert(bytes).toString());
        whole.add(bytes);
      }
      whole.close();
      final digest = hash.value.toString();
      await _checkLocalFile(file, info);
      onProgress?.call(0, size);
      var notifiedBytes = 0;

      // Baidu SDK specifies rtype=0 as no renaming. Keep the same value in
      // both requests, and never use an overwrite or auto-rename strategy.
      final fields = {
        'path': remotePath,
        'size': '$size',
        'isdir': '0',
        'rtype': '0',
        'block_list': jsonEncode(blocks),
        'local_mtime': '${info.modified.millisecondsSinceEpoch ~/ 1000}',
      };
      Map<String, dynamic> created;
      try {
        final prepared = await _postForm('precreate', {
          ...fields,
          'autoinit': '1',
        }, cancellation);
        final mode = _intValue(prepared['return_type']);
        if (mode == 2) {
          // Fast upload may omit fsid. A successful dedup response is not
          // sufficient to adopt a same-name destination from a prior attempt.
          throw const _DestinationExists();
        }
        final uploadId = prepared['uploadid'];
        if (mode != 1 || uploadId is! String || uploadId.isEmpty) {
          throw _protocol('Invalid Baidu precreate response');
        }
        final missing = _missingSlices(prepared['block_list'], slices);
        var sent =
            size -
            missing.fold<int>(0, (sum, i) => sum + _sliceLength(size, i));
        for (final index in missing) {
          cancellation?.throwIfCancelled();
          await input.setPosition(index * _sliceBytes);
          final length = _sliceLength(size, index);
          final bytes = await input.read(length);
          if (bytes.length != length ||
              md5.convert(bytes).toString() != blocks[index]) {
            throw _changedLocalFile;
          }
          await _postSlice(
            remotePath,
            uploadId,
            index,
            bytes,
            blocks[index],
            cancellation,
          );
          sent += length;
          onProgress?.call(sent, size);
          notifiedBytes = sent;
        }
        await _checkLocalFile(file, info);
        created = await _postForm('create', {
          ...fields,
          'uploadid': uploadId,
        }, cancellation);
      } on _DestinationExists {
        await _checkLocalFile(file, info);
        final result = await _existing(remotePath, size, digest, cancellation);
        if (notifiedBytes != size) onProgress?.call(size, size);
        return result;
      }

      final fsid = _intValue(created['fs_id'] ?? created['fsid']);
      if (fsid == null ||
          fsid <= 0 ||
          created['path'] != remotePath ||
          _intValue(created['size']) != size) {
        throw _protocol('Baidu create did not confirm the requested file');
      }
      final result = await api.fileMetadata(
        '$fsid',
        cancellation: cancellation,
      );
      final createdRevision = created['md5'];
      if (result.fsid != '$fsid' ||
          result.path != remotePath ||
          result.size != size ||
          result.revision?.isNotEmpty != true ||
          (createdRevision is String &&
              createdRevision.isNotEmpty &&
              result.revision?.toLowerCase() !=
                  createdRevision.toLowerCase())) {
        throw const SourceException(
          kind: SourceErrorKind.integrity,
          message: 'Baidu could not confirm the uploaded file revision',
          retryable: true,
        );
      }
      cancellation?.throwIfCancelled();
      if (notifiedBytes != size) onProgress?.call(size, size);
      return result;
    } on FileSystemException {
      throw const SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Local upload file could not be read',
        retryable: false,
      );
    } finally {
      await input?.close();
    }
  }

  Future<BaiduFileMetadata> _existing(
    String path,
    int size,
    String digest,
    CancellationToken? cancellation,
  ) async {
    final separator = path.lastIndexOf('/');
    final directory = separator == 0 ? '/' : path.substring(0, separator);
    final entries = await api.listDirectory(
      directory,
      cancellation: cancellation,
    );
    final candidate = entries
        .where((entry) => !entry.isDirectory && entry.path == path)
        .firstOrNull;
    if (candidate != null && (int.tryParse(candidate.fsid) ?? 0) > 0) {
      final result = await api.fileMetadata(
        candidate.fsid,
        cancellation: cancellation,
      );
      if (result.fsid == candidate.fsid &&
          result.path == path &&
          result.size == size &&
          result.revision?.toLowerCase() == digest) {
        cancellation?.throwIfCancelled();
        return result;
      }
    }
    throw const SourceException(
      kind: SourceErrorKind.integrity,
      message:
          'Baidu upload destination already exists and could not be verified',
      retryable: false,
    );
  }

  Future<Map<String, dynamic>> _postForm(
    String method,
    Map<String, String> fields,
    CancellationToken? cancellation,
  ) => _post(
    api.apiBase.replace(
      path: '/rest/2.0/xpan/file',
      queryParameters: {'method': method},
    ),
    'application/x-www-form-urlencoded',
    [utf8.encode(Uri(queryParameters: fields).query)],
    slice: false,
    cancellation: cancellation,
  );

  Future<void> _postSlice(
    String path,
    String uploadId,
    int index,
    List<int> bytes,
    String expectedDigest,
    CancellationToken? cancellation,
  ) async {
    final boundary = 'manjian-${generateUuidV4()}';
    final response = await _post(
      _sliceBase.replace(
        path: '/rest/2.0/pcs/superfile2',
        queryParameters: {
          'method': 'upload',
          'type': 'tmpfile',
          'path': path,
          'uploadid': uploadId,
          'partseq': '$index',
        },
      ),
      'multipart/form-data; boundary=$boundary',
      [
        ascii.encode(
          '--$boundary\r\n'
          'Content-Disposition: form-data; name="file"; filename="file"\r\n'
          'Content-Type: application/octet-stream\r\n\r\n',
        ),
        bytes,
        ascii.encode('\r\n--$boundary--\r\n'),
      ],
      slice: true,
      cancellation: cancellation,
    );
    final received = response['md5'];
    if (received is! String || received.toLowerCase() != expectedDigest) {
      throw const SourceException(
        kind: SourceErrorKind.integrity,
        message: 'Baidu rejected the uploaded slice checksum',
        retryable: true,
      );
    }
  }

  Future<Map<String, dynamic>> _post(
    Uri uri,
    String contentType,
    List<List<int>> body, {
    required bool slice,
    required CancellationToken? cancellation,
  }) async {
    final transport = api.transport;
    if (transport is! BaiduUploadHttpTransport) {
      throw _protocol('Baidu transport does not support uploads');
    }
    final writer = transport as BaiduUploadHttpTransport;
    final provider = api.credentials;
    for (var attempt = 0; ; attempt++) {
      cancellation?.throwIfCancelled();
      final lease = provider is RevisionBaiduCredentialProvider
          ? await provider.lease(cancellation: cancellation)
          : null;
      final token =
          lease?.token ??
          await provider.accessToken(cancellation: cancellation);
      final response = await writer.postUploadJson(
        uri.replace(
          queryParameters: {...uri.queryParameters, 'access_token': token},
        ),
        contentType: contentType,
        body: body,
        slice: slice,
        cancellation: cancellation,
      );
      cancellation?.throwIfCancelled();
      if (response.statusCode == 409 && !slice)
        throw const _DestinationExists();
      if (response.statusCode != 200) {
        throw BaiduErrorMapper.fromStatus(response.statusCode, 'upload');
      }
      final payload = _decode(response);
      final rawError = payload['errno'] ?? payload['error_code'];
      final code = _intValue(rawError);
      if (rawError != null && code == null) {
        throw _protocol('Baidu upload returned an invalid error code');
      }
      if (code == null || code == 0) return payload;
      if (code == -8 && !slice) throw const _DestinationExists();
      if ({110, 111, 20016, 20017}.contains(code)) {
        if (attempt == 0 &&
            provider is RevisionBaiduCredentialProvider &&
            lease != null) {
          await provider.rejectRevision(
            lease.revision,
            cancellation: cancellation,
          );
          continue;
        }
        throw const SourceException(
          kind: SourceErrorKind.unauthorized,
          message: 'Baidu upload authorization expired',
          retryable: false,
        );
      }
      throw switch (code) {
        -6 => const SourceException(
          kind: SourceErrorKind.forbidden,
          message: 'Baidu did not grant upload access to the destination',
          retryable: false,
        ),
        -9 => const SourceException(
          kind: SourceErrorKind.notFound,
          message: 'Baidu upload destination no longer exists',
          retryable: false,
        ),
        _ => BaiduErrorMapper.fromBaiduError(code, null, 'upload'),
      };
    }
  }

  static Map<String, dynamic> _decode(BaiduHttpResponse response) {
    try {
      final value = jsonDecode(utf8.decode(response.body));
      if (value is Map<String, dynamic>) return value;
    } on FormatException {
      // Report a fixed diagnostic; API response bodies may contain credentials.
    }
    throw _protocol('Baidu upload returned invalid JSON');
  }

  static int? _intValue(Object? value) => switch (value) {
    int value => value,
    String value => int.tryParse(value),
    _ => null,
  };

  static int _sliceLength(int size, int index) =>
      min(_sliceBytes, size - index * _sliceBytes);

  static List<int> _missingSlices(Object? raw, int count) {
    if (raw is! List || raw.length > count) {
      throw _protocol('Invalid Baidu upload slice list');
    }
    final indices = <int>{};
    for (final value in raw) {
      final index = _intValue(value);
      if (index == null || index < 0 || index >= count || !indices.add(index)) {
        throw _protocol('Invalid Baidu upload slice number');
      }
    }
    return indices.toList()..sort();
  }

  static void _checkRemotePath(String path) {
    if (!path.startsWith('/') ||
        path
            .substring(1)
            .split('/')
            .any((part) => part.isEmpty || part == '.' || part == '..') ||
        RegExp(r'[\x00-\x1f\x7f\\]').hasMatch(path)) {
      throw _protocol('Invalid Baidu upload destination path');
    }
  }

  static Future<void> _checkLocalFile(File file, FileStat original) async {
    final current = await file.stat();
    if (current.type != original.type ||
        current.size != original.size ||
        current.modified != original.modified) {
      throw _changedLocalFile;
    }
  }

  static const _changedLocalFile = SourceException(
    kind: SourceErrorKind.integrity,
    message: 'Local file changed during Baidu upload',
    retryable: false,
  );

  static SourceException _protocol(String message) => SourceException(
    kind: SourceErrorKind.protocol,
    message: message,
    retryable: false,
  );
}

class _DestinationExists implements Exception {
  const _DestinationExists();
}

class _FileDigest implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
