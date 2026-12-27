// Explicit opt-in: MANJIAN_OPDS_RUN_FILE=/private/run.json flutter test
// --no-pub --reporter expanded tool/online_catalog_live.dart
// Supply a disposable session in a private temporary file, never in argv.
// { "role":"after", "token":"...", "budgetBytes":120000000,
//   "samples":[{"folder":0, "volume":0, "id":"urn:...", "bytes":80000000,
//               "offline":true}] }
// Both indexes are zero-based. Use the same manifest for "baseline" and
// "after". The caller budgets all runs together and revokes the session.
// Set MANJIAN_OPDS_READER=1 for an additional online-only widget pass. It
// sends five PageDown events and waits for the active page's decoded frame.
// Optional MANJIAN_OPDS_DWELL_MS (0..30000, default 0) holds each displayed
// page before PageDown. The five wall-clock holds are excluded from frameMs.
// MANJIAN_OPDS_TEST_WIDTH selects the reader quality: 0 original, 800,
// 1024 or unset for automatic. The original/whole-file pass is unaffected.
// MANJIAN_OPDS_BODY_KIB optionally caps delivery of live HTTP bodies to the
// reader (64..8192 KiB/s shared). This is not a NIC or server-side rate cap.
// Optional MANJIAN_OPDS_SLOW_MS (0..15000, default 0) delays delivery of
// one CDN 206 header per sample. MANJIAN_OPDS_SLOW_RANGE selects its 1-based
// arrival order (default 3), excluding the 0-0 probe. To repeat a particular
// segment across runs, put its numeric "slowStart" in that sample instead.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:comicnotes/features/catalogs/online_catalog_service.dart';
import 'package:comicnotes/features/offline/download_queue.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';

import '../test/online_catalog_test_fixture.dart';

const _origin = 'https://manjian-account.threeyang9.workers.dev';

typedef _Json = Map<String, dynamic>;

final class _Failure implements Exception {
  const _Failure(this.code);
  final String code;
}

String _reason(Object error) => switch (error) {
  _Failure(:final code) => code,
  SourceException(:final kind) => kind.name,
  CatalogException(:final kind) => kind.name,
  _ => error.runtimeType.toString(),
};

