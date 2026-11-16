import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../documents/document_capabilities.dart';
import '../documents/local_document_factory.dart';
import 'ipad_computer_import_page.dart';
import 'local_comic_import.dart';

/// Serves one upload-only page for a request initiated on the iPad.
class IPadComputerImportSession extends ChangeNotifier {
  IPadComputerImportSession._(
    this._server,
    this._directory,
    this._capacityBytes,
    this.url,
  ) {
    _server.idleTimeout = const Duration(seconds: 15);
    _server.listen((request) => unawaited(_respond(request)));
  }

  final HttpServer _server;
  final Directory _directory;
  final int _capacityBytes;
  final Uri url;
  final _paths = <String>[];
  var _receivedBytes = 0;
  Completer<void>? _upload;
  Future<void>? _stopping;
  Future<void>? _closing;
  bool _accepting = true;

  List<String> get paths => List.unmodifiable(_paths);
  bool get receiving => _upload != null;
  bool get accepting => _accepting;

  static Future<IPadComputerImportSession> start({
    InternetAddress? address,
    Directory? temporaryRoot,
    int capacityBytes = 8 * 1024 * 1024 * 1024,
  }) async {
    final localAddress = address ?? await _networkAddress();
    final directory = await (temporaryRoot ?? Directory.systemTemp).createTemp(
      'manjian-computer-import-',
    );
    try {
      const characters = '23456789abcdefghjkmnpqrstuvwxyz';
      final random = Random.secure();
      final secret = List.generate(
        13,
        (_) => characters[random.nextInt(characters.length)],
      ).join();
      final server = await HttpServer.bind(localAddress, 0);
      final url = Uri(
        scheme: 'http',
        host: localAddress.address,
        port: server.port,
        path: '/$secret/',
      );
      return IPadComputerImportSession._(server, directory, capacityBytes, url);
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  static Future<InternetAddress> _networkAddress() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    // Darwin names the device's Ethernet and Wi-Fi interfaces en*. Do not
    // listen on a cellular or VPN address, or assume Wi-Fi is always en0.
    for (final interface in interfaces) {
      if (interface.name.startsWith('en') && interface.addresses.isNotEmpty) {
        return interface.addresses.first;
      }
    }
    throw const SocketException('No local-network address');
  }

  Future<void> stopReceiving() => _stopping ??= _stopReceiving();

  Future<void> _stopReceiving() async {
    _accepting = false;
    final upload = _upload;
    await _server.close(force: true);
    await upload?.future;
    notifyListeners();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    try {
      await stopReceiving();
    } finally {
      try {
        await _directory.delete(recursive: true);
      } finally {
        super.dispose();
      }
    }
  }

  Future<void> _respond(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..contentType = ContentType('text', 'plain', charset: 'utf-8')
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set(
        'Content-Security-Policy',
        "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'",
      );
    try {
      final hosts = request.headers[HttpHeaders.hostHeader];
      final origins = request.headers['origin'];
      if (!_accepting ||
          hosts?.length != 1 ||
          hosts!.single != url.authority ||
          (origins != null &&
              (origins.length != 1 || origins.single != url.origin))) {
        throw const _UploadError(HttpStatus.forbidden, '这个接收网址不可用。');
      }
      final path = request.uri.path;
      if (request.method == 'GET' && path == url.path) {
        response.headers.contentType = ContentType.html;
        response.write(iPadComputerImportPage);
      } else if (request.method == 'POST' && path == '${url.path}upload') {
        await _receive(request);
      } else {
        throw const _UploadError(HttpStatus.notFound, '这个接收网址不可用。');
      }
    } on _UploadError catch (error) {
      response
        ..statusCode = error.status
        ..write(error.message);
    } on FileSystemException {
      response
        ..statusCode = HttpStatus.insufficientStorage
        ..write('未能保存文件。请检查 iPad 的可用空间。');
    } on TimeoutException {
      response
        ..statusCode = HttpStatus.requestTimeout
        ..write('接收超时。请重新发送。');
    } on FormatException {
      response
        ..statusCode = HttpStatus.badRequest
        ..write('接收请求格式不正确。请重新打开接收网页。');
    } on IOException {
      // The browser cancelled or the session ended. The upload was discarded.
    } finally {
      try {
        await response.close();
      } on IOException {
        // The client may already be disconnected.
      }
    }
  }

  Future<void> _receive(HttpRequest request) async {
    if (receiving) {
      throw const _UploadError(HttpStatus.conflict, 'iPad 正在接收另一个文件。');
    }
    final name = request.uri.queryParameters['name'];
    if (name == null ||
        utf8.encode(name).length > 255 ||
        name.startsWith('.') ||
        name.contains(RegExp(r'[/\\\x00-\x1f\x7f]')) ||
        !isLocalComicPath(name) ||
        !DocumentCapabilities.ipad.supports(
          LocalDocumentFactory.formatForPath(name),
        )) {
      throw const _UploadError(
        HttpStatus.badRequest,
        '请选择名称有效的 CBZ、图片 EPUB 或 MOBI 文件。',
      );
    }
    if (request.headers.contentType?.mimeType != 'application/octet-stream') {
      throw const _UploadError(HttpStatus.badRequest, '请从接收网页选择文件。');
    }
    final remaining = _capacityBytes - _receivedBytes;
    final length = request.headers.contentLength;
    if (_paths.length >= 300 || remaining <= 0 || length > remaining) {
      throw _limitReached;
    }
    if (length == 0) throw _incomplete;

    final done = Completer<void>();
    _upload = done;
    notifyListeners();
    Directory? owned;
    var completed = false;
    try {
      owned = await _directory.createTemp('comic-');
      final file = File(p.join(owned.path, name));
      final output = await file.open(mode: FileMode.write);
      var received = 0;
      try {
        await for (final bytes in request.timeout(
          const Duration(seconds: 30),
        )) {
          received += bytes.length;
          if (received > remaining) throw _limitReached;
          await output.writeFrom(bytes);
        }
      } finally {
        await output.close();
      }
      if (!_accepting || received == 0 || (length >= 0 && received != length)) {
        throw _incomplete;
      }
      _paths.add(file.path);
      _receivedBytes += received;
      completed = true;
      request.response.statusCode = HttpStatus.created;
    } finally {
      try {
        if (!completed) await owned?.delete(recursive: true);
      } finally {
        _upload = null;
        done.complete();
        notifyListeners();
      }
    }
  }
}

const _limitReached = _UploadError(
  HttpStatus.requestEntityTooLarge,
  '本次可接收的数量或大小已达上限。请先在 iPad 整理这批文件，再开启新一轮接收。',
);
const _incomplete = _UploadError(HttpStatus.badRequest, '未收到完整文件。请重新发送。');

class _UploadError implements Exception {
  const _UploadError(this.status, this.message);
  final int status;
  final String message;
}
