import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:comicnotes/features/folders/folder_settings.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes/features/reader/reader_preferences_persistence.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

void main() {
  test('debounce writes one snapshot with every change in the burst', () async {
    final directory = await Directory.systemTemp.createTemp('reader-debounce-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/preferences.json');
    final started = Completer<void>();
    var snapshots = 0;
    var latest = 0;
    final persistence = ReaderPreferencesPersistence(file, () {
      snapshots++;
      if (!started.isCompleted) started.complete();
      return {'latest': latest};
    });
    for (var index = 1; index <= 20; index++) {
      latest = index;
      persistence.changed();
    }
    expect(snapshots, 0);
    expect(await file.exists(), isFalse);
    await started.future.timeout(const Duration(seconds: 5));
    await persistence.flush();
    expect(snapshots, 1);
    expect(jsonDecode(await file.readAsString()), {'latest': 20});
    expect(File('${file.path}.tmp').existsSync(), isFalse);
  });

  test(
    'flush drains changes that arrive while a snapshot is writing',
    () async {
      final directory = await Directory.systemTemp.createTemp('reader-flush-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      addTearDown(store.dispose);
      store.rememberLastRead('first');
      store.save('series', const ReaderPreferences(brightness: .8));
      final original = store.flush();
      store.rememberLastRead('second');
      store.setDefaults(const ReaderPreferences(layout: 'continuous'));
      await Future.wait([original, store.flush()]);
      final read = ReaderPreferencesStore(file: file);
      addTearDown(read.dispose);
      expect(read.lastReadDocumentId, 'second');
      expect(read.defaults.layout, 'continuous');
      expect(read.forSeries('series').brightness, .8);
      expect(File('${file.path}.tmp').existsSync(), isFalse);
    },
  );

  test(
    'a split resume half matches the exact document progress after restart',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'reader-split-resume-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      addTearDown(store.dispose);
      final time = DateTime.utc(2026, 11, 22, 11, 30, 12, 345, 678);
      const page = PageId('spread');
      void save(String document, int? half) => store.saveSplitResumeHalf(
        document,
        fingerprint: 'verified-edition',
        pageId: page,
        progressUpdatedAt: time,
        halfFromLeft: half,
      );

      save('book', null);
      expect(await file.exists(), isFalse);
      save('book', 1);
      save('book', 0);
      save('another-book', 1);
      await store.flush();

      final reopened = ReaderPreferencesStore(file: file);
      addTearDown(reopened.dispose);
      int? resume({
        String document = 'book',
        String fingerprint = 'verified-edition',
        PageId pageId = page,
        DateTime? updatedAt,
      }) => reopened.splitResumeHalf(
        document,
        fingerprint: fingerprint,
        pageId: pageId,
        progressUpdatedAt: updatedAt ?? time,
      );

      expect(resume(updatedAt: time.toLocal()), 0);
      expect(resume(document: 'another-book'), 1);
      expect(resume(document: 'unknown'), isNull);
      expect(resume(fingerprint: 'revised-edition'), isNull);
      expect(resume(pageId: const PageId('different-spread')), isNull);
      expect(
        resume(updatedAt: time.add(const Duration(microseconds: 1))),
        isNull,
      );

      reopened.saveSplitResumeHalf(
        'book',
        fingerprint: 'revised-edition',
        pageId: const PageId('different-spread'),
        progressUpdatedAt: time,
        halfFromLeft: null,
      );
      expect(resume(), isNull);
      expect(resume(document: 'another-book'), 1);
      await reopened.flush();
      final reset = ReaderPreferencesStore(file: file);
      addTearDown(reset.dispose);
      expect(
        reset.splitResumeHalf(
          'book',
          fingerprint: 'verified-edition',
          pageId: page,
          progressUpdatedAt: time,
        ),
        isNull,
      );
    },
  );

  test(
    'malformed split resume entries preserve valid records and preferences',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'reader-split-resume-invalid-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final time = DateTime.utc(2026);
      final record = {
        'fingerprint': 'verified-edition',
        'pageId': 'spread',
        'progressMicros': time.microsecondsSinceEpoch,
        'halfFromLeft': 1,
      };
      final file = File('${directory.path}/preferences.json');
      await file.writeAsString(
        jsonEncode({
          'defaults': const ReaderPreferences(fit: 'width').toJson(),
          'series': {},
          'splitResumeHalves': {
            'valid': record,
            'bad-half': {...record, 'halfFromLeft': 2},
            'bad-time': {...record, 'progressMicros': 'invalid'},
            'no-page': {...record, 'pageId': ''},
            'no-fingerprint': {...record, 'fingerprint': ''},
            'not-an-object': 1,
          },
        }),
      );
      final store = ReaderPreferencesStore(file: file);
      addTearDown(store.dispose);
      int? resume(String id) => store.splitResumeHalf(
        id,
        fingerprint: 'verified-edition',
        pageId: const PageId('spread'),
        progressUpdatedAt: time,
      );

      expect(store.defaults.fit, 'width');
      expect(resume('valid'), 1);
      for (final id in [
        'bad-half',
        'bad-time',
        'no-page',
        'no-fingerprint',
        'not-an-object',
      ]) {
        expect(resume(id), isNull, reason: id);
      }
    },
  );

  test(
    'split resume validates halves and retries a failed snapshot without data loss',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'reader-split-resume-write-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      addTearDown(store.dispose);
      final time = DateTime.utc(2026);
      var notifications = 0;
      store.addListener(() => notifications++);
      void save(int half) => store.saveSplitResumeHalf(
        'book',
        fingerprint: 'verified-edition',
        pageId: const PageId('spread'),
        progressUpdatedAt: time,
        halfFromLeft: half,
      );

      expect(() => save(2), throwsRangeError);
      save(0);
      await store.flush();
      final original = await file.readAsString();
      final blocked = await Directory('${file.path}.tmp').create();
      expect(() => save(0), returnsNormally);
      save(1);
      await expectLater(store.flush(), throwsA(isA<FileSystemException>()));
      expect(await file.readAsString(), original);
      expect(
        store.splitResumeHalf(
          'book',
          fingerprint: 'verified-edition',
          pageId: const PageId('spread'),
          progressUpdatedAt: time,
        ),
        1,
      );
      expect(notifications, 0);
      await blocked.delete();
      await store.flush();
      expect(await file.readAsString(), isNot(original));
    },
  );

  test(
    'annotation default and explicit series scope survive reload and reset',
    () async {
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
      await store.flush();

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
      await restored.flush();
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
    () async {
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
      await store.flush();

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
      await restored.flush();
      final reset = ReaderPreferencesStore(file: file);
      addTearDown(reset.dispose);
      expect(reset.gutterMarksForDocument('document-a'), isEmpty);
      expect(reset.gutterMarksForDocument('document-b'), contains(spread));
    },
  );

  test(
    'restart isolates rotations by document and stable page, preserving reading defaults and last read',
    () async {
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
      await store.flush();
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
      await restored.flush();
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
    () async {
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
      await store.flush();
      final blocked = await Directory('${file.path}.tmp').create();
      expect(() => store.rememberLastRead('document'), returnsNormally);
      expect(store.lastReadDocumentId, 'document');
      await expectLater(store.flush(), throwsA(isA<FileSystemException>()));
      expect(store.rotationsForDocument('document')[page]!.quarterTurns, 1);
      final committed = ReaderPreferencesStore(file: file);
      addTearDown(committed.dispose);
      expect(committed.lastReadDocumentId, isNull);
      expect(committed.rotationsForDocument('document')[page]!.quarterTurns, 1);
      await blocked.delete();
      await store.flush();
      expect(ReaderPreferencesStore(file: file).lastReadDocumentId, 'document');
    },
  );

  test('restart retains defaults and isolates series overrides', () async {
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
    await store.flush();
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
    await restored.flush();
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
    () async {
      const automatic = ReaderPreferences(doublePage: true);
      const stock = ReaderPreferences();
      final dir = Directory.systemTemp.createTempSync('reader-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      store.save('single', stock);
      await store.flush();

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
      await reopened.flush();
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

  test('phone defaults split wide pages and yield to saved choices', () async {
    final dir = await Directory.systemTemp.createTemp('phone-reader-settings-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/preferences.json');
    const stock = ReaderPreferences();
    const automatic = ReaderPreferences(direction: 'rightToLeft');
    await file.writeAsString(
      jsonEncode({
        'version': 1,
        'defaults': stock.toJson(),
        'series': {'unsplit': stock.toJson()},
      }),
    );

    ReaderPreferencesStore openPhoneStore() {
      final store = ReaderPreferencesStore(file: file, defaultSplitWide: true);
      addTearDown(store.dispose);
      return store;
    }

    final phone = openPhoneStore();
    expect(phone.defaults.doublePage, isFalse);
    expect(phone.defaults.splitWide, isTrue);
    expect(phone.forSeries('new').splitWide, isTrue);
    expect(
      phone.forSeries('new', automatic: automatic).toJson(),
      automatic.toJson(),
    );
    expect(phone.forSeries('unsplit').splitWide, isFalse);

    phone.rememberLastRead('unsplit');
    await phone.flush();
    final reopened = openPhoneStore();
    expect(reopened.defaults.splitWide, isTrue);
    expect(
      reopened.forSeries('new', automatic: automatic).direction,
      'rightToLeft',
    );

    reopened.setDefaults(const ReaderPreferences(doublePage: true));
    await reopened.flush();
    final withCustomDefaults = openPhoneStore();
    expect(withCustomDefaults.defaults.splitWide, isFalse);
    expect(
      withCustomDefaults.forSeries('new', automatic: automatic).doublePage,
      isTrue,
    );
    expect(
      withCustomDefaults.forSeries('new', automatic: automatic).direction,
      'rightToLeft',
    );
    expect(
      withCustomDefaults.forSeries('unsplit', automatic: automatic).direction,
      'rightToLeft',
    );
    expect(withCustomDefaults.forSeries('unsplit').doublePage, isFalse);
  });

  test(
    'changing global reading defaults keeps existing series overrides',
    () async {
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
      await store.flush();
      final reopened = ReaderPreferencesStore(file: file);
      expect(reopened.forSeries('custom').direction, 'rightToLeft');
      expect(reopened.forSeries('custom').doublePage, isTrue);
      expect(reopened.forSeries('new').layout, 'continuous');
      expect(reopened.forSeries('new').brightness, .7);
    },
  );

  test(
    'failed snapshot leaves the committed defaults and overrides intact',
    () async {
      final dir = Directory.systemTemp.createTempSync('reader-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      addTearDown(store.dispose);
      store.save('custom', const ReaderPreferences(direction: 'rightToLeft'));
      await store.flush();
      final committed = await file.readAsString();
      final blocked = await Directory('${file.path}.tmp').create();
      store.setDefaults(const ReaderPreferences(layout: 'continuous'));
      store.save('custom', const ReaderPreferences(direction: 'leftToRight'));
      store.reset('custom');
      await expectLater(store.flush(), throwsA(isA<FileSystemException>()));
      expect(await file.readAsString(), committed);
      expect(store.defaults.layout, 'continuous');
      expect(store.forSeries('custom').direction, isNull);
      await blocked.delete();
      await store.flush();
      final restored = ReaderPreferencesStore(file: file);
      addTearDown(restored.dispose);
      expect(restored.defaults.layout, 'continuous');
      expect(restored.forSeries('custom').direction, isNull);
    },
  );
}
