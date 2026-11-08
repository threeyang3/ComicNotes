import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'baidu_api_client.dart';
import 'baidu_credentials.dart';
import 'baidu_download_link_provider.dart';
import 'baidu_file_uploader.dart';
import 'baidu_http_transport.dart';
import 'baidu_locator.dart';
import 'baidu_random_access_data_source.dart';

final class BaiduNetdiskStorageSource
    implements StorageSource, SiblingStorageSource {
  BaiduNetdiskStorageSource({
    required BaiduCredentialProvider credentials,
    this.id = const SourceId('baidu-netdisk'),
    this.displayName = 'Baidu Netdisk',
    this.allowUpload = true,
    BaiduHttpTransport? transport,
    BaiduApiClient? api,
    BaiduDownloadLinkProvider? downloadLinks,
    Uri? uploadSliceBase,
  }) {
    _ownsTransport = transport == null;
    _transport = transport ?? HttpBaiduHttpTransport();
    _api =
        api ?? BaiduApiClient(credentials: credentials, transport: _transport);
    _downloadLinks = downloadLinks ?? ApiBaiduDownloadLinkProvider(_api);
    _uploader = BaiduFileUploader(_api, sliceBase: uploadSliceBase);
  }

  @override
  final SourceId id;

  @override
  final String displayName;
  final bool allowUpload;

  late final bool _ownsTransport;
  late final BaiduHttpTransport _transport;

  /// Releases the adapter-owned transport; individual documents never do this.
  void dispose() {
    _downloadLinks.dispose();
    if (_ownsTransport) (_transport as HttpBaiduHttpTransport).dispose();
  }

  late final BaiduApiClient _api;
  late final BaiduDownloadLinkProvider _downloadLinks;
  late final BaiduFileUploader _uploader;

  Future<BaiduFileMetadata> uploadFile({
    required String localPath,
    required String remotePath,
    CancellationToken? cancellation,
    void Function(int sent, int total)? onProgress,
  }) {
    if (!allowUpload) {
      throw const SourceException(
        kind: SourceErrorKind.forbidden,
        message: 'This Baidu connection permits reading only in Manjian',
        retryable: false,
      );
    }
    return _uploader.uploadFile(
      localPath: localPath,
      remotePath: remotePath,
      cancellation: cancellation,
      onProgress: onProgress,
    );
  }

  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(browse: true, stat: true, randomAccess: true);

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final entries = await _api.listDirectory(
      BaiduLocator.directoryPath(locator),
      cancellation: cancellation,
    );
    return [
      for (final entry in entries)
        SourceEntry(
          locator: entry.isDirectory
              ? BaiduLocator.directory(entry.path)
              : BaiduLocator.file(entry.fsid),
          name: entry.name,
          kind: entry.isDirectory
              ? SourceEntryKind.directory
              : SourceEntryKind.file,
          size: entry.size,
          modifiedAt: entry.modifiedAt,
          revision: _version(entry.revision, entry.modifiedAt),
          path: entry.path,
        ),
    ];
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (!BaiduLocator.isFile(locator)) {
      await _api.checkDirectory(
        BaiduLocator.directoryPath(locator),
        cancellation: cancellation,
      );
      return SourceStat(locator: locator, kind: SourceEntryKind.directory);
    }
    final metadata = await _api.fileMetadata(
      BaiduLocator.fsid(locator),
      cancellation: cancellation,
    );
    if (metadata.fsid != BaiduLocator.fsid(locator)) {
      throw const SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Baidu returned a different file identity',
        retryable: false,
      );
    }
    return SourceStat(
      locator: locator,
      kind: SourceEntryKind.file,
      size: metadata.size,
      modifiedAt: metadata.modifiedAt,
      revision: _version(metadata.revision, metadata.modifiedAt),
      name: metadata.name.isEmpty
          ? metadata.path.split('/').last
          : metadata.name,
      path: metadata.path,
    );
  }

  static String? _version(String? revision, DateTime? modifiedAt) =>
      revision?.isNotEmpty == true
      ? revision
      : modifiedAt == null
      ? null
      : 'mtime:${modifiedAt.millisecondsSinceEpoch}';

  @override
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  }) async {
    final metadata = await stat(file, cancellation: cancellation);
    final path = metadata.path;
    if (path == null || !path.startsWith('/') || path.endsWith('/'))
      return null;
    final separator = path.lastIndexOf('/');
    final parent = separator == 0 ? '/' : path.substring(0, separator);
    final siblingPath = '$path$suffix';
    final entries = await _api.listDirectory(
      parent,
      cancellation: cancellation,
    );
    return entries
        .where((entry) => !entry.isDirectory && entry.path == siblingPath)
        .map((entry) => BaiduLocator.file(entry.fsid))
        .firstOrNull;
  }

  @override
  Future<BaiduRandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final fsid = BaiduLocator.fsid(locator);
    await _downloadLinks.link(fsid, cancellation: cancellation);
    cancellation?.throwIfCancelled();
    return BaiduRandomAccessDataSource(
      sourceId: id,
      fsid: fsid,
      credentials: _api.credentials,
      downloadLinks: _downloadLinks,
      transport: _transport,
    );
  }
}
