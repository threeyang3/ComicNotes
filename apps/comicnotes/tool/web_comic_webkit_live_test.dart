import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import '../integration_test/official_comic_turns_test.dart'
    show registerWebsiteTurns;

// Only tools/test_web_comic_webkit.sh --reader supplies this isolated binary.
// The real device suite uses the plugin. Here only the platform-channel
// transport changes: WebKit and the full Flutter reader run without a window.
void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  registerWebsiteTurns(
    setUpReader: (tester) async {
      final root = Platform.environment['MANJIAN_WEBKIT_TEST_DIR'];
      if (!Platform.isMacOS || root == null || root.isEmpty) {
        fail('Run via tools/test_web_comic_webkit.sh --reader on macOS.');
      }
      final process = await Process.start(
        '$root/tests',
        ['--reader'],
        workingDirectory: root,
        environment: {
          'HOME': root,
          'CFFIXED_USER_HOME': root,
          'TMPDIR': '$root/',
        },
      );
      final bridge = _WebKit(process);
      final previous = HttpOverrides.current;
      addTearDown(() async {
        HttpOverrides.global = previous;
        tester.view.reset();
        await tester.binding.setSurfaceSize(null);
        await bridge.close();
      });
      await bridge.start();
      HttpOverrides.global = _Online();
      InAppWebViewPlatform.instance = bridge;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      await tester.binding.setSurfaceSize(const Size(390, 844));
    },
  );
}

class _Online extends HttpOverrides {}

class _WebKit extends InAppWebViewPlatform {
  _WebKit(this.process);
  final Process process;
  late final _lines = StreamIterator(
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  Future<void> _pending = Future.value();
  int _id = 0;
  Future<void> start() async {
    process.stderr.transform(utf8.decoder).listen(debugPrint);
    expect(await _next(), 'ready');
  }

  Future<String> _next() async {
    if (!await _lines.moveNext().timeout(const Duration(seconds: 30))) {
      throw StateError('WebKit closed before replying');
    }
    return _lines.current;
  }

  // A previous chapter can be released while the next one starts. Serialize
  // commands, including disposal, and keep URL lists only in the two processes.
  Future<dynamic> send(
    int id,
    String op, [
    Map<String, Object?> fields = const {},
  ]) {
    final result = _pending.then((_) async {
      process.stdin.writeln(jsonEncode({'id': id, 'op': op, ...fields}));
      return (jsonDecode(await _next()) as List).single;
    });
    _pending = result.then<void>((_) {});
    _pending.ignore();
    return result;
  }

  Future<void> close() async {
    try {
      await _pending;
      await process.stdin.close();
    } finally {
      final status = await process.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          process.kill();
          return process.exitCode;
        },
      );
      await _lines.cancel();
      expect(status, 0);
    }
  }

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _Settings(params);
  @override
  PlatformHeadlessInAppWebView createPlatformHeadlessInAppWebView(
    PlatformHeadlessInAppWebViewCreationParams params,
  ) => _Browser(params, this, ++_id);
}

class _Settings extends PlatformInAppWebViewWidget {
  _Settings(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) =>
      fail('A visible browser was requested.');
  @override
  void dispose() {}
  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      InAppWebViewController.fromPlatform(platform: controller) as T;
}

class _Browser extends PlatformHeadlessInAppWebView {
  _Browser(super.params, this.bridge, this.viewId) : super.implementation();
  final _WebKit bridge;
  final int viewId;
  late final controller = InAppWebViewController.fromPlatform(
    platform: _Controller(this),
  );
  @override
  Future<void> run() async {
    // Like the platform channel, deliver creation after the creating frame.
    await Future<void>.delayed(Duration.zero);
    params.onWebViewCreated!(controller);
    await navigate(params.initialUrlRequest!.url!, initial: true);
  }

  Future<void> navigate(WebUri url, {bool initial = false}) async {
    debugPrint('WEB_VIEW view=$viewId initial=$initial');
    params.onLoadStart!(controller, url);
    final page = await bridge.send(viewId, 'load', {
      'url': url.toString(),
      if (initial) 'conceal': params.initialUserScripts?.firstOrNull?.source,
    });
    params.onPageCommitVisible!(controller, WebUri(page as String));
  }

  @override
  Future<void> dispose() async {
    await bridge.send(viewId, 'close');
  }
}

class _Controller extends PlatformInAppWebViewController {
  _Controller(this.view)
    : super.implementation(
        PlatformInAppWebViewControllerCreationParams(id: view.viewId),
      );
  final _Browser view;
  Future<dynamic> _read(
    String source, [
    Map<String, dynamic> arguments = const {},
  ]) => view.bridge.send(view.viewId, 'probe', {
    'script': source,
    'arguments': arguments,
  });

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const {},
    ContentWorld? contentWorld,
  }) async =>
      CallAsyncJavaScriptResult(value: await _read(functionBody, arguments));

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) =>
      _read(source.trimLeft().startsWith('if (') ? source : 'return ($source)');

  @override
  Future<void> stopLoading() async {
    await view.bridge.send(view.viewId, 'stop');
  }

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) => view.navigate(urlRequest.url!);
}