void main() {
  final path = Platform.environment['MANJIAN_OPDS_RUN_FILE'];
  Future<void> run(WidgetTester? tester) async {
    late final _Json job;
    try {
      job = jsonDecode(File(path!).readAsStringSync()) as _Json;
    } catch (_) {
      fail('Invalid private OPDS job file');
    }
    final samples = (job['samples'] as List).cast<_Json>();
    final token = job['token'] as String;
    final role = job['role'] as String;
    final budget = job['budgetBytes'] as int;
    final dwellMs = int.tryParse(
      Platform.environment['MANJIAN_OPDS_DWELL_MS'] ?? '0',
    );
    final width = Platform.environment['MANJIAN_OPDS_TEST_WIDTH'];
    final rate = int.tryParse(
      Platform.environment['MANJIAN_OPDS_BODY_KIB'] ?? '0',
    );
    if (width != null && !const {'0', '800', '1024'}.contains(width)) {
      fail('Invalid requested screen width');
    }
    final slowMs = int.tryParse(
      Platform.environment['MANJIAN_OPDS_SLOW_MS'] ?? '0',
    );
    final slowRange = int.tryParse(
      Platform.environment['MANJIAN_OPDS_SLOW_RANGE'] ?? '3',
    );
    final downloadBytes = tester == null
        ? samples
              .where((s) => s['offline'] != false)
              .fold<int>(0, (total, s) => total + (s['bytes'] as int))
        : 0;
    if (rate == null ||
        (rate != 0 &&
            (rate < 64 || rate > 8192 || tester == null || slowMs != 0)) ||
        !{'baseline', 'after'}.contains(role) ||
        token.isEmpty ||
        samples.isEmpty ||
        samples.any(
          (s) =>
              (s['bytes'] as int) <= 0 ||
              s['bytes'] > 1000000000 ||
              (s['slowStart'] != null &&
                  (s['slowStart'] is! int ||
                      s['slowStart'] < 0 ||
                      s['slowStart'] >= s['bytes'])) ||
              (s['id'] as String).isEmpty,
        ) ||
        dwellMs == null ||
        dwellMs < 0 ||
        dwellMs > 30000 ||
        slowMs == null ||
        slowMs < 0 ||
        slowMs > 15000 ||
        slowRange == null ||
        slowRange <= 0 ||
        budget <= 0 ||
        budget > 2000000000 ||
        downloadBytes > budget) {
      fail('Invalid OPDS samples or transfer budget');
    }
    final traffic = _Traffic(budget, rate);
    var passed = true;
    for (final sample in samples) {
      final result = <String, dynamic>{
        'role': role,
        'folder': sample['folder'] as int,
        'volume': sample['volume'] as int,
        'bytes': sample['bytes'] as int,
      };
      final startBytes = traffic.bytes;
      final startRequests = traffic.requests;
      traffic.begin(
        sample['bytes'] as int,
        _Ranges(slowMs, slowRange, sample['slowStart'] as int?),
      );
      try {
        await HttpOverrides.runWithHttpOverrides(
          () => _run(sample, token, result, traffic, tester, dwellMs),
          traffic,
        );
      } catch (e) {
        result['error'] = _reason(e);
        passed = false;
      } finally {
        traffic.close();
      }
      result['totalBodyBytes'] = traffic.bytes;
      result['requests'] = traffic.requests;
      result['transport'] = {
        'requests': traffic.requests - startRequests,
        'bodyBytes': traffic.bytes - startBytes,
        ...traffic.ranges.metrics,
        'screenRequests': traffic.screenRequests,
        'screenBytes': traffic.screenBytes,
        'sourceBytes': traffic.sourceBytes,
        'screenHits': traffic.screenHits,
        'screenMisses': traffic.screenMisses,
        'screenStatuses': traffic.screenStatuses,
        'pageStats': traffic.pageStats,
        'bodyKiB': rate,
      };
      if (traffic.refusal != null) {
        result['refused'] = traffic.refusal;
        passed = false;
      }
      if (slowMs > 0 && traffic.ranges.injectedStart == null) {
        result['error'] ??= 'requestedSlowRangeNotRead';
        passed = false;
      }
      // No raw server errors, locators, credentials, or titles in test output.
      stdout.writeln('OPDS_LIVE ${jsonEncode(result)}');
      if (traffic.refusal != null) break;
    }
    if (!passed) fail('See redacted OPDS_LIVE metrics');
  }

  const timeout = Timeout(Duration(minutes: 60));
  if (Platform.environment['MANJIAN_OPDS_READER'] == '1') {
    testWidgets(
      'private OPDS reader frames',
      run,
      skip: path == null,
      timeout: timeout,
    );
  } else {
    test(
      'private OPDS reader and offline acceptance',
      () => run(null),
      skip: path == null,
      timeout: timeout,
    );
  }
}

