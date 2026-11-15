import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/painting.dart';
import 'package:path/path.dart' as p;

import '../settings/local_storage_service.dart';

const _maxBytes = 128 * 1024;
const _maxDimension = 256;
const _timeout = Duration(seconds: 5);

class SeriesLinkIcons {
  SeriesLinkIcons(
    this._directory, {
    Future<Uint8List?> Function(Uri)? download,
    Future<List<InternetAddress>> Function(String)? lookup,
    this.cacheActivity,
    this.cacheBudget,
  }) : _download =
           download ??
           ((uri) => _downloadFavicon(uri, lookup ?? InternetAddress.lookup));

  final Directory _directory;
  final Future<Uint8List?> Function(Uri) _download;
  final DiskCacheActivity? cacheActivity;
  final DiskCacheBudget? cacheBudget;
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
    return (cacheBudget?.retains(file) ?? true) && file.existsSync()
        ? file
        : null;
  }

  ImageProvider? imageFor(Uri uri) {
    final file = cached(uri);
    if (file == null) return null;
    return _CachedLinkIcon(file, cacheBudget, cacheActivity);
  }

  /// Called only after a new address is saved or an existing address changes.
  Future<bool> fetch(Uri uri) async {
    final favicon = _faviconUri(uri);
    if (favicon == null) return false;
    final file = _fileFor(favicon);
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
    final activity = cacheActivity;
    final release = activity == null ? null : await activity.acquire();
    try {
      final budget = cacheBudget;
      final existing = budget == null ? null : await budget.protect(file);
      try {
        if ((budget == null || existing != null) && file.existsSync()) {
          return true;
        }
      } finally {
        existing?.call();
      }
      final bytes = await _download(favicon);
      final png = bytes == null ? null : await _smallPng(bytes);
      if (png == null) return false;
      final reservation = await budget?.reserve(_directory, png.length);
      if (budget != null && reservation == null) return false;
      final staged = File('${file.path}.$pid.part');
      File? published;
      try {
        await _directory.create(recursive: true);
        await staged.writeAsBytes(png, flush: true);
        published = await staged.rename(file.path);
      } finally {
        try {
          if (await staged.exists()) await staged.delete();
        } finally {
          await reservation?.finish(published: published, staging: staged);
        }
      }
      return true;
    } catch (_) {
      // Optional artwork failure leaves the saved link usable.
      return false;
    } finally {
      release?.call();
    }
  }
}

class _CachedLinkIcon extends FileImage {
  const _CachedLinkIcon(super.file, this.budget, this.activity);

  final DiskCacheBudget? budget;
  final DiskCacheActivity? activity;

  @override
  ImageStreamCompleter loadImage(FileImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _codec(decode), scale: scale);

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    final release = await activity?.acquire();
    void Function()? unpin;
    try {
      unpin = await budget?.protect(file);
      if (budget != null && unpin == null) {
        throw const FileSystemException('Link icon was evicted');
      }
      return await decode(
        await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes()),
      );
    } finally {
      unpin?.call();
      release?.call();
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
  return _isPublicAddress(address);
}

bool _isPublicAddress(InternetAddress address) {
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

Future<Uint8List?> _downloadFavicon(
  Uri uri,
  Future<List<InternetAddress>> Function(String) lookup,
) async {
  var active = true;
  final client = HttpClient()
    ..connectionTimeout = _timeout
    ..autoUncompress = false
    ..findProxy = null
    ..connectionFactory = (url, _, _) async {
      final literal = InternetAddress.tryParse(url.host);
      final addresses = literal == null ? await lookup(url.host) : [literal];
      final address = addresses.where(_isPublicAddress).firstOrNull;
      if (!active || address == null) {
        throw const SocketException('No public address for the icon host.');
      }
      final secure = url.scheme == 'https';
      final port = url.port == 0 ? (secure ? 443 : 80) : url.port;
      // Connect to the inspected address, retaining the URL host for TLS.
      final task = await Socket.startConnect(address, port);
      if (!active) {
        task.cancel();
        throw const SocketException('The icon request is no longer active.');
      }
      if (!secure) return task;
      Socket? connection;
      return ConnectionTask.fromSocket(
        task.socket.then((socket) {
          connection = socket;
          return SecureSocket.secure(socket, host: url.host);
        }),
        () {
          task.cancel();
          connection?.destroy();
        },
      );
    };
  try {
    return await _readFavicon(client, uri).timeout(_timeout);
  } finally {
    active = false;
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

Future<Uint8List?> _smallPng(Uint8List bytes) async {
  if (bytes.length < 24 || bytes.length > _maxBytes) return null;
  final data = ByteData.sublistView(bytes);
  final icon = _smallPngHeader(data) ? bytes : _firstIcoImage(bytes, data);
  if (icon == null) return null;

  // Decode just the first frame with the platform codec. The compressed PNG
  // stream is not expanded into an unbounded Dart byte buffer.
  final buffer = await ui.ImmutableBuffer.fromUint8List(icon);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? frame;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width, height = descriptor.height;
    if (!_smallDimensions(width, height)) return null;
    final downsize = width > 64 || height > 64;
    codec = await descriptor.instantiateCodec(
      targetWidth: downsize && width >= height ? 64 : null,
      targetHeight: downsize && height > width ? 64 : null,
    );
    frame = (await codec.getNextFrame()).image;
    final png = await frame.toByteData(format: ui.ImageByteFormat.png);
    return png?.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    frame?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

bool _smallPngHeader(ByteData data) =>
    data.lengthInBytes >= 24 &&
    data.getUint32(0) == 0x89504e47 &&
    data.getUint32(12) == 0x49484452 && // IHDR
    _smallDimensions(data.getUint32(16), data.getUint32(20));

Uint8List? _firstIcoImage(Uint8List bytes, ByteData data) {
  if (data.getUint32(0) != 0x00000100) return null;
  final frames = data.getUint16(4, Endian.little);
  final length = data.getUint32(14, Endian.little);
  final offset = data.getUint32(18, Endian.little);
  if (frames == 0 ||
      offset < 6 + 16 * frames ||
      length < 24 ||
      offset + length > bytes.length) {
    return null;
  }
  // The embedded image dimensions, not the ICO directory, govern allocation.
  final first = ByteData.sublistView(bytes, offset, offset + length);
  if (first.getUint32(0) == 0x89504e47) {
    return _smallPngHeader(first)
        ? Uint8List.sublistView(bytes, offset, offset + length)
        : null;
  }
  if (first.getUint32(0, Endian.little) != 40 ||
      length < 40 ||
      !_smallDimensions(
        first.getInt32(4, Endian.little),
        first.getInt32(8, Endian.little).abs() ~/ 2,
      )) {
    return null;
  }
  // Keep the first DIB in an ICO container for the platform decoder.
  const headerSize = 6 + 16;
  final single = Uint8List(headerSize + length)
    ..setRange(0, headerSize, bytes)
    ..setRange(headerSize, headerSize + length, bytes, offset);
  ByteData.sublistView(single)
    ..setUint16(4, 1, Endian.little)
    ..setUint32(18, headerSize, Endian.little);
  return single;
}

bool _smallDimensions(int width, int height) =>
    width > 0 &&
    width <= _maxDimension &&
    height > 0 &&
    height <= _maxDimension;
