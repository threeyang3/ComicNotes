import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationController;
import 'package:flutter/services.dart';
import 'package:flutter_qjs_next/flutter_qjs.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'web_comic_http.dart';
import 'web_source_session.dart';

const _maxBytes = 4 * 1024 * 1024;

// Translate on the UI isolate. A script exception can include a whole HTTP
// response or a signed URL, neither of which belongs in a dialog or log.
enum _Failure implements Exception {
  script,
  malformed,
  oversized,
  retry,
  timeout,
  ended;

  FormatException get error => FormatException(switch (this) {
    script => tr('书源脚本无效，请检查或更新后重试。'),
    malformed => tr('书源返回的数据格式无效。'),
    oversized => tr('书源返回的数据太大。'),
    retry => tr('书源未能完成请求，请检查网络或更新书源后重试。'),
    timeout => tr('书源运行超时，请返回并重新打开。'),
    ended => tr('书源会话已结束。'),
  });
}

/// Only user imports run in QuickJS. Each instance owns a single worker,
/// memory-limited heap and anonymous HTTP client.
final class ImportedWebSource implements SerialWebSourceSession {
  final _events = ReceivePort();
  final _ready = Completer<SendPort>();
  final _pending = <int, Completer<Object?>>{};
  int _next = 0;
  bool _closed = false;
  Isolate? _worker;
  SendPort? _stop;
  @override
  late final Map metadata;

  ImportedWebSource._();

  static Future<ImportedWebSource> open(String script) async {
    const assets = 'assets/web_comics';
    final bootstrap = await rootBundle.loadString('$assets/source_runtime.js');
    final legacy = RegExp(
      r'^[ \t]*class\s+([a-zA-Z_$][\w$]*)\s+extends\s+ComicSource\b',
      multiLine: true,
    ).firstMatch(script)?.group(1);
    final module = legacy == null
        ? script
        : "${await rootBundle.loadString('$assets/legacy_source.js')}\n"
              '$script\n;registerClassSource(new $legacy());';
    final session = ImportedWebSource._();
    try {
      session._worker = await Isolate.spawn(
        _run,
        (session._events.sendPort, bootstrap, module, AppLocale.current),
        onError: session._events.sendPort,
        onExit: session._events.sendPort,
      );
      session._events.listen(session._receive);
      await session._ready.future.timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw _Failure.timeout.error,
      );
      session.metadata = await session.call('describe') as Map;
      return session;
    } catch (_) {
      session.close();
      rethrow;
    }
  }

  void _receive(dynamic message) {
    if (message case [final SendPort commands, final SendPort stop]) {
      _stop = stop;
      _ready.complete(commands);
    } else if (message case [final int id, final value]) {
      final reply = _pending.remove(id);
      if (value is _Failure) {
        reply?.completeError(value.error);
      } else {
        reply?.complete(value);
      }
    } else {
      final error = (message is _Failure ? message : _Failure.ended).error;
      if (!_ready.isCompleted) _ready.completeError(error);
      _failPending(error);
      close();
    }
  }

  @override
  Future<Object?> call(String method, [List args = const []]) async {
    final port = await _ready.future;
    if (_closed) throw StateError(tr('书源会话已结束。'));
    final id = _next++;
    final reply = _pending[id] = Completer<Object?>();
    try {
      port.send([id, method, args, AppLocale.current]);
      return await reply.future.timeout(const Duration(seconds: 40));
    } on TimeoutException {
      close();
      throw _Failure.timeout.error;
    } finally {
      _pending.remove(id);
    }
  }

  void _failPending(Object error) {
    for (final reply in _pending.values) {
      if (!reply.isCompleted) reply.completeError(error);
    }
    _pending.clear();
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _failPending(StateError(tr('书源会话已结束。')));
    if (_stop case final stop?) {
      stop.send(null);
    } else {
      _worker?.kill();
    }
    _events.close();
  }
}

