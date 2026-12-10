import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationController;
import 'package:flutter/services.dart';
import 'package:flutter_qjs_next/flutter_qjs.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'web_comic_http.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// A selected source gets one worker and one JS heap. Browsing the library
/// and listing installed source names never start this worker.
class VeneraSession {
  final _events = ReceivePort();
  final _ready = Completer<SendPort>();
  final _pending = <int, Completer<Object?>>{};
  int _next = 0;
  bool _closed = false;
  Isolate? _worker;
  SendPort? _stop;
  late final Map metadata;

  VeneraSession._();

  static Future<VeneraSession> open(String script) async {
    final bootstrap = await rootBundle.loadString(
      'assets/web_comics/venera_host.js',
    );
    final session = VeneraSession._();
    session._events.listen(session._receive);
    try {
      session._worker = await Isolate.spawn(
        _run,
        (session._events.sendPort, bootstrap, script),
        onError: session._events.sendPort,
        onExit: session._events.sendPort,
      );
      await session._ready.future.timeout(const Duration(seconds: 8));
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
    } else if (message case [final int id, final bool ok, final value]) {
      final reply = _pending.remove(id);
      if (ok) {
        reply?.complete(value);
      } else {
        reply?.completeError(FormatException(value.toString()));
      }
    } else {
      final error = FormatException(
        message is List ? message.first.toString() : tr('书源会话已结束。'),
      );
      if (!_ready.isCompleted) _ready.completeError(error);
      _failPending(error);
      close();
    }
  }

  Future<Object?> call(String method, [List args = const []]) async {
    final port = await _ready.future;
    if (_closed) throw StateError(tr('书源会话已结束。'));
    final id = _next++;
    final reply = _pending[id] = Completer<Object?>();
    port.send([id, method, args]);
    try {
      return await reply.future.timeout(const Duration(seconds: 40));
    } on TimeoutException {
      close();
      throw FormatException(tr('书源运行超时，请返回并重新打开。'));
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

void _run((SendPort, String, String) input) async {
  final (reply, bootstrap, source) = input;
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
  final nodes = <int, ({Element element, int document})>{};
  var nextNode = 0;
  int addNode(Element element, int document) {
    if (nodes.length >= 30000) throw FormatException(tr('网页太大。'));
    final id = nextNode++;
    nodes[id] = (element: element, document: document);
    return id;
  }

  js.onMessage('dom', (dynamic args) {
    final value = args['value'];
    if (args['action'] == 'parse') {
      return addNode(html.parse(value as String).documentElement!, nextNode);
    }
    final id = args['node'] as int;
    if (args['action'] == 'dispose') {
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
      limit: 4 * 1024 * 1024,
    );
    return {
      'body': utf8.decode(result.bytes, allowMalformed: true),
      'status': result.status,
      'headers': result.headers,
    };
  });
  dynamic evaluate(String code) {
    final r = js.evaluate(code);
    if (r.isError) throw FormatException(r.stringResult);
    return r.rawResult;
  }

  try {
    final name = RegExp(
      r'^\s*class\s+([\w$]+)\s+extends\s+ComicSource\b',
      multiLine: true,
    ).firstMatch(source)?.group(1);
    if (name == null) {
      throw FormatException(tr('未找到 Venera 的 ComicSource 类。'));
    }
    evaluate(bootstrap);
    evaluate(
      '$source\n; const webSource = new $name(); ComicSource.sources[webSource.key] = webSource; void 0;',
    );
    reply.send([port.sendPort, stop.sendPort]);
    unawaited(js.dispatch());
    // Serialize calls so a document's DOM handles live until its operation ends.
    final subscription = StreamIterator(port);
    while (await subscription.moveNext()) {
      final msg = subscription.current;
      if (msg == null) break;
      final id = msg[0] as int;
      try {
        final result = await lifetime.token
            .wait(
              Future.value(
                evaluate(
                  'webCall(webSource,${jsonEncode(msg[1])},${jsonEncode(msg[2])}).then(JSON.stringify)',
                ),
              ),
            )
            .timeout(const Duration(seconds: 38));
        if (result is! String || result.length > 4 * 1024 * 1024) {
          throw FormatException(tr('书源返回的数据太大。'));
        }
        reply.send([id, true, jsonDecode(result)]);
      } catch (e) {
        reply.send([id, false, _shortError(e)]);
      } finally {
        nodes.clear();
      }
    }
    await subscription.cancel();
  } catch (e) {
    reply.send([_shortError(e)]);
  } finally {
    http.close();
    stop.close();
    port.close();
    js.dispose();
  }
}

String _shortError(Object error) {
  final message = error.toString().split('\n').first;
  return message.length > 240 ? message.substring(0, 240) : message;
}
