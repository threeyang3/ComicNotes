import 'dart:async';

import 'package:comicnotes_editorial_native/src/epub_resource_loader.dart';
import 'package:comicnotes_editorial_native/src/native_epub.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _session = '0123456789abcdef0123456789abcdef';
const _base = 'manjian-epub://$_session';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'book paths decode once and retain escaped literal filename characters',
    () async {
      final read = <String>[];
      final loader = EpubResourceLoader(
        session: _session,
        readResource: (path) async {
          read.add(path);
          return NativeEpubResource(bytes: Uint8List(1), mimeType: 'image/png');
        },
      );
      addTearDown(loader.close);
      await loader.readUrl('$_base/book/OPS/%E7%AB%A0%23%3F%25.xhtml');
      await loader.readUrl('$_base/book/OPS/literal%252f.xhtml');
      expect(read, ['OPS/章#?%.xhtml', 'OPS/literal%2f.xhtml']);
    },
  );

  test(
    'cross-session, external and malformed resource URLs never reach archive',
    () async {
      var reads = 0;
      final loader = EpubResourceLoader(
        session: _session,
        readResource: (path) async {
          reads++;
          return NativeEpubResource(bytes: Uint8List(1), mimeType: 'image/png');
        },
      );
      addTearDown(loader.close);
      for (final url in [
        'https://example.com/book/one.xhtml',
        'file:///book/one.xhtml',
        'manjian-epub://other/book/one.xhtml',
        'manjian-epub://user@$_session/book/one.xhtml',
        'manjian-epub://$_session:12/book/one.xhtml',
        '$_base/book/one.xhtml?network=true',
        '$_base/book/one.xhtml#fragment',
        '$_base/book/OPS/%2foutside.xhtml',
        '$_base/book/OPS/%5coutside.xhtml',
        '$_base/book/OPS/%00.xhtml',
        '$_base/book//one.xhtml',
        '$_base/elsewhere/one.xhtml',
        '$_base/reader/unknown.js',
      ]) {
        await expectLater(
          loader.readUrl(url),
          throwsFormatException,
          reason: url,
        );
      }
      expect(reads, 0);
    },
  );

  test(
    'only bundled shell assets are served without touching book archive',
    () async {
      final assets = _Assets();
      final loader = EpubResourceLoader(
        session: _session,
        assets: assets,
        readResource: (_) async =>
            throw StateError('archive must not be called'),
      );
      addTearDown(loader.close);
      final shell = await loader.readUrl('$_base/reader/index.html');
      expect(shell.mimeType, 'text/html');
      expect(assets.paths, [
        'packages/comicnotes_editorial_native/assets/epub/index.html',
      ]);
    },
  );

  test(
    'bounded concurrency and teardown drain underway reads without starting waiters',
    () async {
      final gates = <Completer<NativeEpubResource>>[];
      final loader = EpubResourceLoader(
        session: _session,
        readResource: (_) {
          final gate = Completer<NativeEpubResource>();
          gates.add(gate);
          return gate.future;
        },
      );
      final outcomes = List.generate(9, (index) {
        return loader
            .readUrl('$_base/book/$index.xhtml')
            .then<Object>((value) => value, onError: (Object error) => error);
      });
      expect(gates.length, EpubResourceLoader.maximumActiveReads);
      var drained = false;
      final close = loader.close().then((_) => drained = true);
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      for (final gate in gates) {
        gate.complete(
          NativeEpubResource(bytes: Uint8List(1), mimeType: 'text/css'),
        );
      }
      final values = await Future.wait(outcomes);
      await close;
      expect(drained, isTrue);
      expect(values, everyElement(isA<StateError>()));
      expect(gates.length, EpubResourceLoader.maximumActiveReads);
      await expectLater(
        loader.readUrl('$_base/book/new.xhtml'),
        throwsStateError,
      );
    },
  );

  test(
    'release transfers read slots without exceeding the concurrency limit',
    () async {
      var active = 0;
      var maximum = 0;
      final loader = EpubResourceLoader(
        session: _session,
        readResource: (_) async {
          active++;
          if (active > maximum) maximum = active;
          await Future<void>.delayed(Duration.zero);
          active--;
          return NativeEpubResource(bytes: Uint8List(1), mimeType: 'text/css');
        },
      );
      addTearDown(loader.close);
      await Future.wait([
        for (var i = 0; i < 30; i++) loader.readUrl('$_base/book/$i.css'),
      ]);
      expect(maximum, EpubResourceLoader.maximumActiveReads);
    },
  );

  test(
    'oversized resource and malformed MIME fail before crossing to WebKit',
    () async {
      var oversized = true;
      final loader = EpubResourceLoader(
        session: _session,
        readResource: (_) async => NativeEpubResource(
          bytes: Uint8List(
            oversized ? EpubResourceLoader.maximumResourceBytes + 1 : 1,
          ),
          mimeType: oversized ? 'image/png' : 'text/html\r\nInjected: value',
        ),
      );
      addTearDown(loader.close);
      await expectLater(
        loader.readUrl('$_base/book/image.png'),
        throwsFormatException,
      );
      oversized = false;
      await expectLater(
        loader.readUrl('$_base/book/one.xhtml'),
        throwsFormatException,
      );
    },
  );

  test(
    'reader styles accept only finite bounded values and system font choices',
    () {
      expect(
        normalizeEpubSettings({
          'fontSize': double.infinity,
          'lineHeight': 99,
          'margin': -1,
          'fontFamily': 'url(https://example.com/font.ttf)',
          'theme': 'invalid',
          'flow': 'invalid',
          'arbitraryCss': 'body { display:none }',
        }),
        {
          'uiLanguage': 'zh',
          'fontSize': 20.0,
          'lineHeight': 2.4,
          'margin': 8.0,
          'fontFamily': 'system',
          'theme': 'paper',
          'flow': 'paginated',
          'imageZoom': true,
        },
      );
    },
  );

  test(
    'host language comes from the app and errors are safe local messages',
    () {
      final previous = AppLocale.current;
      addTearDown(() => AppLocale.current = previous);
      AppLocale.current = AppLanguage.ja;
      expect(normalizeEpubSettings({'uiLanguage': 'zh'})['uiLanguage'], 'ja');
      expect(epubHostErrorMessage('epub_terminated'), contains('読書位置'));
      expect(epubHostErrorMessage('epub_content'), contains('ファイル'));
      expect(epubHostErrorMessage('epub_protection'), contains('初期化'));
      expect(
        epubHostErrorMessage('untrusted diagnostic'),
        isNot(contains('untrusted')),
      );
      AppLocale.current = AppLanguage.zh;
      expect(normalizeEpubSettings({'uiLanguage': 'ja'})['uiLanguage'], 'zh');
      expect(epubHostErrorMessage('epub_terminated'), contains('已保留'));
    },
  );

  test(
    'selection bridge retains a bounded CFI range and exact quote context',
    () {
      const cfi = 'epubcfi(/6/2[chapter]!/4/2[quote]/2,/1:0,/1:8)';
      final selection = normalizeEpubSelection({
        'cfi': cfi,
        'href': 'OPS/%E7%AB%A0%23%3F%25.xhtml',
        'text': '可被摘录的文字',
        'prefix': '前文 ',
        'suffix': ' 后文。',
        'spineIndex': 2.0,
        'untrustedExtra': 'discard',
      })!;
      expect(selection['cfi'], cfi);
      expect(selection['href'], 'OPS/%E7%AB%A0%23%3F%25.xhtml');
      expect(selection['text'], '可被摘录的文字');
      expect(selection['prefix'], '前文 ');
      expect(selection['suffix'], ' 后文。');
      expect(selection['spineIndex'], 2);
      expect(selection.containsKey('untrustedExtra'), isFalse);
      expect(normalizeEpubSelection(null), isNull);
    },
  );

  test('invalid selection anchors cannot reach application note storage', () {
    const valid = <String, Object?>{
      'cfi': 'epubcfi(/6/2!/4/2,/1:0,/1:8)',
      'href': 'OPS/chapter.xhtml',
      'text': 'selected text',
      'prefix': '',
      'suffix': '',
      'spineIndex': 0,
    };
    for (final replacement in <Map<String, Object?>>[
      {'cfi': 'epubcfi(/6/2!/4/2:0)'},
      {'cfi': 'invalid'},
      {'text': ' '},
      {'text': 'x' * 8193},
      {'prefix': 'x' * 129},
      {'suffix': 'x' * 129},
      {'spineIndex': -1},
      {'spineIndex': 0.5},
      {'spineIndex': double.nan},
      {'href': 'https://example.com/chapter.xhtml'},
      {'href': '//example.com/chapter.xhtml'},
      {'href': '/OPS/chapter.xhtml'},
      {'href': 'OPS/../chapter.xhtml'},
      {'href': 'OPS/%2e%2e/chapter.xhtml'},
      {'href': 'OPS/%2fchapter.xhtml'},
      {'href': 'OPS/%5cchapter.xhtml'},
      {'href': 'OPS/%00chapter.xhtml'},
      {'href': 'OPS/chapter.xhtml?remote=true'},
      {'href': 'OPS/chapter.xhtml#note'},
      {'href': 'OPS/%broken.xhtml'},
    ]) {
      expect(
        () => normalizeEpubSelection({...valid, ...replacement}),
        throwsFormatException,
        reason: replacement.toString(),
      );
    }
  });

  test('highlight protocol accepts stable IDs and named colors only', () {
    const cfi = 'epubcfi(/6/2!/4/2,/1:0,/1:8)';
    expect(normalizeEpubHighlight(id: 'note-1', cfi: cfi), {
      'id': 'note-1',
      'cfi': cfi,
      'color': 'yellow',
    });
    for (final color in ['green', 'blue', 'pink']) {
      expect(
        normalizeEpubHighlight(id: 'note-1', cfi: cfi, color: color)['color'],
        color,
      );
    }
    expect(() => normalizeEpubHighlight(id: '', cfi: cfi), throwsArgumentError);
    expect(
      () => normalizeEpubHighlight(id: 'x' * 129, cfi: cfi),
      throwsArgumentError,
    );
    expect(
      () => normalizeEpubHighlight(id: 'note\x00', cfi: cfi),
      throwsArgumentError,
    );
    expect(
      () => normalizeEpubHighlight(
        id: 'note',
        cfi: cfi,
        color: 'url(https://example.com)',
      ),
      throwsArgumentError,
    );
    expect(
      () => normalizeEpubHighlight(id: 'note', cfi: 'epubcfi(/6/2!/4/2:0)'),
      throwsArgumentError,
    );
    expect(normalizeEpubSettings({'imageZoom': false})['imageZoom'], isFalse);
    expect(normalizeEpubSettings({'imageZoom': 'false'})['imageZoom'], isTrue);
  });
}

class _Assets extends CachingAssetBundle {
  final List<String> paths = [];

  @override
  Future<ByteData> load(String key) async {
    paths.add(key);
    return Uint8List.fromList([60, 104, 116, 109, 108, 62]).buffer.asByteData();
  }
}
