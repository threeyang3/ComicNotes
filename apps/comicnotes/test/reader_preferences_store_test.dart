import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/features/folders/folder_settings.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

void main() {
  test(
    'annotation default and explicit series scope survive reload and reset',
    () {
      final dir = Directory.systemTemp.createTempSync(
        'reader-annotation-display-',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      Map<String, Object?> legacyPrefs(ReaderPreferences preferences) =>
          preferences.toJson()..remove('annotationDisplay');
      final file = File('${dir.path}/preferences.json')
        ..writeAsStringSync(
          jsonEncode({
            'defaults': legacyPrefs(const ReaderPreferences()),
            'series': {
              'legacy': legacyPrefs(const ReaderPreferences(brightness: .6)),
            },
          }),
        );
      final store = ReaderPreferencesStore(file: file);
      addTearDown(store.dispose);
      final folder = FolderLocation.local('${dir.path}/books');
      store.saveFolder(
        folder,
        const FolderSettings(reading: ReaderPreferences(layout: 'continuous')),
      );
      const automatic = ReaderPreferences(direction: 'rightToLeft');

      expect(store.defaults.annotationDisplay, ReaderAnnotationDisplay.filled);
      store.setDefaultAnnotationDisplay(ReaderAnnotationDisplay.outline);
      final inherited = store.forSeries('legacy');
      expect(inherited.brightness, .6);
      expect(inherited.annotationDisplay, ReaderAnnotationDisplay.outline);
      final withPreset = ReaderPreset.manga.apply(inherited);
      expect(withPreset.annotationDisplay, ReaderAnnotationDisplay.outline);
      store.save('legacy', withPreset);
      store.setSeriesAnnotationDisplay(
        'pinned',
        ReaderAnnotationDisplay.filled,
      );
      store.setDefaultAnnotationDisplay(ReaderAnnotationDisplay.hidden);

      final restored = ReaderPreferencesStore(file: file);
      addTearDown(restored.dispose);
      expect(
        restored.forSeries('legacy').annotationDisplay,
        ReaderAnnotationDisplay.hidden,
      );
      final folderSettings = restored.forSeries('folder', folder: folder);
      expect(folderSettings.layout, 'continuous');
      expect(folderSettings.annotationDisplay, ReaderAnnotationDisplay.hidden);
      final automaticSettings = restored.forSeries(
        'automatic',
        automatic: automatic,
      );
      expect(automaticSettings.direction, 'rightToLeft');
      expect(
        automaticSettings.annotationDisplay,
        ReaderAnnotationDisplay.hidden,
      );
      expect(
        restored.forSeries('pinned', automatic: automatic).annotationDisplay,
        ReaderAnnotationDisplay.filled,
      );
      expect(
        restored.forSeries('pinned', automatic: automatic).direction,
        'rightToLeft',
      );

      restored.reset('pinned');
      final reset = ReaderPreferencesStore(file: file);
      addTearDown(reset.dispose);
      expect(
        reset.forSeries('pinned').annotationDisplay,
        ReaderAnnotationDisplay.hidden,
      );
    },
  );

  test(
    'keeps manual gutter bounds local to the document and physical spread',
    () {
      final dir = Directory.systemTemp.createTempSync('reader-gutters-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      addTearDown(store.dispose);
      const spread = '[["page-2",0],["page-1",0]]';
      store.save(
        'series',
        const ReaderPreferences(gutterMode: ReaderGutterMode.manual),
      );
      store.saveGutterMark(
        'document-a',
        spread,
        const ReaderGutterBounds(.94, .07),
      );
      store.saveGutterMark(
        'document-b',
        spread,
        const ReaderGutterBounds(.96, .04),
      );

      final restored = ReaderPreferencesStore(file: file);
      addTearDown(restored.dispose);
      expect(restored.forSeries('series').gutterMode, ReaderGutterMode.manual);
      expect(restored.forSeries('unrelated').gutterMode, ReaderGutterMode.off);
      expect(restored.gutterMarksForDocument('document-a')[spread]?.toJson(), [
        .94,
        .07,
      ]);
      expect(restored.gutterMarksForDocument('document-b')[spread]?.toJson(), [
        .96,
        .04,
      ]);
      restored.saveGutterMark('document-a', spread, null);
      final reset = ReaderPreferencesStore(file: file);
      addTearDown(reset.dispose);
      expect(reset.gutterMarksForDocument('document-a'), isEmpty);
      expect(reset.gutterMarksForDocument('document-b'), contains(spread));
    },
  );

  test(
    'restart isolates rotations by document and stable page, preserving reading defaults and last read',
    () {
      final dir = Directory.systemTemp.createTempSync('reader-rotations-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      const page = PageId('same-page-id');
      const right = ReaderPageRotation(quarterTurns: 1, sourceAspectRatio: .5);
      const left = ReaderPageRotation(quarterTurns: 3, sourceAspectRatio: .75);
      store.savePageRotation('document-a', page, right);
      store.savePageRotation('document-b', page, left);
      store.rememberLastRead('document-b');
      store.save('series-a', const ReaderPreferences(doublePage: true));
      store.setDefaults(const ReaderPreferences(layout: 'continuous'));
      store.reset('series-a');
      final restored = ReaderPreferencesStore(file: file);
      expect(restored.lastReadDocumentId, 'document-b');
      expect(restored.forSeries('series-a').layout, 'continuous');
      expect(
        restored.rotationsForDocument('document-a')[page]!.toJson(),
        right.toJson(),
      );
      expect(
        restored.rotationsForDocument('document-b')[page]!.toJson(),
        left.toJson(),
      );
      expect(restored.rotationsForDocument('unrelated'), isEmpty);
      restored.savePageRotation('document-a', page, null);
      final reset = ReaderPreferencesStore(file: file);
      expect(reset.rotationsForDocument('document-a'), isEmpty);
      expect(reset.rotationsForDocument('document-b')[page]!.quarterTurns, 3);
      expect(reset.lastReadDocumentId, 'document-b');
    },
  );

  test(
    'bad rotation entries do not discard valid pages or legacy preferences',
    () {
      final dir = Directory.systemTemp.createTempSync('reader-rotations-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json')
        ..writeAsStringSync(
          jsonEncode({
            'defaults': const ReaderPreferences().toJson(),
            'series': {
              'custom': const ReaderPreferences(brightness: .6).toJson(),
            },
            'pageRotations': {
              'good-document': {
                'valid': {'quarterTurns': 1, 'sourceAspectRatio': .5},
                'invalid-angle': {'quarterTurns': 5, 'sourceAspectRatio': .5},
                'invalid-size': {'quarterTurns': 1, 'sourceAspectRatio': 0},
              },
              'invalid-document': 'invalid',
            },
          }),
        );
      final restored = ReaderPreferencesStore(file: file);
      expect(restored.lastReadDocumentId, isNull);
      expect(restored.forSeries('custom').brightness, .6);
      expect(restored.rotationsForDocument('good-document').keys, [
        const PageId('valid'),
      ]);
      expect(restored.rotationsForDocument('invalid-document'), isEmpty);
    },
  );

  test(
    'last read survives write failure in memory without losing saved rotation',
    () {
      final dir = Directory.systemTemp.createTempSync('reader-rotations-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      const page = PageId('page');
      store.savePageRotation(
        'document',
        page,
        const ReaderPageRotation(quarterTurns: 1, sourceAspectRatio: .5),
      );
      file.deleteSync();
      Directory(file.path).createSync();
      expect(() => store.rememberLastRead('document'), returnsNormally);
      expect(store.lastReadDocumentId, 'document');
      expect(
        () => store.savePageRotation('document', page, null),
        throwsA(isA<FileSystemException>()),
      );
      expect(store.rotationsForDocument('document')[page]!.quarterTurns, 1);
    },
  );

  test('restart retains defaults and isolates series overrides', () {
    final dir = Directory.systemTemp.createTempSync('reader-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/preferences.json');
    final store = ReaderPreferencesStore(file: file);
    store.setDefaults(
      const ReaderPreferences(
        layout: 'vertical',
        brightness: .5,
        turnEffect: 'curl',
      ),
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
    expect(restored.forSeries('b').turnEffect, 'curl');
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
