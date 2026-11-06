import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';

void main() {
  test('restart retains defaults and isolates series overrides', () {
    final dir = Directory.systemTemp.createTempSync('reader-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/preferences.json');
    final store = ReaderPreferencesStore(file: file);
    store.setDefaults(
      const ReaderPreferences(layout: 'vertical', brightness: .5),
    );
    store.save(
      'a',
      ReaderPreset.manga.apply(
        const ReaderPreferences(
          brightness: .6,
          doublePage: true,
          swapSplitHalves: true,
        ),
      ),
    );
    final restored = ReaderPreferencesStore(file: file);
    expect(restored.forSeries('a').doublePage, isTrue);
    expect(restored.forSeries('a').coverAlone, isTrue);
    expect(ReaderPreset.manga.matches(restored.forSeries('a')), isTrue);
    expect(restored.forSeries('a').brightness, .6);
    expect(restored.forSeries('a').swapSplitHalves, isTrue);
    expect(restored.forSeries('a').direction, 'rightToLeft');
    expect(restored.forSeries('b').layout, 'vertical');
    restored.reset('a');
    expect(ReaderPreferencesStore(file: file).forSeries('a').brightness, .5);
  });
  test('invalid preference file does not block opening a comic', () {
    final dir = Directory.systemTemp.createTempSync('reader-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/preferences.json')..writeAsStringSync('{');
    expect(ReaderPreferencesStore(file: file).forSeries('a').fit, 'page');
  });

  test(
    'automatic defaults yield to saved series and explicit global defaults',
    () {
      const automatic = ReaderPreferences(doublePage: true);
      const stock = ReaderPreferences();
      final dir = Directory.systemTemp.createTempSync('reader-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      store.save('single', stock);

      final reopened = ReaderPreferencesStore(file: file);
      expect(
        reopened.forSeries('new', automatic: automatic).doublePage,
        isTrue,
      );
      expect(
        reopened.forSeries('single', automatic: automatic).doublePage,
        isFalse,
      );
      reopened.reset('single');
      expect(
        reopened.forSeries('single', automatic: automatic).doublePage,
        isTrue,
      );

      reopened.setDefaults(stock);
      final withGlobalDefaults = ReaderPreferencesStore(file: file);
      expect(
        withGlobalDefaults.forSeries('new', automatic: automatic).doublePage,
        isFalse,
      );
    },
  );

  test('legacy files keep series and non-stock global preferences', () {
    const automatic = ReaderPreferences(doublePage: true);
    const stock = ReaderPreferences();
    final dir = Directory.systemTemp.createTempSync('reader-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/preferences.json');
    void writeLegacy(ReaderPreferences defaults) {
      file.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'defaults': defaults.toJson(),
          'series': {'single': stock.toJson()},
        }),
      );
    }

    writeLegacy(stock);
    final fromStock = ReaderPreferencesStore(file: file);
    expect(fromStock.forSeries('new', automatic: automatic).doublePage, isTrue);
    expect(
      fromStock.forSeries('single', automatic: automatic).doublePage,
      isFalse,
    );

    writeLegacy(const ReaderPreferences(layout: 'vertical'));
    final fromCustom = ReaderPreferencesStore(file: file);
    expect(
      fromCustom.forSeries('new', automatic: automatic).layout,
      'vertical',
    );
    expect(
      fromCustom.forSeries('single', automatic: automatic).layout,
      'horizontal',
    );
  });

  test('changing global reading defaults keeps existing series overrides', () {
    final dir = Directory.systemTemp.createTempSync('reader-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/preferences.json');
    final store = ReaderPreferencesStore(file: file);
    store.save(
      'custom',
      const ReaderPreferences(direction: 'rightToLeft', doublePage: true),
    );
    store.setDefaults(
      const ReaderPreferences(
        layout: 'continuous',
        fit: 'width',
        brightness: .7,
      ),
    );
    final reopened = ReaderPreferencesStore(file: file);
    expect(reopened.forSeries('custom').direction, 'rightToLeft');
    expect(reopened.forSeries('custom').doublePage, isTrue);
    expect(reopened.forSeries('new').layout, 'continuous');
    expect(reopened.forSeries('new').brightness, .7);
  });

  test(
    'failed reading preference mutations keep defaults and overrides unchanged',
    () {
      final dir = Directory.systemTemp.createTempSync('reader-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      store.save('custom', const ReaderPreferences(direction: 'rightToLeft'));
      file.deleteSync();
      Directory(file.path).createSync();
      expect(
        () => store.setDefaults(const ReaderPreferences(layout: 'continuous')),
        throwsA(isA<FileSystemException>()),
      );
      expect(
        () => store.save(
          'custom',
          const ReaderPreferences(direction: 'leftToRight'),
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(() => store.reset('custom'), throwsA(isA<FileSystemException>()));
      expect(store.defaults.layout, 'horizontal');
      expect(store.forSeries('custom').direction, 'rightToLeft');
    },
  );
}
