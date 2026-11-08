import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'baidu_api_client.dart';

final class BaiduDownloadLink {
  const BaiduDownloadLink({
    required this.fsid,
    required this.uri,
    required this.size,
    this.rawUrl,
    this.revision,
  });

  final String fsid;
  final Uri uri;
  final int size;
  final String? rawUrl;
  final String? revision;

  Uri authorizedWith(String accessToken) {
    final rawDlink = rawUrl ?? uri.toString();
    if (uri.hasFragment || uri.queryParametersAll.containsKey('access_token')) {
      throw const SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Ambiguous download credentials',
        retryable: false,
      );
    }
    final separator = rawDlink.contains('?') ? '&' : '?';
    return Uri.parse(
      '$rawDlink$separator'
      'access_token=${Uri.encodeQueryComponent(accessToken)}',
    );
  }
}

abstract interface class BaiduDownloadLinkProvider {
  Future<BaiduDownloadLink> link(
    String fsid, {
    CancellationToken? cancellation,
  });

  Future<void> invalidate(String fsid);
  void dispose();

  Future<void> invalidateRejected(String fsid, BaiduDownloadLink rejected);
}

final class ApiBaiduDownloadLinkProvider implements BaiduDownloadLinkProvider {
  ApiBaiduDownloadLinkProvider(this._api);

  final BaiduApiClient _api;
  final Map<String, Future<BaiduDownloadLink>> _inFlight = {};
  final Map<String, BaiduDownloadLink> _cached = {};

  @override
  Future<BaiduDownloadLink> link(
    String fsid, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final cached = _cached[fsid];
    if (cached != null) return cached;
    var future = _inFlight[fsid];
    if (future == null) {
      // Future identity is the generation: invalidation detaches it immediately.
      late final Future<BaiduDownloadLink> created;
      created = _load(fsid, cancellation: null)
          .then((result) {
            if (identical(_inFlight[fsid], created)) _cached[fsid] = result;
            return result;
          })
          .whenComplete(() {
            if (identical(_inFlight[fsid], created)) _inFlight.remove(fsid);
          });
      _inFlight[fsid] = future = created;
    }
    return cancellation == null
        ? await future
        : await cancellation.wait(future);
  }

  @override
  Future<void> invalidate(String fsid) async {
    _cached.remove(fsid);
    _inFlight.remove(fsid);
  }

  @override
  void dispose() {
    _cached.clear();
    _inFlight.clear();
  }

  /// Concurrent rejections of the same link invalidate only that generation.
  @override
  Future<void> invalidateRejected(
    String fsid,
    BaiduDownloadLink rejected,
  ) async {
    if (identical(_cached[fsid], rejected)) await invalidate(fsid);
  }

  Future<BaiduDownloadLink> _load(
    String fsid, {
    required CancellationToken? cancellation,
  }) async {
    final metadata = await _api.fileMetadata(
      fsid,
      includeDlink: true,
      cancellation: cancellation,
    );
    final dlink = metadata.dlink;
    if (dlink == null) {
      throw const SourceException(
        kind: SourceErrorKind.protocol,
        message: 'Baidu file metadata did not contain a dlink',
        retryable: false,
      );
    }
    return BaiduDownloadLink(
      fsid: metadata.fsid,
      uri: dlink,
      size: metadata.size,
      rawUrl: metadata.rawDlink,
      revision: metadata.revision,
    );
  }
}