Future<void> _run(
  _Json sample,
  String token,
  _Json result,
  _Traffic traffic,
  WidgetTester? tester,
  int dwellMs,
) async {
  final fixture = tester == null
      ? await CatalogTestFixture.create()
      : (await tester.runAsync(CatalogTestFixture.create))!;
  final clock = Stopwatch();
  Future<CatalogResource> prepare() async {
    fixture.service.dispose();
    final service = fixture.service = fixture.newService(
      readManjianBearerToken: () => token,
    )..attach();
    final connection = service.syncBuiltinCloudConnection(
      signedIn: true,
      origin: _origin,
    )!;
    final browser = service.browser(connection);
    clock.start();
    late final CatalogResource resource;
    try {
      final root = await browser.client.browse();
      result['rootMs'] = clock.elapsedMilliseconds;
      final uri = root.entries[sample['folder'] as int].navigationUri;
      if (uri == null) throw const _Failure('missingFolder');
      clock.reset();
      final feed = await browser.client.browse(uri: uri);
      result['folderMs'] = clock.elapsedMilliseconds;
      final entry = feed.entries[sample['volume'] as int];
      if (entry.id != sample['id']) throw const _Failure('sampleChanged');
      final choice = service.choices(entry).where((c) => c.link != null).single;
      result['format'] = choice.format.name;
      resource = await service.prepare(connection, entry, choice);
    } finally {
      browser.dispose();
    }
    return resource;
  }

  try {
    if (tester != null) {
      await _render(
        tester,
        () async {
          final resource = await prepare();
          return fixture.service.open(resource.documentId, null);
        },
        result,
        traffic,
        dwellMs,
      );
      return;
    }
    final resource = await prepare();
    final service = fixture.service;
    final pages = <Digest>[];
    try {
      await _read(service, resource, traffic, result, 'online', pages);
    } catch (e) {
      final code = _reason(e);
      result['onlineError'] = code;
      if (traffic.refusal != null) rethrow;
    }
    if (sample['offline'] != false) {
      traffic.downloading = true;
      clock.reset();
      try {
        await _download(fixture, resource);
      } finally {
        result['downloadMs'] = clock.elapsedMilliseconds;
        result['downloadBytes'] = traffic.fullBytes;
        traffic.downloading = false;
      }
      if (traffic.fullBytes != sample['bytes'] ||
          !service.hasOfflineCopy(resource.documentId)) {
        throw const _Failure('incompleteDownload');
      }
      traffic.offline = true;
      service.syncBuiltinCloudConnection(signedIn: false, origin: _origin);
      await _read(service, resource, traffic, result, 'offline', pages);
      if (pages.length == 6) {
        if (result['online']['pageCount'] != result['offline']['pageCount']) {
          throw const _Failure('differentPageCount');
        }
        result['matchedPages'] = pages.length;
      }
    }
    if (result['onlineError'] != null &&
        !(result['role'] == 'baseline' &&
            result['onlineError'] == 'rangeUnsupported')) {
      throw const _Failure('onlineReadFailed');
    }
  } finally {
    fixture.queue.stop();
    fixture.queue.cancelCurrent();
    while (fixture.queue.active != null || fixture.offline.active != null) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    if (tester == null) {
      await fixture.close();
    } else {
      await tester.runAsync(fixture.close);
    }
  }
}

