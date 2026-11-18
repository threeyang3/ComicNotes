import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes/features/library/series_artwork_catalog.dart';
import 'package:comicnotes/features/library/series_artwork_search.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  testWidgets('opening and editing the query never access the network', (
    tester,
  ) async {
    final transport = _Transport();
    await _mount(tester, transport);
    expect(transport.requests, isEmpty);
    await tester.enterText(_query, 'ONE PIECE');
    await tester.pump(const Duration(seconds: 2));
    expect(transport.requests, isEmpty);
    await tester.enterText(_query, '  ');
    await tester.pump();
    expect(tester.widget<FilledButton>(_search).onPressed, isNull);
    expect(transport.requests, isEmpty);
  });

  testWidgets('explicit search previews candidates before a user selection', (
    tester,
  ) async {
    final transport = _Transport();
    final selected = <String>[];
    await _mount(
      tester,
      transport,
      onSelected: (candidate, bytes) {
        selected.add(candidate.id);
        expect(bytes, _image);
      },
    );
    await _startSearch(tester);
    expect(
      find.descendant(of: _card('38'), matching: find.text('One Piece')),
      findsOneWidget,
    );
    expect(transport.searches, hasLength(1));
    expect(transport.thumbnails, hasLength(1));
    expect(transport.fullImages, isEmpty);
    expect(selected, isEmpty);
    await tester.tap(_card('38'));
    await tester.pumpAndSettle();
    expect(transport.fullImages, hasLength(1));
    expect(selected, ['38']);
    expect(find.text('已载入候选背景，请确认预览后应用。'), findsOneWidget);
  });

  testWidgets(
    'a replacement search cancels the old query and ignores its reply',
    (tester) async {
      final transport = _Transport();
      final oldReply = Completer<SeriesArtworkResponse>();
      transport.reply = (uri) => uri.host == 'kitsu.app'
          ? uri.queryParameters['filter[text]'] == 'First'
                ? oldReply.future
                : _results('39', 'Second result')
          : _picture();
      await _mount(tester, transport);
      await tester.enterText(_query, 'First');
      await tester.tap(_search);
      await tester.pump();
      expect(find.text('正在搜索漫画横幅…'), findsOneWidget);
      await tester.enterText(_query, 'Second');
      await tester.tap(_search);
      await tester.pumpAndSettle();
      expect(transport.searches.first.aborted, isTrue);
      expect(find.text('Second result'), findsOneWidget);
      oldReply.complete(_results('38', 'Stale result'));
      await tester.pumpAndSettle();
      expect(find.text('Stale result'), findsNothing);
      expect(find.text('Second result'), findsOneWidget);
    },
  );

  testWidgets(
    'disabling cancels selection and retains completed thumbnails on resume',
    (tester) async {
      final transport = _Transport();
      final selected = <String>[];
      void select(SeriesArtworkCandidate candidate, Uint8List bytes) =>
          selected.add(candidate.id);
      await _mount(tester, transport, onSelected: select);
      await _startSearch(tester);
      expect(transport.thumbnails, hasLength(1));
      final pending = Completer<SeriesArtworkResponse>();
      transport.reply = (uri) => uri.path.contains('/small-')
          ? pending.future
          : uri.host == 'kitsu.app'
          ? _results()
          : _picture();
      await tester.tap(_card('38'));
      await tester.pump();
      expect(find.text('正在载入候选背景…'), findsOneWidget);
      await tester.pumpWidget(
        _host(transport, enabled: false, onSelected: select),
      );
      await tester.pump();
      expect(transport.fullImages.single.aborted, isTrue);
      pending.complete(_picture());
      await tester.pumpAndSettle();
      expect(selected, isEmpty);
      await tester.pumpWidget(_host(transport, onSelected: select));
      await tester.pumpAndSettle();
      expect(transport.thumbnails, hasLength(1));
      expect(transport.searches, hasLength(1));
      transport.reply = (uri) => _picture();
      await tester.tap(_card('38'));
      await tester.pumpAndSettle();
      expect(selected, ['38']);
      expect(transport.fullImages, hasLength(2));
    },
  );

  testWidgets('closing stops a pending query and ignores a late response', (
    tester,
  ) async {
    final transport = _Transport();
    final reply = Completer<SeriesArtworkResponse>();
    transport.reply = (_) => reply.future;
    await _mount(tester, transport);
    await tester.tap(_search);
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    expect(transport.disposed, isTrue);
    expect(transport.searches.single.aborted, isTrue);
    reply.complete(_results());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('new editor intent prevents an older candidate from replacing it', (
    tester,
  ) async {
    final transport = _Transport();
    final selected = <String>[];
    void select(SeriesArtworkCandidate candidate, Uint8List bytes) =>
        selected.add(candidate.id);
    await _mount(tester, transport, onSelected: select);
    await _startSearch(tester);
    final pending = Completer<SeriesArtworkResponse>();
    transport.reply = (_) => pending.future;
    await tester.tap(_card('38'));
    await tester.pump();
    // The parent chose a gradient or local file while the download was pending.
    await tester.pumpWidget(
      _host(transport, selectionRevision: 1, onSelected: select),
    );
    await tester.pump();
    expect(transport.fullImages.single.aborted, isTrue);
    pending.complete(_picture());
    await tester.pumpAndSettle();
    expect(selected, isEmpty);
    expect(find.text('已载入候选背景，请确认预览后应用。'), findsNothing);
    expect(transport.thumbnails, hasLength(1));
  });

  testWidgets('empty results and source failures remain available for retry', (
    tester,
  ) async {
    final transport = _Transport();
    transport.reply = (_) => _json({'data': <Object>[]});
    await _mount(tester, transport);
    await _startSearch(tester);
    expect(find.text('没有找到横幅，可尝试原文名称或选取本地图片。'), findsOneWidget);
    transport.reply = (_) =>
        SeriesArtworkResponse(statusCode: 503, body: const Stream.empty());
    await tester.tap(_search);
    await tester.pumpAndSettle();
    expect(find.text('Kitsu 暂时无法提供背景，请稍后重试'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(transport.searches, hasLength(2));
    transport.reply = (uri) =>
        uri.host == 'kitsu.app' ? _results() : _picture();
    await tester.tap(_search);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _card('38'), matching: find.text('One Piece')),
      findsOneWidget,
    );
    expect(transport.searches, hasLength(3));
  });

  testWidgets(
    'narrow large text keeps search and candidate actions reachable',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 700);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final transport = _Transport();
      final selected = <String>[];
      await _mount(
        tester,
        transport,
        scale: 1.8,
        onSelected: (candidate, _) => selected.add(candidate.id),
      );
      await _startSearch(tester);
      await tester.ensureVisible(_card('38'));
      await tester.tap(_card('38'));
      await tester.pumpAndSettle();
      expect(selected, ['38']);
      expect(tester.takeException(), isNull);
    },
  );
}

