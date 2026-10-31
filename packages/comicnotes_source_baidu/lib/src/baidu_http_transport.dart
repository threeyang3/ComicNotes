import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';

import 'baidu_error_mapper.dart';

final class BaiduHttpResponse {
  const BaiduHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
  });

  final int statusCode;
  final Map<String, String> headers;
  final Uint8List body;

  String? header(String name) => headers[name.toLowerCase()];
}

abstract interface class BaiduHttpTransport {
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers,
    CancellationToken? cancellation,
  });

  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  });
}

final class HttpBaiduHttpTransport implements BaiduHttpTransport {
  HttpBaiduHttpTransport({
    HttpClient? client,
    this.timeout = const Duration(seconds: 60),
  }) : _client = client ?? HttpClient();

  final HttpClient _client;
  final Duration timeout;

  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    try {
      final request = await _client.getUrl(uri).timeout(timeout);
      headers.forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final body = await _readAll(response, cancellation: cancellation);
      return BaiduHttpResponse(
        statusCode: response.statusCode,
        headers: _headers(response.headers),
        body: body,
      );
    } catch (error) {
      throw BaiduErrorMapper.fromException(error, 'API request');
    }
  }

  @override
  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  }) async {
    if (maxBytes < 0) throw ArgumentError.value(maxBytes, 'maxBytes');
    cancellation?.throwIfCancelled();
    try {
      var currentUri = uri;
      late HttpClientResponse response;
      for (var redirect = 0; redirect <= 5; redirect++) {
        final request = await _client.getUrl(currentUri).timeout(timeout);
        request.followRedirects = false;
        headers.forEach(request.headers.set);
        response = await request.close().timeout(timeout);
        if (response.statusCode < 300 || response.statusCode >= 400) break;
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || redirect == 5) break;
        await response.drain<void>();
        currentUri = currentUri.resolve(location);
      }
      final body = await _readAtMost(
        response,
        maxBytes,
        cancellation: cancellation,
      );
      return BaiduHttpResponse(
        statusCode: response.statusCode,
        headers: _headers(response.headers),
        body: body,
      );
    } catch (error) {
      throw BaiduErrorMapper.fromException(error, 'Range request');
    }
  }

  static Map<String, String> _headers(HttpHeaders headers) {
    final result = <String, String>{};
    headers.forEach((name, values) {
      result[name.toLowerCase()] = values.join(', ');
    });
    return result;
  }

  static Future<Uint8List> _readAll(
    Stream<List<int>> response, {
    CancellationToken? cancellation,
  }) async {
    final builder = BytesBuilder(copy: false);
    final iterator = StreamIterator<List<int>>(response);
    try {
      while (await iterator.moveNext()) {
        cancellation?.throwIfCancelled();
        builder.add(iterator.current);
      }
    } finally {
      await iterator.cancel();
    }
    return builder.takeBytes();
  }

  static Future<Uint8List> _readAtMost(
    Stream<List<int>> response,
    int maxBytes, {
    CancellationToken? cancellation,
  }) async {
    final builder = BytesBuilder(copy: false);
    var remaining = maxBytes;
    final iterator = StreamIterator<List<int>>(response);
    try {
      while (remaining > 0 && await iterator.moveNext()) {
        cancellation?.throwIfCancelled();
        final chunk = iterator.current;
        final take = chunk.length > remaining ? remaining : chunk.length;
        if (take > 0)
          builder.add(
            Uint8List.sublistView(Uint8List.fromList(chunk), 0, take),
          );
        remaining -= take;
        if (remaining == 0) break;
      }
    } finally {
      await iterator.cancel();
    }
    return builder.takeBytes();
  }
}