Future<void> _render(
  WidgetTester tester,
  Future<ComicDocument> Function() open,
  _Json result,
  _Traffic traffic,
  int dwellMs,
) async {
  final frames = <int>[];
  final changes = <int>[];
  final times = <int>[];
  final holds = <int>[];
  final atFrame = <_Json>[];
  final beforeTurn = <_Json>[];
  // Per-book cumulative counters including catalog lookup. Subtract adjacent
  // snapshots to separate traffic during a hold from traffic while turning.
  // Concurrent prefetch can also transfer data during a cache hit.
  final startBytes = traffic.bytes;
  final startRequests = traffic.requests;
  _Json snapshot() => {
    'bodyBytes': traffic.bytes - startBytes,
    'requests': traffic.requests - startRequests,
  };
  // Includes directory lookup in openMs. frameMs starts at widget mount
  // for the first image and immediately before PageDown for every turn.
  final wall = Stopwatch()..start();
  result['frameMs'] = times;
  result['dwellMs'] = dwellMs;
  result['dwellActualMs'] = holds;
  result['frameTraffic'] = atFrame;
  result['beforeTurnTraffic'] = beforeTurn;
  result['frames'] = frames;
  result['changes'] = changes;
  final book = await tester.runAsync(() async {
    try {
      return await open();
    } catch (error) {
      result['onlineError'] = _reason(error);
      return null;
    }
  });
  if (book == null) throw const _Failure('readerOpenFailed');
  result['openMs'] = wall.elapsedMilliseconds;
  result['openingRate'] = book.screenTransferBytesPerSecond;
  wall.reset();
  try {
    if (book.pageCount < 6) throw const _Failure('sampleTooShort');
    await tester.pumpWidget(
      MaterialApp(
        home: ComicReaderScreen(
          document: book,
          prefetchRemotePages: true,
          initialScreenWidth: int.tryParse(
            Platform.environment['MANJIAN_OPDS_TEST_WIDTH'] ?? '',
          ),
          preferences: const ReaderPreferences(
            doublePage: false,
            turnEffect: 'none',
          ),
          onPageChanged: changes.add,
          onPageFrameReady: (frame) => frames.add(frame.page),
        ),
      ),
    );
    for (var page = 0; page < 6; page++) {
      if (page > 0) {
        // Socket I/O progresses in real time. Advance the widget's simulated
        // timers by the elapsed wall time, including scheduler jitter.
        final dwell = Stopwatch()..start();
        final target = Duration(milliseconds: dwellMs);
        var simulated = Duration.zero;
        while (true) {
          final remaining = target - dwell.elapsed;
          if (remaining <= Duration.zero) break;
          final tick = remaining > const Duration(milliseconds: 20)
              ? const Duration(milliseconds: 20)
              : remaining;
          await tester.runAsync(() => Future<void>.delayed(tick));
          final elapsed = dwell.elapsed;
          await tester.pump(elapsed - simulated);
          simulated = elapsed;
        }
        if (frames.length != page || changes.length != page - 1) {
          throw const _Failure('readerChangedDuringDwell');
        }
        holds.add(dwell.elapsedMilliseconds);
        beforeTurn.add(snapshot());
        wall.reset();
        await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      }
      final deadline = Stopwatch()..start();
      while (frames.length <= page &&
          deadline.elapsed < const Duration(seconds: 20)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      if (frames.length != page + 1 ||
          frames.last != page ||
          changes.length != page ||
          (page > 0 && changes.last != page)) {
        throw const _Failure('readerFrameMismatch');
      }
      times.add(wall.elapsedMilliseconds);
      atFrame.add(snapshot());
    }
  } finally {
    wall.reset();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async => await book.close());
    await tester.pump(const Duration(seconds: 1));
    result['closeMs'] = wall.elapsedMilliseconds;
  }
}

Future<void> _read(
  OnlineCatalogService service,
  CatalogResource resource,
  _Traffic traffic,
  _Json result,
  String mode,
  List<Digest> hashes,
) async {
  final startBytes = traffic.bytes;
  final startRequests = traffic.requests;
  final elapsed = Stopwatch()..start();
  final times = <int>[];
  final report = <String, dynamic>{'pageMs': times};
  result[mode] = report;
  try {
    final book = await service.open(resource.documentId, null);
    try {
      report['openMs'] = elapsed.elapsedMilliseconds;
      report['pageCount'] = book.pageCount;
      if (book.pageCount < 6) throw const _Failure('sampleTooShort');
      for (var i = 0; i < 6; i++) {
        final page = Stopwatch()..start();
        final data = await book.readPage(i);
        final codec = await ui.instantiateImageCodec(data);
        try {
          final image = (await codec.getNextFrame()).image;
          image.dispose();
        } finally {
          codec.dispose();
        }
        times.add(page.elapsedMilliseconds);
        if (i == 0) report['firstPageMs'] = elapsed.elapsedMilliseconds;
        final hash = sha256.convert(data);
        if (mode == 'online') {
          hashes.add(hash);
        } else if (i < hashes.length && hashes[i] != hash) {
          throw const _Failure('differentOfflinePage');
        }
      }
    } finally {
      await book.close();
    }
  } finally {
    report['elapsedMs'] = elapsed.elapsedMilliseconds;
    report['requests'] = traffic.requests - startRequests;
    report['bodyBytes'] = traffic.bytes - startBytes;
  }
}

