import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/web_comics/official_comic_reader.dart';
import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/website_content_probe.dart';
import 'package:flutter_qjs_next/flutter_qjs.dart';
import 'package:flutter_test/flutter_test.dart';

// An isolated JS fixture with no browser, file or network access. Timers
// advance explicitly so we can assert which callback supplies the result.
void main() {
  group(
    'published website contents',
    () {
      late QuickJsRuntime2 js;
      setUp(() {
        js = QuickJsRuntime2(timeout: 1500);
        addTearDown(js.dispose);
      });
      dynamic run(String code) {
        final result = js.evaluate(code);
        expect(result.isError, isFalse, reason: result.stringResult);
        return result.rawResult;
      }

      void start(
        String probe, {
        bool loading = false,
        bool observer = true,
        int observeMilliseconds = 1500,
      }) {
        run('''
        let image = null, changed, disconnected = false, result = 'pending';
        const timers = new Map();
        const setTimeout = (callback, ms) => {
          timers.set(ms, callback);
          return ms;
        };
        const clearTimeout = ms => timers.delete(ms);
        const MutationObserver = ${jsonEncode(observer)} ? class {
          constructor(fn) {changed = fn;}
          observe() {}
          disconnect() {disconnected = true;}
        } : undefined;
        const listeners = new Map();
        const document = {
          readyState: ${jsonEncode(loading ? 'loading' : 'interactive')},
          addEventListener: (name, fn) => listeners.set(name, fn),
          removeEventListener: name => listeners.delete(name),
          title: 'Title - 85 - Site',
          querySelector: () => ({textContent: '15'}),
          querySelectorAll: selector => selector === '.comicContent-list li img'
            ? [{getAttribute: key => key === 'data-src' ? image :
              'https://example.org/static/loading.png'}] : []
        };
        const location = {href: 'https://www.copy4000.com/comic/sample/chapter/85'};
        const URL = class {
          constructor(raw) {this.href = raw; this.pathname = '/' + raw.split('/').slice(3).join('/');}
        };
        (async () => {
          ${websiteContentProbe(probe, observeMilliseconds: observeMilliseconds)}
        })().then(value => result = value);
        void 0;
      ''');
      }

      test('a lazy image replaces its placeholder in one bridge call', () {
        start(
          OfficialComicSite.copyMangaCn.pageManifestScript,
          observeMilliseconds: 12000,
        );
        expect(run('result'), 'pending');
        expect(run('timers.has(12000)'), isTrue);
        run(
          "image = 'https://img.mangafunb.fun/book/85.webp'; changed(); changed();",
        );
        expect(run('timers.size'), 2);
        run('timers.get(24)()');
        final chapter = jsonDecode(run('result') as String);
        expect(chapter['images'], ['https://img.mangafunb.fun/book/85.webp']);
        expect(chapter['total'], 15);
        expect(chapter['label'], '85');
        expect(run('disconnected'), isTrue);
      });

      test(
        'CopyManga reveals a contiguous first page before trailing placeholders settle',
        () {
          start(OfficialComicSite.copyManga.pageManifestScript);
          run('''
          const pages = ['https://img.mangafunb.fun/book/1.webp', 'https://img.mangafunb.fun/static/loading.jpg',
              'https://img.mangafunb.fun/book/3.webp'];
          document.querySelectorAll = selector => selector === '.comicContent-list li img' ?
            pages.map(url => ({getAttribute: () => url})) : [];
          changed(); timers.get(24)();
        ''');
          final chapter = jsonDecode(run('result') as String);
          expect(chapter['images'], ['https://img.mangafunb.fun/book/1.webp']);
          expect(chapter['total'], 15);
          expect(run('disconnected'), isTrue);
        },
      );

      test(
        'a browser without MutationObserver promptly returns for a normal poll',
        () {
          start('null', observer: false, observeMilliseconds: 12000);
          expect(run('result'), isNull);
          expect(run('timers.size'), 0);
        },
      );

      test('static contents return immediately, with no observer', () {
        start("'directory'");
        expect(run('result'), 'directory');
        expect(run('timers.size'), 0);
      });

      test('static pages do not wait for deferred scripts or the load event', () {
        start("'directory'", loading: true);
        expect(run('result'), 'pending');
        run(
          "document.readyState = 'interactive'; listeners.get('readystatechange')();",
        );
        expect(run('result'), 'directory');
        expect(run('listeners.size'), 0);
        expect(run('timers.size'), 0);
      });

      test('empty site releases observer and queued work at the deadline', () {
        start('null');
        run('changed(); timers.get(1500)()');
        expect(run('result'), isNull);
        expect(run('disconnected'), isTrue);
        expect(run('timers.size'), 0);
      });
    },
    skip: Platform.environment.containsKey('FLUTTER_QJS_NEXT_LIBRARY')
        ? false
        : 'Set FLUTTER_QJS_NEXT_LIBRARY to the matching native library',
  );
}
