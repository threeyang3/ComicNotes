import 'dart:io';
import 'dart:isolate';

import 'package:comicnotes/features/web_comics/imported_web_source.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _module = r"""
Manjian.register({
  key: 'shelf',
  name: 'Shelf',
  settings: {lang: {default: 'ja', options: [{value: 'ja'}, {value:'en', label:'English'}]}},
  search({query, cursor}) {
    const html = new Manjian.Page('<main><p>Story</p><p>2</p></main>');
    const results = html.querySelectorAll('main p').map(e => e.text);
    html.dispose();
    return {comics: [{id: 4, title: results.join(' ') + query, cover:'http://unused.invalid'}],
            next: cursor ? null : 'second'};
  },
  details(id) { return {title: 'Story', chapters: [{id, title: Manjian.setting('lang'), credit: 'test'}]}; },
  chapter(book, episode) { return episode ? ['https://example.org/p.jpg'] : []; }
});
""";

String _fixture(String properties) =>
    '''
Manjian.register({
  key: 'fixture', name: 'Fixture',
  search() { return {comics: []}; },
  details() { return {chapters: []}; },
  chapter() { return ['https://example.org/p.jpg']; },
  $properties
});
''';

const _classSource = r"""
class Library extends ComicSource {
  key = 'manga_dex';
  name = 'Custom';
  settings = {language: {type: 'select', default: 'A', options: [{value: 'B', text: 'Second'}]}};
  init() {
    const page = new HtmlDocument('<p>ok</p>');
    const row = page.querySelector('p');
    if (row instanceof HtmlElement) this.saveData('ready', new HtmlElement(row.idInDocument).text);
    page.dispose();
  }
  search = {loadNext: (q, options, cursor) => ({
    comics: [new Comic({id: 'id', title: q, subTitle: this.loadData('ready')})],
    next: cursor === null ? 0 : null
  })};
  comic = {
    loadInfo: () => new ComicDetails({chapters: new Map([[this.loadSetting('language'), {a:'first'}]])}),
    loadEp: () => ({images:['p']}),
    onImageLoad: page => new ImageLoadingConfig({url:'https://example.org/' + page})
  };
}
""";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'only the local script runtime and its import adapter are bundled',
    () async {
      final assets = await AssetManifest.loadFromAssetBundle(rootBundle);
      expect(
        assets.listAssets().where((s) => s.startsWith('assets/web_comics/')),
        unorderedEquals([
          'assets/web_comics/source_runtime.js',
          'assets/web_comics/legacy_source.js',
          'assets/web_comics/website_browse.js',
          'assets/web_comics/website_home.js',
        ]),
      );
    },
  );

  test(
    'retired automatic download selects the built-in without evaluating script code',
    () async {
      const previousDigest =
          'c8beb84262da8fa3922ff0392fc2f79f03ee36ae08933d10571172ef6c8ce21d';
      final preset = replacementForScript(previousDigest);
      expect(preset, BuiltInWebSource.mangaDex);
      final session = await openWebSource(preset!.id);
      addTearDown(session.close);
      expect(session.metadata['key'], 'manga_dex');
      expect(session, isNot(isA<ImportedWebSource>()));
      expect(replacementForScript(sourceScriptDigest(_classSource)), isNull);
      await expectLater(openWebSource('absent'), throwsFormatException);
    },
  );

  group(
    'QuickJS imports',
    () {
      test(
        'legacy script receives the UI language at startup and per call',
        () async {
          final previous = AppLocale.current;
          addTearDown(() => AppLocale.current = previous);
          AppLocale.current = AppLanguage.ja;
          final source = await ImportedWebSource.open(r"""