Future<void> _download(
  CatalogTestFixture fixture,
  CatalogResource resource,
) async {
  if (fixture.service.enqueue(resource) != DownloadEnqueueResult.added) {
    throw const _Failure('enqueueFailed');
  }
  final queue = fixture.queue;
  final completion = Completer<DownloadQueueItem>();
  void check() {
    final item = queue.itemFor(resource.documentId);
    if (item != null &&
        !completion.isCompleted &&
        (item.state == DownloadQueueState.completed ||
            item.state == DownloadQueueState.needsAttention ||
            item.state == DownloadQueueState.cancelled ||
            queue.problem != null)) {
      completion.complete(item);
    }
  }

  queue.addListener(check);
  try {
    queue.start();
    final item = await completion.future.timeout(const Duration(minutes: 17));
    if (item.state != DownloadQueueState.completed) {
      final code = item.reason ?? item.state.name;
      throw _Failure(
        RegExp(r'^[a-zA-Z]{1,40}$').hasMatch(code) ? code : 'downloadFailed',
      );
    }
  } finally {
    queue.removeListener(check);
    queue.stop();
  }
}

// Header timings include connection setup. Both headers and body chunks
// are timed on receipt, separately from the injected delivery delay.
final class _Ranges {
  _Ranges(this.slowMs, this.ordinal, this.start);
  final int slowMs, ordinal;
  final int? start;
  int requests = 0, received = 0, maxHeaderMs = 0, maxChunkMs = 0;
  int maxBodyGapMs = 0, slowestRangeBytes = 0;
  int? firstHeaderMs, injectedStart, injectedLength, delayMs;
  void Function()? cancelDelay;

  _Json get metrics => {
    'rangeRequests': requests,
    'range206': received,
    'firstHeaderMs': firstHeaderMs,
    'maxHeaderMs': maxHeaderMs,
    'maxChunkMs': maxChunkMs,
    'maxBodyGapMs': maxBodyGapMs,
    'slowestRangeBytes': slowestRangeBytes,
    'slowMs': slowMs,
    'injected': injectedStart != null,
    if (injectedStart != null) ...{
      'slowStart': injectedStart,
      'slowLength': injectedLength,
      'delayMs': delayMs,
    },
  };

  bool select(String range, int elapsed) {
    received++;
    firstHeaderMs ??= elapsed;
    maxHeaderMs = math.max(maxHeaderMs, elapsed);
    if (slowMs == 0 || injectedStart != null) return false;
    final bounds = RegExp(r'^bytes=([0-9]+)-([0-9]+)$').firstMatch(range);
    if (bounds == null) return false;
    final offset = int.parse(bounds[1]!);
    if (start == null ? received != ordinal : offset != start) return false;
    injectedStart = offset;
    injectedLength = int.parse(bounds[2]!) - offset + 1;
    return true;
  }
}

// Observe the actual transport, including redirects, without replacing any
// response, authentication, certificate or version checks in the app.
final class _Traffic extends HttpOverrides {
  _Traffic(this.budget, this.rate);
  final int budget;
  final int rate;
  final _clock = Stopwatch()..start();
  int _nextMicros = 0;

  // Reserve one small slice per socket at a time. Never build credit while
  // idle. Wall timers are needed even when run by the widget test binding.
  Stream<List<int>> paced(Stream<List<int>> input) async* {
    await for (final chunk in input) {
      for (var i = 0; i < chunk.length; i += 16384) {
        final end = math.min(i + 16384, chunk.length);
        final now = _clock.elapsedMicroseconds;
        _nextMicros =
            math.max(now, _nextMicros) +
            ((end - i) * 1000000 / (rate * 1024)).ceil();
        final pause = Completer<void>();
        Zone.root.createTimer(
          Duration(microseconds: _nextMicros - now),
          pause.complete,
        );
        await pause.future;
        yield chunk.sublist(i, end);
      }
    }
  }

