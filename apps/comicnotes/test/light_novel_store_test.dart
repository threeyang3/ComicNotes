import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _series = SeriesId('series');
const _publication = PublicationId('volume-1');
const _document = DocumentId('original-epub');
const _translation = DocumentId('translation-epub');
const _anchor = LightNovelTextAnchor(
  documentId: _document,
  fingerprint: 'epub-text-v1:original',
  cfi: 'epubcfi(/6/2[first]!/4/2/1:12,/1:12,/1:30)',
  href: 'OPS/first%20chapter.xhtml#paragraph',
  quote: '所选正文。\n第二行仍保留原有换行。',
  prefix: '前面的文字',
  suffix: '后面的文字',
  chapterTitle: '第一章',
);

void main() {
  Future<File> preferencesFile() async {
    final workspace = await Directory.systemTemp.createTemp(
      'light-novel-store-',
    );
    addTearDown(() => workspace.delete(recursive: true));
    return File('${workspace.path}/${LightNovelStore.fileName}');
  }

  LightNovelStore store({
    File? file,
    Object? json,
    DateTime Function()? clock,
  }) {
    final value = LightNovelStore(file: file, json: json, clock: clock);
    addTearDown(value.dispose);
    return value;
  }

  LightNovelTextNote addNote(
    LightNovelStore value, {
    SeriesId series = _series,
    PublicationId publication = _publication,
    LightNovelTextAnchor anchor = _anchor,
    String body = '',
  }) => value.addNote(
    seriesId: series,
    publicationId: publication,
    anchor: anchor,
    kind: LightNovelNoteKind.excerpt,
    body: body,
  );

  test('default is absent and disabled without touching the file', () async {
    final file = await preferencesFile();
    final value = store(file: file);
    expect(value.installed, isFalse);
    expect(value.enabled, isFalse);
    expect(value.schemaVersion, 1);
    expect(value.moduleVersion, '1.0.0');
    expect(value.loadError, isNull);
    expect(value.notes(), isEmpty);
    expect(file.existsSync(), isFalse);
    expect(() => value.classifySeries(_series), throwsStateError);
    expect(() => addNote(value), throwsStateError);
    expect(file.existsSync(), isFalse);
  });

  test(
    'disable and uninstall retain all associations editions and notes',
    () async {
      final file = await preferencesFile();
      final value = store(file: file)..install();
      value.classifySeries(_series);
      value.saveEdition(
        const LightNovelEdition(
          seriesId: _series,
          publicationId: _publication,
          documentId: _document,
          language: 'ja',
          kind: LightNovelEditionKind.original,
          publisher: '出版社',
          imprint: '文库',
          revision: '修订第 2 版',
          extras: '电子版附赠短篇',
        ),
      );
      final note = addNote(value, body: '这段留下了伏笔。');
      value.disable();
      expect(value.installed, isTrue);
      expect(value.enabled, isFalse);
      expect(() => value.removeNote(note.id), throwsStateError);
      expect(value.noteFor(note.id)!.body, '这段留下了伏笔。');
      value.uninstall();
      final reopened = store(file: file);
      expect(reopened.installed, isFalse);
      expect(reopened.enabled, isFalse);
      expect(reopened.isLightNovelSeries(_series), isTrue);
      expect(reopened.editionFor(_document)!.extras, '电子版附赠短篇');
      expect(reopened.notes().single.anchor.toJson(), _anchor.toJson());
      reopened.enable();
      expect(reopened.installed, isTrue);
      expect(reopened.enabled, isTrue);
      expect(reopened.notes().single.id, note.id);
      expect(jsonDecode(file.readAsStringSync())['moduleVersion'], '1.0.0');
    },
  );

  test(
    'classification is one atomic selection and removal does not cascade',
    () async {
      final file = await preferencesFile();
      final value = store(file: file)..install();
      var changes = 0;
      value.addListener(() => changes++);
      value.setSeriesIds([_series, const SeriesId('second'), _series]);
      expect(changes, 1);
      expect(value.seriesIds, {_series, const SeriesId('second')});
      expect(
        () => value.seriesIds.add(const SeriesId('mutated')),
        throwsUnsupportedError,
      );
      value.saveEdition(
        const LightNovelEdition(
          seriesId: _series,
          publicationId: _publication,
          documentId: _document,
        ),
      );
      final note = addNote(value);
      value.classifySeries(_series, lightNovel: false);
      expect(value.isLightNovelSeries(_series), isFalse);
      expect(value.noteFor(note.id), isNotNull);
      expect(value.editionFor(_document), isNotNull);
      value.removeEdition(_document);
      expect(value.editionFor(_document), isNull);
      expect(value.noteFor(note.id), isNotNull);
    },
  );

  test(
    'identical edition descriptions remain distinct for separate documents',
    () {
      final value = store()..install();
      const edition = LightNovelEdition(
        seriesId: _series,
        publicationId: _publication,
        documentId: _document,
        language: 'zh-Hans',
      );
      value.saveEdition(edition);
      value.saveEdition(edition.copyWith(documentId: _translation));
      expect(value.editions(publicationId: _publication), hasLength(2));
      expect(
        value.editionFor(_document)!.kind,
        LightNovelEditionKind.unspecified,
      );
      value.saveEdition(
        edition.copyWith(kind: LightNovelEditionKind.officialTranslation),
      );
      expect(
        value.editionFor(_translation)!.kind,
        LightNovelEditionKind.unspecified,
      );
      expect(() => value.editions().clear(), throwsUnsupportedError);
      final restored = store(json: jsonDecode(jsonEncode(value.toJson())));
      expect(restored.editions(), hasLength(2));
      expect(restored.toJson(), value.toJson());
    },
  );

  test('notes filter by exact series volume document and content revision', () {
    final value = store()..install();
    final original = addNote(value);
    addNote(
      value,
      anchor: _anchor.copyWith(
        documentId: _translation,
        fingerprint: 'epub-text-v1:translation',
      ),
    );
    addNote(
      value,
      anchor: _anchor.copyWith(fingerprint: 'epub-text-v1:revision-2'),
    );
    addNote(
      value,
      series: const SeriesId('other-series'),
      publication: const PublicationId('other-volume'),
    );
    expect(value.notes(seriesId: _series), hasLength(3));
    expect(value.notes(publicationId: _publication), hasLength(3));
    expect(value.notes(documentId: _translation), hasLength(1));
    expect(
      value.notes(documentId: _document, fingerprint: _anchor.fingerprint),
      hasLength(2),
    );
    expect(
      value
          .notes(
            seriesId: _series,
            documentId: _document,
            fingerprint: _anchor.fingerprint,
          )
          .single
          .id,
      original.id,
    );
    expect(_anchor.matches(_document, 'another-fingerprint'), isFalse);
    expect(_anchor.matches(_translation, _anchor.fingerprint), isFalse);
    expect(_anchor.matches(_document, _anchor.fingerprint), isTrue);
    expect(() => value.notes().clear(), throwsUnsupportedError);
  });

  test(
    'quote comments and tags update without rebinding document identity',
    () {
      var clock = DateTime.utc(2026, 11, 18, 10);
      final value = store(clock: () => clock)..install();
      final note = addNote(value);
      clock = clock.add(const Duration(minutes: 4));
      final changed = value.updateNote(
        note.id,
        anchor: note.anchor.copyWith(quote: '校订后的摘录文字'),
        kind: LightNovelNoteKind.note,
        body: '评论\n第二行',
        tags: ['人物', '  伏笔  ', '人物'],
      );
      expect(changed.anchor.quote, '校订后的摘录文字');
      expect(changed.anchor.cfi, note.anchor.cfi);
      expect(changed.body, '评论\n第二行');
      expect(changed.tags, ['人物', '伏笔']);
      expect(changed.createdAt, note.createdAt);
      expect(changed.updatedAt, clock);
      expect(() => changed.tags.add('不可变'), throwsUnsupportedError);
      expect(
        () => value.updateNote(
          note.id,
          anchor: _anchor.copyWith(documentId: _translation),
        ),
        throwsFormatException,
      );
      expect(
        () => value.updateNote(
          note.id,
          anchor: _anchor.copyWith(fingerprint: 'new-version'),
        ),
        throwsFormatException,
      );
      clock = clock.subtract(const Duration(days: 1));
      final afterClockChange = value.updateNote(note.id, body: '时钟回拨后继续编辑');
      expect(afterClockChange.updatedAt, changed.updatedAt);
      final roundTrip = LightNovelTextNote.fromJson(
        jsonDecode(jsonEncode(afterClockChange.toJson())),
      );
      expect(roundTrip.toJson(), afterClockChange.toJson());
      value.removeNote(note.id);
      expect(value.notes(), isEmpty);
      expect(
        () => value.updateNote(note.id, body: 'missing'),
        throwsStateError,
      );
    },
  );

  test(
    'new excerpts require CFI but historical href-only notes stay readable',
    () {
      final value = store()..install();
      final fallback = LightNovelTextAnchor.fromJson(
        _anchor.toJson()..remove('cfi'),
      );
      expect(() => addNote(value, anchor: fallback), throwsFormatException);
      final note = addNote(value);
      // This fixture represents the historical file before sync metadata was
      // introduced. New files verify visible contents against revision digests.
      final snapshot = value.toJson()..remove('readingSync');
      final notes = snapshot['notes'] as List;
      ((notes.single as Map)['anchor'] as Map).remove('cfi');
      final restored = store(json: snapshot);
      expect(restored.loadError, isNull);
      expect(restored.noteFor(note.id)!.anchor.displayTarget, _anchor.href);
      restored.updateNote(
        note.id,
        body: '历史摘录仍可修改评论',
        kind: LightNovelNoteKind.note,
      );
      expect(restored.noteFor(note.id)!.body, '历史摘录仍可修改评论');
      restored.updateNote(note.id, body: '', kind: LightNovelNoteKind.excerpt);
      expect(restored.noteFor(note.id)!.kind, LightNovelNoteKind.excerpt);
      expect(restored.noteFor(note.id)!.anchor.displayTarget, _anchor.href);
    },
  );

  test(
    'failed atomic writes keep state and listeners unchanged and remove temporary files',
    () async {
      final file = await preferencesFile();
      final value = store(file: file)..install();
      value.classifySeries(_series);
      final before = value.toJson();
      final savedBytes = file.readAsBytesSync();
      final saved = file.renameSync('${file.path}.saved');
      final blockingDirectory = Directory(file.path)..createSync();
      File('${blockingDirectory.path}/keep').writeAsStringSync('retain');
      var changes = 0;
      value.addListener(() => changes++);
      expect(
        () => value.setSeriesIds([const SeriesId('replacement')]),
        throwsA(isA<FileSystemException>()),
      );
      expect(value.toJson(), before);
      expect(changes, 0);
      expect(() => value.uninstall(), throwsA(isA<FileSystemException>()));
      expect(value.toJson(), before);
      expect(changes, 0);
      expect(
        file.parent.listSync().where((item) => item.path.endsWith('.tmp')),
        isEmpty,
      );
      expect(saved.readAsBytesSync(), savedBytes);
      blockingDirectory.deleteSync(recursive: true);
      saved.renameSync(file.path);
      value.classifySeries(const SeriesId('replacement'));
      expect(changes, 1);
    },
  );

  test(
    'interleaved synchronous changes publish only complete snapshots',
    () async {
      final file = await preferencesFile();
      final value = store(file: file)..install();
      var notifications = 0;
      value.addListener(() {
        notifications++;
        expect(jsonDecode(file.readAsStringSync()), value.toJson());
      });
      await Future.wait([
        for (var i = 0; i < 12; i++)
          Future<void>(() {
            value.classifySeries(SeriesId('series-$i'));
            addNote(value, body: '笔记 $i');
          }),
      ]);
      expect(notifications, 24);
      expect(value.seriesIds, hasLength(12));
      expect(value.notes(), hasLength(12));
      expect(store(file: file).toJson(), value.toJson());
      final detached = value.toJson();
      (detached['notes'] as List).clear();
      expect(value.notes(), hasLength(12));
    },
  );

  test(
    'corrupt or newer files report errors and are not overwritten',
    () async {
      final file = await preferencesFile();
      const broken = '{"schemaVersion":';
      file.writeAsStringSync(broken);
      final value = store(file: file);
      expect(value.loadError, isNotNull);
      expect(value.enabled, isFalse);
      expect(value.canWrite, isFalse);
      expect(value.install, throwsStateError);
      expect(file.readAsStringSync(), broken);
      final valid = store()..install();
      valid.classifySeries(_series);
      final future = valid.toJson()..['schemaVersion'] = 2;
      expect(() => value.replaceFromJson(future), throwsFormatException);
      expect(file.readAsStringSync(), broken);
      value.replaceFromJson(valid.toJson());
      expect(value.loadError, isNull);
      expect(value.enabled, isTrue);
      expect(value.seriesIds, {_series});
      final nextVersion = store(json: future);
      expect(nextVersion.loadError, isNotNull);
      expect(nextVersion.enabled, isFalse);
    },
  );

  test(
    'invalid duplicate records reject an import without dropping valid notes',
    () {
      final value = store()..install();
      addNote(value);
      final before = value.toJson();
      final duplicate = value.toJson();
      final notes = duplicate['notes'] as List;
      notes.add(notes.single);
      expect(() => value.replaceFromJson(duplicate), throwsFormatException);
      expect(value.toJson(), before);
      final invalidState = value.toJson()..['installed'] = false;
      expect(() => value.replaceFromJson(invalidState), throwsFormatException);
      expect(value.toJson(), before);
      final invalidKind = value.toJson();
      ((invalidKind['notes'] as List).single as Map)['kind'] =
          'image-rectangle';
      expect(() => value.replaceFromJson(invalidKind), throwsFormatException);
      expect(value.toJson(), before);
    },
  );

  test(
    'text metadata and semantic anchor bounds reject unsafe or oversized values',
    () {
      for (final href in [
        'https://example.com/chapter',
        '../chapter.xhtml',
        'OPS/%2e%2e/chapter.xhtml',
        'OPS/%2Fchapter.xhtml',
        'OPS/chapter.xhtml?remote=1',
        '/OPS/chapter.xhtml',
        'OPS\\chapter.xhtml',
      ]) {
        expect(
          () => LightNovelTextAnchor.fromJson({
            ..._anchor.toJson(),
            'href': href,
          }),
          throwsFormatException,
          reason: href,
        );
      }
      final special = LightNovelTextAnchor.fromJson({
        ..._anchor.toJson(),
        'href': 'OPS/%25%23%3F.xhtml#note',
      });
      expect(special.href, 'OPS/%25%23%3F.xhtml#note');
      expect(() => _anchor.copyWith(quote: '文' * 8193), throwsFormatException);
      expect(() => _anchor.copyWith(prefix: '前' * 129), throwsFormatException);
      expect(() => _anchor.copyWith(suffix: '后' * 129), throwsFormatException);
      expect(
        () => _anchor.copyWith(cfi: 'javascript:alert(1)'),
        throwsFormatException,
      );
      expect(() => _anchor.copyWith(fingerprint: ''), throwsFormatException);
      final value = store()..install();
      final note = addNote(value);
      expect(
        () => value.updateNote(note.id, body: 'x' * 16001),
        throwsFormatException,
      );
      expect(
        () => value.updateNote(note.id, tags: List.generate(17, (i) => '$i')),
        throwsFormatException,
      );
      expect(
        () => value.updateNote(note.id, tags: ['标' * 65]),
        throwsFormatException,
      );
      expect(
        () => value.saveEdition(
          const LightNovelEdition(
            seriesId: _series,
            publicationId: _publication,
            documentId: _document,
            language: '正式中文版',
          ),
        ),
        throwsFormatException,
      );
      expect(value.noteFor(note.id)!.body, isEmpty);
    },
  );

  test(
    'capacity failure preserves prior data instead of evicting user records',
    () {
      final value = store()..install();
      value.classifySeries(_series);
      final before = value.toJson();
      expect(
        () => value.setSeriesIds(
          List.generate(
            LightNovelStore.maximumSeries + 1,
            (i) => SeriesId('s-$i'),
          ),
        ),
        throwsFormatException,
      );
      expect(value.toJson(), before);
      final oversizedRows = value.toJson()
        ..['notes'] = List.filled(LightNovelStore.maximumNotes + 1, null);
      expect(() => value.replaceFromJson(oversizedRows), throwsFormatException);
      expect(value.toJson(), before);
    },
  );

  test(
    'aggregate snapshot and file bounds reject large data before restoring it',
    () async {
      final value = store()..install();
      final note = addNote(value);
      final before = value.toJson();
      final large = value.toJson();
      final body = 'x' * 16000;
      final quote = '文' * 8192;
      large['notes'] = [
        for (var i = 0; i < 500; i++)
          {
            ...note.toJson(),
            'id': 'note-$i',
            'body': body,
            'anchor': {...note.anchor.toJson(), 'quote': quote},
          },
      ];
      expect(() => value.replaceFromJson(large), throwsFormatException);
      expect(value.toJson(), before);
      final restored = store(json: large);
      expect(restored.enabled, isFalse);
      expect(restored.notes(), isEmpty);
      expect(restored.loadError, contains('16 MiB'));

      final file = await preferencesFile();
      final output = file.openSync(mode: FileMode.write);
      try {
        output.truncateSync(LightNovelStore.maximumFileBytes + 1);
      } finally {
        output.closeSync();
      }
      final oversizedFile = store(file: file);
      expect(oversizedFile.loadError, contains('16 MiB'));
      expect(oversizedFile.install, throwsStateError);
      expect(file.lengthSync(), LightNovelStore.maximumFileBytes + 1);
    },
  );
}