void _run((SendPort, String, String, AppLanguage) input) async {
  final (reply, bootstrap, source, initialLanguage) = input;
  AppLocale.current = initialLanguage;
  final port = ReceivePort();
  final http = WebComicHttp();
  final stop = ReceivePort();
  final lifetime = CancellationController();
  stop.listen((_) {
    http.close();
    lifetime.cancel();
    port.close();
  });
  final js = QuickJsRuntime2(timeout: 1500, memoryLimit: 48 * 1024 * 1024);
  // HTML trees are allocated outside the JavaScript heap. Repeatedly
  // parsing the same string must not retain an unbounded number of trees.
  final nodes = <int, ({Element element, int document})>{};
  final markupBytes = <int, int>{};
  int retained = 0;
  var nextNode = 0;
  int addNode(Element element, int document) {
    if (nodes.length >= 30000) throw FormatException(tr('网页太大。'));
    final id = nextNode++;
    nodes[id] = (element: element, document: document);
    return id;
  }

  js.onMessage(
    'appLocale',
    (dynamic _) => AppLocale.isJapanese ? 'ja_JP' : 'zh_CN',
  );
  js.onMessage('dom', (dynamic args) {
    final value = args['value'];
    if (args['action'] == 'parse') {
      if (value is! String || value.length > _maxBytes - retained) {
        throw _Failure.oversized;
      }
      final size = utf8.encode(value).length;
      if (retained + size > _maxBytes) throw _Failure.oversized;
      final root = addNode(html.parse(value).documentElement!, nextNode);
      markupBytes[root] = size;
      retained += size;
      return root;
    }
    final id = args['node'] as int;
    if (args['action'] == 'dispose') {
      final size = markupBytes.remove(id);
      if (size == null) return null;
      retained -= size;
      nodes.removeWhere((_, entry) => entry.document == id);
      return null;
    }
    final entry = nodes[id];
    if (entry == null) throw FormatException(tr('网页已关闭。'));
    final e = entry.element;
    int node(Element child) => addNode(child, entry.document);
    return switch (args['action']) {
      'text' => e.text,
      'attributes' => {
        for (final a in e.attributes.entries) a.key.toString(): a.value,
      },
      'innerHtml' => e.innerHtml,
      'children' => e.children.map(node).toList(),
      'first' => switch (e.querySelector(value)) {
        final found? => node(found),
        null => null,
      },
      'all' => e.querySelectorAll(value).map(node).toList(),
      _ => throw FormatException(tr('不支持此网页操作。')),
    };
  });
  js.onMessage('request', (dynamic args) async {
    final result = await http.read(
      args['url'] as String,
      method: args['method'] as String,
      headers: args['headers'] as Map? ?? const {},
      data: args['data'],
      limit: _maxBytes,
    );
    return {
      'body': utf8.decode(result.bytes, allowMalformed: true),
      'status': result.status,
      'headers': result.headers,
    };
  });
  dynamic evaluate(String code) {
    final r = js.evaluate(code);
    if (r.isError) throw _Failure.script;
    return r.rawResult;
  }

  try {
    evaluate(bootstrap);
    evaluate('$source\n;void 0;');
    reply.send([port.sendPort, stop.sendPort]);
    unawaited(js.dispatch());
    // Serialize calls so a document's DOM handles live until its operation ends.
    await for (final msg in port) {
      if (lifetime.token.isCancelled) break;
      final id = msg[0] as int;
      final method = msg[1] as String;
      AppLocale.current = msg[3] as AppLanguage;
      try {
        final result = await lifetime.token
            .wait(
              Future.value(
                evaluate(
                  'Manjian.run(${jsonEncode(method)},${jsonEncode(msg[2])})',
                ),
              ),
            )
            .timeout(
              const Duration(seconds: 38),
              onTimeout: () => throw _Failure.timeout,
            );
        reply.send([id, _decode(method, result)]);
      } on _Failure catch (failure) {
        // A request failure is recoverable. A worker deadline leaves an
        // unresolved JS Promise, so queued calls need a fresh session.
        if (failure == _Failure.timeout) {
          reply.send(failure);
          break;
        }
        reply.send([id, failure]);
      } catch (_) {
        reply.send([
          id,
          method == 'describe' ? _Failure.script : _Failure.retry,
        ]);
      } finally {
        nodes.clear();
        markupBytes.clear();
        retained = 0;
      }
    }
  } catch (_) {
    reply.send(_Failure.script);
  } finally {
    http.close();
    stop.close();
    port.close();
    js.dispose();
  }
}

// Validate after JSON decoding. A sparse array or a custom toJSON can
// otherwise change the shape even after the JavaScript adapter checked it.
Object? _decode(String method, Object? encoded) {
  if (encoded is! String) throw _Failure.malformed;
  // A UTF-16 code unit takes at most three UTF-8 bytes. Avoid allocating
  // another copy of typical small results for the byte budget.
  if (encoded.length > _maxBytes ||
      (encoded.length > _maxBytes ~/ 3 &&
          utf8.encode(encoded).length > _maxBytes)) {
    throw _Failure.oversized;
  }
  final value = jsonDecode(encoded);
  switch (method) {
    case 'describe':
      if (!_validDescription(value)) throw _Failure.script;
    case 'details':
      if (value is! Map ||
          value['description'] is! String ||
          value['originalLanguage'] is! String? ||
          value['chapters'] is! List ||
          !(value['chapters'] as List).every(_validChapter)) {
        throw _Failure.malformed;
      }
    case 'chapter':
      if (value is! List ||
          value.isEmpty ||
          value.length > 20000 ||
          value.any((page) => page is! String || page.trim().isEmpty)) {
        throw _Failure.malformed;
      }
    case 'image':
      if (value case {'url': String url, 'headers': Map headers}) {
        if (parseWebSourceUri(url) != null &&
            headers.values.every((v) => v is String)) {
          return value;
        }
      }
      throw _Failure.malformed;
  }
  return value;
}

bool _validChapter(Object? row) =>
    row is Map &&
    row['id'] is String? &&
    row['title'] is String &&
    (row['title'] as String).trim().isNotEmpty &&
    row['group'] is String? &&
    row['credit'] is String?;

final _control = RegExp(r'[\x00-\x1f\x7f]');
bool _label(Object? value, {bool allowEmpty = false}) =>
    value is String &&
    value.length <= 512 &&
    (allowEmpty || value.trim().isNotEmpty) &&
    !_control.hasMatch(value);

bool _validDescription(Object? value) {
  if (value is! Map ||
      !_label(value['key']) ||
      (value['key'] as String).startsWith('website:') ||
      !_label(value['name']) ||
      !_label(value['version'], allowEmpty: true)) {
    return false;
  }
  // The settings dialog builds all dropdowns and their options eagerly.
  final fields = value['settings'];
  if (fields is! List || fields.length > 64) return false;
  final keys = <String>{};
  var remaining = 2048;
  for (final field in fields) {
    if (field is! Map ||
        !_label(field['key']) ||
        !keys.add(field['key']) ||
        !_label(field['title'])) {
      return false;
    }
    final options = field['options'];
    if (options is! List || options.isEmpty || options.length > remaining) {
      return false;
    }
    remaining -= options.length;
    final values = <String>{};
    for (final option in options) {
      if (option is! Map ||
          !_label(option['value'], allowEmpty: true) ||
          !values.add(option['value']) ||
          !_label(option['label'], allowEmpty: true)) {
        return false;
      }
    }
  }
  return true;
}