  late _Ranges ranges;
  final _clients = <HttpClient>[];
  int bytes = 0, requests = 0, fullBytes = 0, expected = 0;
  bool downloading = false, offline = false, fullStarted = false;
  String? refusal;
  int screenRequests = 0,
      screenBytes = 0,
      sourceBytes = 0,
      screenHits = 0,
      screenMisses = 0;
  final screenStatuses = <int>[];
  final pageStats = <String, int>{};

  void begin(int size, _Ranges stats) {
    ranges = stats;
    expected = size;
    fullBytes = 0;
    screenRequests = screenBytes = sourceBytes = screenHits = screenMisses = 0;
    screenStatuses.clear();
    pageStats.clear();
    _nextMicros = 0;
    fullStarted = downloading = offline = false;
  }

  Never refuse(String reason) {
    refusal ??= reason;
    throw _Failure(reason);
  }

  void close() {
    ranges.cancelDelay?.call();
    for (final c in _clients) {
      c.close(force: true);
    }
    _clients.clear();
  }

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    _clients.add(client);
    return _Client(client, this);
  }
}

final class _Client extends Fake implements HttpClient {
  _Client(this.client, this.traffic);
  final HttpClient client;
  final _Traffic traffic;

  @override
  set maxConnectionsPerHost(int? n) => client.maxConnectionsPerHost = n;
  @override
  set connectionTimeout(Duration? d) => client.connectionTimeout = d;
  @override
  set idleTimeout(Duration d) => client.idleTimeout = d;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri uri) async {
    if (traffic.offline) traffic.refuse('offlineRequest');
    final cdn = CatalogHttpClient.isTrustedBaiduCdnUri(uri);
    if (!cdn && (uri.origin != _origin || !uri.path.startsWith('/v1/opds/'))) {
      traffic.refuse('unknownEndpoint');
    }
    traffic.requests++;
    final watch = Stopwatch()..start();
    return _Request(await client.openUrl(method, uri), traffic, cdn, watch);
  }

  @override
  void close({bool force = false}) => client.close(force: force);
}

final class _Request extends Fake implements HttpClientRequest {
  _Request(this.request, this.traffic, this.cdn, this.watch);
  final HttpClientRequest request;
  final _Traffic traffic;
  final bool cdn;
  final Stopwatch watch;
  bool _aborted = false;
  void Function()? _cancelDelay;