class Localized extends ComicSource {
  key = 'localized';
  name = APP.locale;
  translation = {ja_JP:{title:'日本語'},zh_CN:{title:'中文'}};
  search = {load: () => ({comics: [], maxPage: 1})};
  comic = {loadInfo: () => ({title:this.translate('title')}), loadEp: () => ({images:['p']})};
}
""");
          addTearDown(source.close);
          expect(source.metadata['name'], 'ja_JP');
          final japanese = await source.call('details', ['id']) as Map;
          expect(japanese['title'], '日本語');
          expect(japanese['chapters'].single['title'], '読み始める');
          AppLocale.current = AppLanguage.zh;
          final chinese = await source.call('details', ['id']) as Map;
          expect(chinese['title'], '中文');
          expect(chinese['chapters'].single['title'], '开始阅读');
        },
      );
      test(
        'Manjian script handles DOM, cursor, settings and invalid pages',
        () async {
          final source = await openWebSource('shelf', script: _module);
          addTearDown(source.close);
          expect(source.metadata['key'], 'shelf');
          final result = await source.call('search', ['!', 1]) as Map;
          expect(result['comics'].single, {
            'id': '4',
            'title': 'Story 2!',
            'subtitle': '',
          });
          expect(result['more'], isTrue);
          final last =
              await source.call('search', ['!', 2, result['next']]) as Map;
          expect(last['more'], isFalse);
          for (final (setting, expected) in [('en', 'en'), ('no', 'ja')]) {
            await source.call('settings', [
              {'lang': setting},
            ]);
            final details = await source.call('details', ['4']) as Map;
            expect(details['chapters'].single, {
              'id': '4',
              'title': expected,
              'group': '',
              'credit': 'test',
            });
          }
          await expectLater(
            source.call('chapter', ['4', null]),
            throwsFormatException,
          );
          expect(await source.call('chapter', ['4', '4']), [
            'https://example.org/p.jpg',
          ]);
          source.close();
          await expectLater(source.call('init'), throwsStateError);
        },
      );
      test(
        'class-based user imports retain settings, grouping and custom overrides',
        () async {
          expect(
            replacementForScript(sourceScriptDigest(_classSource)),
            isNull,
          );
          final source = await openWebSource('manga_dex', script: _classSource);
          addTearDown(source.close);
          expect(source.metadata['name'], 'Custom');
          await source.call('init');
          await source.call('settings', [
            {'language': 'B'},
          ]);
          final first = await source.call('search', ['X', 1, null]) as Map;
          expect(first['comics'].single['subtitle'], 'ok');
          expect(first['more'], isTrue);
          expect(
            (await source.call('search', ['X', 2, 0]) as Map)['more'],
            isFalse,
          );
          final details = await source.call('details', ['id']) as Map;
          expect(details['chapters'].single['group'], 'B');
          expect(await source.call('chapter', ['id', 'a']), ['p']);
          expect(
            (await source.call('image', ['p', 'id', 'a']) as Map)['url'],
            'https://example.org/p',
          );
        },
      );
      test('rejects mismatched and incomplete scripts', () async {
        await expectLater(
          openWebSource('other', script: _module),
          throwsFormatException,
        );
        await expectLater(
          ImportedWebSource.open('class Missing extends ComicSource {}'),
          throwsFormatException,
        );
        await expectLater(
          ImportedWebSource.open('Manjian.register({});'),
          throwsFormatException,
        );
        await expectLater(
          ImportedWebSource.open('throw Error("broken startup");'),
          throwsFormatException,
        );
        await expectLater(
          ImportedWebSource.open(
            _classSource.replaceFirst('loadEp: () =>', 'loadEp:'),
          ),
          throwsFormatException,
        );
      });
      test('an unusable legacy load method falls back to loadNext', () async {
        final source = await ImportedWebSource.open(
          _classSource.replaceFirst('loadNext:', 'load: true, loadNext:'),
        );
        addTearDown(source.close);
        final result = await source.call('search', ['query', 1, null]) as Map;
        expect(result['next'], 0);
        expect(result['comics'].single['title'], 'query');
      });
      test(
        'rejects sparse chapters and changes made during serialization',
        () async {
          final source = await ImportedWebSource.open(
            _fixture('''
              details(id) {
                if (id === 'sparse') return {chapters: new Array(2)};
                Object.prototype.toJSON = function() {
                  if (this.chapters) this.chapters[0].credit = 42;
                  return this;
                };
                return {chapters: [{title: 'Story'}]};
              }
            '''),
          );
          addTearDown(source.close);
          for (final id in ['sparse', 'bad-credit']) {
            await expectLater(
              source.call('details', [id]),
              throwsFormatException,
            );
          }
        },
      );
      test(
        'protects reserved source IDs and bounds the settings dialog',
        () async {
          for (final script in [
            _module.replaceFirst("'shelf'", "'website:custom'"),
            _module.replaceFirst("'shelf'", r"'bad\nid'"),
            _fixture(
              '''settings: Object.fromEntries(Array.from({length:65}, (_, i) =>
            [i, {options:[{value:'v'}]}]))''',
            ),
            _fixture('''settings: {large: {
            options:Array.from({length:2049}, (_, i) => ({value:String(i)}))
          }}'''),
          ]) {
            await expectLater(
              ImportedWebSource.open(script),
              throwsFormatException,
            );
          }
        },
      );
      test('settings reuse the schema captured during import', () async {
        final source = await ImportedWebSource.open(
          _fixture('''
          get settings() {
            if (this.read) throw Error('settings already read');
            this.read = true;
            return {lang:{options:[{value:'en'}]}};
          },
          details() { return {chapters:[{title: Manjian.setting('lang')}]}; }
        '''),
        );
        addTearDown(source.close);
        await source.call('settings', [
          {'lang': 'en'},
        ]);
        final result = await source.call('details', ['4']) as Map;
        expect(result['chapters'].single['title'], 'en');
      });
      test(
        'rejects malformed page lists and images, then allows retries',
        () async {
          final source = await ImportedWebSource.open(
            _fixture('''
          chapter(book, episode) {
            if (episode === 'sparse') return new Array(2);
            if (episode === 'bad') throw Error('https://example.org/?secret');
            return ['https://example.org/p.jpg'];
          }
        '''),
          );
          addTearDown(source.close);
          await expectLater(
            source.call('chapter', ['4', 'sparse']),
            throwsFormatException,
          );
          await expectLater(
            source.call('chapter', ['4', 'bad']),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'message',
                isNot(contains('secret')),
              ),
            ),
          );
          for (final url in [
            'http://example.org/',
            'https://user@example.org/',
            'invalid',
          ]) {
            await expectLater(
              source.call('image', [url]),
              throwsFormatException,
            );
          }
          expect(await source.call('chapter', ['4', '4']), [
            'https://example.org/p.jpg',
          ]);
        },
      );
      test(
        'releases the retained HTML budget on dispose and after failed calls',
        () async {
          final source = await ImportedWebSource.open(
            _fixture('''
          search({query}) {
            const large = '中'.repeat(800000);
            const first = new Manjian.Page(large);
            if (query === 'dispose') first.dispose();
            const second = new Manjian.Page(large);
            second.dispose();
            return {comics: []};
          }
        '''),
          );
          addTearDown(source.close);
          await expectLater(
            source.call('search', ['hold', 1]),
            throwsFormatException,
          );
          final result = await source.call('search', ['dispose', 1]) as Map;
          expect(result['comics'], isEmpty);
        },
      );
      test(
        'closing settles pending and queued calls, including after a send failed',
        () async {
          final source = await ImportedWebSource.open(
            _fixture('init() { return new Promise(() => {}); }'),
          );
          addTearDown(source.close);
          final port = ReceivePort();
          addTearDown(port.close);
          await expectLater(
            source.call('search', [port, 1]),
            throwsArgumentError,
          );
          final failure = expectLater(source.call('init'), throwsStateError);
          final queued = expectLater(
            source.call('details', ['4']),
            throwsStateError,
          );
          await Future<void>.delayed(Duration.zero);
          source.close();
          await Future.wait([failure, queued]);
        },
      );
    },
    skip: Platform.environment.containsKey('FLUTTER_QJS_NEXT_LIBRARY')
        ? false
        : 'Set FLUTTER_QJS_NEXT_LIBRARY to the matching native library',
  );
}