final _query = find.byKey(const ValueKey('series-artwork-query'));
final _search = find.byKey(const ValueKey('series-artwork-search'));
Finder _card(String id) =>
    find.byKey(ValueKey(('series-artwork-candidate', id)));

Future<void> _mount(
  WidgetTester tester,
  _Transport transport, {
  double scale = 1,
  void Function(SeriesArtworkCandidate, Uint8List)? onSelected,
}) async {
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
  await tester.pumpWidget(
    _host(transport, scale: scale, onSelected: onSelected),
  );
  await tester.pump();
}

Widget _host(
  _Transport transport, {
  bool enabled = true,
  int selectionRevision = 0,
  double scale = 1,
  void Function(SeriesArtworkCandidate, Uint8List)? onSelected,
}) => MaterialApp(
  theme: CNTheme.light().copyWith(platform: TargetPlatform.macOS),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: SeriesArtworkSearch(
        initialQuery: 'One Piece',
        catalogFactory: () => SeriesArtworkCatalog(transport: transport),
        enabled: enabled,
        selectionRevision: selectionRevision,
        onSelected: onSelected ?? (_, _) {},
      ),
    ),
  ),
);

Future<void> _startSearch(WidgetTester tester) async {
  await tester.tap(_search);
  await tester.pumpAndSettle();
}

final _image = img.encodePng(img.Image(width: 84, height: 20));

SeriesArtworkResponse _results([
  String id = '38',
  String title = 'One Piece',
]) => _json({
  'data': [
    {
      'id': id,
      'type': 'manga',
      'attributes': {
        'slug': 'one-piece',
        'canonicalTitle': title,
        'coverImage': {
          'tiny': 'https://media.kitsu.app/manga/$id/cover_image/tiny-test.png',
          'small':
              'https://media.kitsu.app/manga/$id/cover_image/small-test.png',
          'meta': {
            'dimensions': {
              'small': {'width': 1680, 'height': 400},
            },
          },
        },
      },
    },
  ],
});

SeriesArtworkResponse _json(Map<String, Object> value) => SeriesArtworkResponse(
  statusCode: 200,
  headers: {'content-type': 'application/vnd.api+json'},
  body: Stream.value(utf8.encode(jsonEncode(value))),
);

SeriesArtworkResponse _picture() => SeriesArtworkResponse(
  statusCode: 200,
  headers: {'content-type': 'image/png'},
  body: Stream.value(_image),
);

final class _Transport implements SeriesArtworkTransport {
  FutureOr<SeriesArtworkResponse> Function(Uri) reply = (uri) =>
      uri.host == 'kitsu.app' ? _results() : _picture();
  final requests = <_Request>[];
  bool disposed = false;
  Iterable<_Request> get searches =>
      requests.where((request) => request.uri.host == 'kitsu.app');
  Iterable<_Request> get thumbnails =>
      requests.where((request) => request.uri.path.contains('/tiny-'));
  Iterable<_Request> get fullImages =>
      requests.where((request) => request.uri.path.contains('/small-'));

  @override
  SeriesArtworkRequest get(Uri uri, {required Map<String, String> headers}) {
    final request = _Request(uri, Future.sync(() => reply(uri)));
    requests.add(request);
    return request;
  }

  @override
  void dispose() => disposed = true;
}

final class _Request implements SeriesArtworkRequest {
  _Request(this.uri, this.response);
  final Uri uri;
  @override
  final Future<SeriesArtworkResponse> response;
  bool aborted = false;

  @override
  void abort() => aborted = true;
}
