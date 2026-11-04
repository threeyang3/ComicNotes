import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;

const _maxBytes = 128 * 1024;
const _maxDimension = 256;
const _timeout = Duration(seconds: 5);

class SeriesLinkIcons {
  SeriesLinkIcons(this._directory, {Future<Uint8List?> Function(Uri)? download})
    : _download = download ?? _downloadFavicon;

  final Directory _directory;
  final Future<Uint8List?> Function(Uri) _download;
  final _pending = <Uri, Future<bool>>{};

  static String? assetFor(Uri uri) => switch (uri.host) {
    'comicores.com' ||
    'www.comicores.com' ||
    'comicores.cc' ||
    'www.comicores.cc' => 'assets/series_links/comicores.png',
    'vol.moe' ||
    'kzo.moe' ||
    'kxx.moe' ||
    'kzz.moe' ||
    'koz.moe' => 'assets/series_links/volmoe.png',
    _ => null,
  };

  File? cached(Uri uri) {
    final favicon = _faviconUri(uri);
    if (favicon == null) return null;
    final file = _fileFor(favicon);
    return file.existsSync() ? file : null;
  }

  /// Called only after a new address is saved or an existing address changes.
  Future<bool> fetch(Uri uri) async {
    final favicon = _faviconUri(uri);
    if (favicon == null) return false;
    final file = _fileFor(favicon);
    if (file.existsSync()) return true;
    return _pending.putIfAbsent(
      favicon,
      () => _save(favicon, file).whenComplete(() {
        _pending.remove(favicon);
      }),
    );
  }

  Uri? _faviconUri(Uri uri) {
    if ((uri.scheme != 'https' && uri.scheme != 'http') ||
        !uri.hasAuthority ||
        assetFor(uri) != null ||
        !_canFetchHost(uri.host)) {
      return null;
    }
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '/favicon.ico',
    );
  }

  File _fileFor(Uri favicon) {
    final key = sha256.convert(utf8.encode(favicon.toString()));
    return File(p.join(_directory.path, '$key.png'));
  }

  Future<bool> _save(Uri favicon, File file) async {
    try {
      final bytes = await _download(favicon);
      final png = bytes == null ? null : _smallPng(bytes);
      if (png == null) return false;
      await _directory.create(recursive: true);
      final staged = File('${file.path}.$pid.part');
      try {
        await staged.writeAsBytes(png, flush: true);
        await staged.rename(file.path);
      } finally {
        if (await staged.exists()) await staged.delete();
      }
      return true;
    } catch (_) {
      // Optional artwork failure leaves the saved link usable.
      return false;
    }
  }
}

bool _canFetchHost(String host) {
  final name = host.endsWith('.') ? host.substring(0, host.length - 1) : host;
  final address = InternetAddress.tryParse(name);
  if (address == null) {
    return name.contains('.') &&
        !name.endsWith('.local') &&
        !name.endsWith('.localhost') &&
        !RegExp(r'^[0-9.]+$').hasMatch(name);
  }
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return false;
  }
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv6) {
    return (bytes.first & 0xe0) == 0x20; // Global unicast.
  }
  final a = bytes[0], b = bytes[1];
  return a > 0 &&
      a < 224 &&
      a != 10 &&
      !(a == 100 && b >= 64 && b <= 127) &&
      !(a == 172 && b >= 16 && b <= 31) &&
      !(a == 192 && b == 168);
}

Future<Uint8List?> _downloadFavicon(Uri uri) async {
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..autoUncompress = false;
  try {
    return await _readFavicon(client, uri).timeout(_timeout);
  } finally {
    client.close(force: true);
  }
}

Future<Uint8List?> _readFavicon(HttpClient client, Uri uri) async {
  final request = await client.getUrl(uri);
  request.followRedirects = false;
  request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok ||
      response.contentLength > _maxBytes) {
    return null;
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in response) {
    if (bytes.length + chunk.length > _maxBytes) return null;
    bytes.add(chunk);
  }
  return bytes.takeBytes();
}

Uint8List? _smallPng(Uint8List bytes) {
  if (bytes.length < 24 || bytes.length > _maxBytes) return null;
  final data = ByteData.sublistView(bytes);
  final image.Image? decoded;
  if (data.getUint32(0) == 0x89504e47) {
    if (!_smallPngHeader(data)) return null;
    decoded = image.PngDecoder().decode(bytes, frame: 0);
  } else {
    if (!_smallIcoHeader(bytes, data)) return null;
    decoded = image.IcoDecoder().decode(bytes, frame: 0);
  }
  if (decoded == null) return null;
  final resized = decoded.width <= 64 && decoded.height <= 64
      ? decoded
      : image.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? 64 : null,
          height: decoded.height > decoded.width ? 64 : null,
        );
  return image.encodePng(resized);
}

bool _smallPngHeader(ByteData data) =>
    data.lengthInBytes >= 24 &&
    data.getUint32(0) == 0x89504e47 &&
    data.getUint32(12) == 0x49484452 && // IHDR
    _smallDimensions(data.getUint32(16), data.getUint32(20));

bool _smallIcoHeader(Uint8List bytes, ByteData data) {
  if (data.getUint32(0) != 0x00000100) return false;
  final frames = data.getUint16(4, Endian.little);
  final length = data.getUint32(14, Endian.little);
  final offset = data.getUint32(18, Endian.little);
  if (frames == 0 ||
      offset < 6 + 16 * frames ||
      length < 24 ||
      offset + length > bytes.length) {
    return false;
  }
  // The embedded image dimensions, not the ICO directory, govern allocation.
  final first = ByteData.sublistView(bytes, offset, offset + length);
  if (first.getUint32(0) == 0x89504e47) return _smallPngHeader(first);
  return first.getUint32(0, Endian.little) == 40 &&
      length >= 40 &&
      _smallDimensions(
        first.getInt32(4, Endian.little),
        first.getInt32(8, Endian.little).abs() ~/ 2,
      );
}

bool _smallDimensions(int width, int height) =>
    width > 0 &&
    width <= _maxDimension &&
    height > 0 &&
    height <= _maxDimension;