  @override
  HttpHeaders get headers => request.headers;
  @override
  set followRedirects(bool follow) => request.followRedirects = follow;
  @override
  set persistentConnection(bool value) => request.persistentConnection = value;
  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    _aborted = true;
    _cancelDelay?.call();
    request.abort(exception, stackTrace);
  }

  // Use wall time even under testWidgets' synthetic clock.
  Future<void> _delay(_Ranges stats) async {
    final gate = Completer<void>();
    final timer = Zone.root.createTimer(
      Duration(milliseconds: stats.slowMs),
      gate.complete,
    );
    final started = watch.elapsedMilliseconds;
    _cancelDelay = stats.cancelDelay = () {
      timer.cancel();
      if (!gate.isCompleted) gate.complete();
    };
    try {
      await gate.future;
    } finally {
      stats.delayMs = watch.elapsedMilliseconds - started;
      _cancelDelay = stats.cancelDelay = null;
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    final range = headers.value(HttpHeaders.rangeHeader);
    final whole = cdn && request.method == 'GET' && range == null;
    if (cdn &&
        (headers[HttpHeaders.authorizationHeader] != null ||
            headers[HttpHeaders.cookieHeader] != null)) {
      traffic.refuse('credentialForwarded');
    }
    if (whole && (!traffic.downloading || traffic.fullStarted)) {
      traffic.refuse('unexpectedDownload');
    }
    if (whole && traffic.expected > traffic.budget - traffic.bytes) {
      traffic.refuse('budgetExceeded');
    }
    final stats = traffic.ranges;
    final segment =
        cdn && request.method == 'GET' && range != null && range != 'bytes=0-0';
    if (segment) stats.requests++;
    final screen = request.uri.path == '/v1/opds/page' && !cdn;
    if (screen) traffic.screenRequests++;
    final response = await request.close();
    if (screen) {
      traffic.screenStatuses.add(response.statusCode);
      if (response.statusCode == 200) {
        final cache = response.headers.value('x-manjian-page-cache');
        final stats = traffic.pageStats;
        void count(String field) => stats[field] = (stats[field] ?? 0) + 1;
        if (cache == 'ahead' || cache == 'joined') count(cache!);
        if (response.headers.value('x-manjian-source-reused') == '1') {
          count('reused');
        }
        final hint = response.headers.value('x-manjian-page-ahead');
        if (hint == 'queued' || hint == 'skipped') count(hint!);
        final volume = int.tryParse(
          response.headers.value('x-manjian-volume-bytes') ?? '',
        );
        if (volume != null) {
          stats['volume'] = math.max(stats['volume'] ?? 0, volume);
        }
        if (cache == 'hit') traffic.screenHits++;
        if (cache == 'miss') traffic.screenMisses++;
        traffic.sourceBytes +=
            int.tryParse(
              response.headers.value('x-manjian-source-bytes') ?? '',
            ) ??
            0;
      }
    }
    if (cdn && response.statusCode == 200) {
      if (range != null) traffic.refuse('rangeIgnored');
      if (response.contentLength != traffic.expected) {
        traffic.refuse('differentLength');
      }
      if (whole) traffic.fullStarted = true;
    }
    if (cdn &&
        response.statusCode == 206 &&
        response.headers
                .value(HttpHeaders.contentRangeHeader)
                ?.split('/')
                .last !=
            '${traffic.expected}') {
      traffic.refuse('differentLength');
    }
    if (request.method == 'GET' &&
        response.contentLength > traffic.budget - traffic.bytes) {
      traffic.refuse('budgetExceeded');
    }
    final partial = segment && response.statusCode == 206;
    final delay =
        partial && !_aborted && stats.select(range, watch.elapsedMilliseconds);
    var previous = watch.elapsedMilliseconds;
    final incoming = traffic.rate == 0 ? response : traffic.paced(response);
    final body = incoming.map((chunk) {
      if (partial) {
        final now = watch.elapsedMilliseconds;
        stats.maxBodyGapMs = math.max(stats.maxBodyGapMs, now - previous);
        previous = now;
        if (now > stats.maxChunkMs) {
          stats.maxChunkMs = now;
          stats.slowestRangeBytes = response.contentLength;
        }
      }
      if (screen) traffic.screenBytes += chunk.length;
      traffic.bytes += chunk.length;
      if (whole && response.statusCode == 200) {
        traffic.fullBytes += chunk.length;
      }
      if (traffic.bytes > traffic.budget) traffic.refuse('budgetExceeded');
      return chunk;
    });
    if (!delay) return _Response(response, body);
    // Only the one selected 206 is withheld. Consume its bounded stream as
    // it arrives so cancelling during the delay cannot strand an unread
    // socket in the widget test. Count those bytes even if the backup wins.
    if (response.contentLength < 0 ||
        response.contentLength > 2 * 1024 * 1024) {
      traffic.refuse('invalidDelayedRange');
    }
    final buffered = StreamController<List<int>>();
    final input = body.listen(
      buffered.add,
      onError: buffered.addError,
      onDone: buffered.close,
    );
    buffered.onCancel = input.cancel;
    await _delay(stats);
    return _Response(response, buffered.stream);
  }
}

final class _Response extends Fake implements HttpClientResponse {
  _Response(this.response, this.body);
  final HttpClientResponse response;
  final Stream<List<int>> body;

  @override
  HttpHeaders get headers => response.headers;
  @override
  int get statusCode => response.statusCode;
  @override
  int get contentLength => response.contentLength;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => body.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
}
