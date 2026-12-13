import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editorial_fixture.dart';

const _originalFields = <String, String?>{
  'Title': 'Original',
  'Publisher': 'Original publisher',
  'GTIN': '9781861972712',
  'Year': '2001',
  'Month': '01',
  'Day': '02',
  'Manga': 'YesAndRightToLeft',
  'Web': 'https://example.com/original',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({EditorialSession session, _MetadataNative native, File source})>
  exportFixture({
    Map<String, String?> initial = _originalFields,
    bool managedCopy = false,
  }) async {
    final root = await Directory.systemTemp.createTemp('editorial-metadata-');
    addTearDown(() => root.delete(recursive: true));
    final source = File('${root.path}/source.cbz');
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
    );
    final archive = Archive();
    for (var i = 0; i < 3; i++) {
      archive.addFile(ArchiveFile.bytes('$i.png', png));
    }
    archive.addFile(ArchiveFile.bytes('ComicInfo.xml', _xml(initial)));
    await source.writeAsBytes(ZipEncoder().encode(archive));
    final local = managedCopy
        ? await source.copy('${root.path}/managed.cbz')
        : source;
    final document = await CbzDocument.open(local.path, id: editorialBook);
    final fixture = EditorialFixture(
      document: document,
      replica: managedCopy
          ? DocumentReplica(
              id: const DocumentReplicaId('managed-copy'),
              documentId: editorialBook,
              sourceId: const SourceId('test-local'),
              locator: SourceLocator(local.path),
              kind: DocumentReplicaKind.managedLocal,
              availability: DocumentAvailability.available,
            )
          : null,
      originLocations: managedCopy ? [source.path] : const [],
    );
    addTearDown(fixture.close);
    final native = _MetadataNative(root, initial);
    return (
      session: EditorialSession(
        catalog: fixture.catalog,
        document: document,
        native: native,
        localPath: local.path,
      ),
      native: native,
      source: source,
    );
  }

  test(
    'MangaTag v1 preserves a reviewed tree, history, clears and separate numbers',
    () async {
      final f = await exportFixture(
        initial: {..._originalFields, 'Number': '27', 'Volume': '2'},
      );
      final original = f.session;
      final page = original.document.pageAt(1);
      original.setField(EditorialField.publisher, 'Reviewed');
      original.setField(EditorialField.issue, '27a');
      original.setField(EditorialField.number, '3');
      original.setField(EditorialField.translator, 'Translator');
      original.setField(EditorialField.comicInfoVolume, '4');
      original.replaceChapters([
        EditorialChapter(
          id: 'parent',
          title: 'Arc',
          pageIndex: 1,
          pageId: page.id.value,
        ),
        EditorialChapter(
          id: 'child',
          title: 'Part',
          number: '03',
          parentId: 'parent',
          pageIndex: 1,
          pageId: page.id.value,
        ),
      ]);
      final text = await original.mangaTagJSON();
      final raw = jsonDecode(text) as Map<String, dynamic>;
      expect(raw['metadata'], containsPair('publisher', 'Reviewed'));
      expect(raw['metadata'], containsPair('issue', '27a'));
      expect(raw['metadata'], containsPair('volume', '3'));
      expect(raw['metadata'], containsPair('comicinfo_series_volume', '4'));
      expect(raw['metadata'], containsPair('translator', 'Translator'));
      expect(raw['metadata'], containsPair('direction', 'rtl'));
      expect(raw['ids'], hasLength(3));
      expect(raw['chapters'][1]['parent_id'], 'parent');
      expect(raw['chapters'][1]['title'], 'Part');
      expect(raw['chapters'][1]['number'], '03');
      final opened = withMangaTagSidecar(
        original.document,
        text,
        format: 'cbz',
        fileSha256: raw['sha256'],
      );
      final roundtrip = EditorialSession(
        catalog: original.catalog,
        document: opened,
        native: f.native,
        localPath: f.source.path,
      );
      expect(roundtrip.history.current.chapters.last.parentId, 'parent');
      expect(roundtrip.history.current.chapters.last.displayTitle, '03 · Part');
      expect(roundtrip.displayedFields[EditorialField.publisher], 'Reviewed');
      roundtrip.setField(EditorialField.publisher, null);
      final cleared = jsonDecode(await roundtrip.mangaTagJSON());
      expect(cleared['metadata']['publisher'], '');
      expect(cleared['history']['publisher'].last['value'], 'Reviewed');
      expect(cleared['ids'], raw['ids']);
      expect(cleared['chapters'][1]['parent_id'], 'parent');
      expect(comicInfoWriteFields(original.history.current.metadata), {
        'Publisher': 'Reviewed',
        'Number': '27a',
        'Volume': '4',
        'Translator': 'Translator',
      });
      expect(comicInfoWriteFields({EditorialField.number: '6'}), isEmpty);
    },
  );

  test(
    'metadata-only sidecar does not clear a native table of contents',
    () async {
      final f = await exportFixture();
      f.session.setField(EditorialField.publisher, 'Manual');
      expect(
        jsonDecode(await f.session.mangaTagJSON()).containsKey('chapters'),
        isFalse,
      );
      f.session.replaceChapters([]);
      expect(jsonDecode(await f.session.mangaTagJSON())['chapters'], isEmpty);
    },
  );

  test(
    'writes the MangaTag beside the original and protects both files',
    () async {
      final fixture = await exportFixture(managedCopy: true);
      final sourceBytes = await fixture.source.readAsBytes();
      final session = fixture.session;
      final approved = EditorialChapter.manual(
        title: '第一话',
        pageIndex: 1,
        pageId: session.document.pageAt(1).id.value,
      );
      session.replaceChapters([approved]);

      final output = await session.writeMangaTagBesideOriginal();
      expect(output, '${fixture.source.path}$mangaTagSidecarSuffix');
      final sidecar = File(output);
      final raw = await sidecar.readAsString();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      expect(data['sha256'], sha256.convert(sourceBytes).toString());
      expect(data['chapters'].single['start']['index'], 1);
      expect(
        await File('${session.localPath}$mangaTagSidecarSuffix').exists(),
        isFalse,
      );
      expect(await fixture.source.readAsBytes(), sourceBytes);
      expect(await File(session.localPath!).readAsBytes(), sourceBytes);

      session.replaceChapters([approved.copyWith(title: '不应覆盖')]);
      await expectLater(
        session.writeMangaTagBesideOriginal(),
        throwsStateError,
      );
      expect(await sidecar.readAsString(), raw);
      expect(await fixture.source.readAsBytes(), sourceBytes);
    },
  );

  test(
    'document fields distinguish absent Manga from explicit reading direction',
    () async {
      for (final value in <String?, String?>{
        null: null,
        'No': null,
        'Yes': 'leftToRight',
        'YesAndRightToLeft': 'rightToLeft',
      }.entries) {
        final fixture = await exportFixture(
          initial: {..._originalFields, 'Manga': value.key},
        );
        expect(
          fixture.session.displayedFields[EditorialField.readingDirection],
          value.value,
          reason: 'Manga=${value.key}',
        );
      }
    },
  );

  for (final direction in ['rightToLeft', 'leftToRight']) {
    test('CBZ metadata round-trip verifies GTIN date and $direction', () async {
      final fixture = await exportFixture();
      final session = fixture.session;
      final originalBytes = await fixture.source.readAsBytes();
      final changes = {
        EditorialField.title: '风 & <谷>',
        EditorialField.isbn: '978-0-306-40615-7',
        EditorialField.releaseDate: '2024-02-29',
        EditorialField.readingDirection: direction,
        EditorialField.summary: '第一行\r\n第二行\r第三行',
        EditorialField.sourceLinks: 'https://example.com/reviewed',
        EditorialField.aliases: '仅保存在完整 JSON 的补充别名',
        EditorialField.japanesePublisher: '仅属于日版的出版社',
      };
      for (final field in changes.entries) {
        session.setField(field.key, field.value);
      }
      // XML serializers may normalize newlines without changing text meaning.
      fixture.native.mutateOutput = (fields) => fields['Summary'] =
          fields['Summary']?.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      final output = await session.stageCopy();
      final checked = await CbzDocument.open(output.path, id: editorialBook);
      try {
        final fields = documentEditorialFields(checked);
        expect(fields[EditorialField.title], '风 & <谷>');
        expect(fields[EditorialField.isbn], '9780306406157');
        expect(fields[EditorialField.releaseDate], '2024-02-29');
        expect(fields[EditorialField.readingDirection], direction);
        expect(fields[EditorialField.summary], '第一行\n第二行\n第三行');
        expect(
          fields[EditorialField.sourceLinks],
          'https://example.com/reviewed',
        );
        expect(fixture.native.receivedFields['Month'], '02');
        expect(fixture.native.receivedFields['Day'], '29');
        expect(fixture.native.receivedFields.containsKey('aliases'), isFalse);
      } finally {
        await checked.close();
      }
      expect(await fixture.source.readAsBytes(), originalBytes);
      expect(fixture.native.discarded, isFalse);
    });
  }

  test('CBZ metadata round-trip accepts explicit clears', () async {
    final fixture = await exportFixture();
    const cleared = [
      EditorialField.publisher,
      EditorialField.isbn,
      EditorialField.releaseDate,
      EditorialField.readingDirection,
      EditorialField.sourceLinks,
    ];
    for (final field in cleared) {
      fixture.session.setField(field, null);
    }
    final output = await fixture.session.stageCopy();
    final checked = await CbzDocument.open(output.path, id: editorialBook);
    try {
      final fields = documentEditorialFields(checked);
      for (final field in cleared) {
        expect(fields[field], isNull, reason: field.name);
      }
      expect(checked.rightToLeft, isFalse);
      expect(checked.embeddedComicInfo!.isManga, isFalse);
      expect(
        fixture.native.receivedFields.keys,
        containsAll(['Year', 'Month', 'Day', 'Manga']),
      );
      expect(fixture.native.receivedFields.values, everyElement(isNull));
    } finally {
      await checked.close();
    }
  });

  test('ignored metadata edits discard the staged copy', () async {
    final fixture = await exportFixture();
    fixture.session.setField(EditorialField.publisher, 'Reviewed publisher');
    fixture.native.ignoreEdits = true;
    await expectLater(fixture.session.stageCopy(), throwsStateError);
    expect(fixture.native.discarded, isTrue);
    expect(await fixture.native.output.exists(), isFalse);
  });

  test(
    'missing Manga cannot satisfy an explicitly requested left direction',
    () async {
      final fixture = await exportFixture();
      fixture.session.setField(EditorialField.readingDirection, 'leftToRight');
      fixture.native.mutateOutput = (fields) => fields.remove('Manga');
      await expectLater(fixture.session.stageCopy(), throwsStateError);
      expect(fixture.native.discarded, isTrue);
      expect(await fixture.native.output.exists(), isFalse);
    },
  );

  test(
    'a clear that keeps the previous date is rejected and discarded',
    () async {
      final fixture = await exportFixture();
      fixture.session.setField(EditorialField.releaseDate, null);
      fixture.native.ignoreEdits = true;
      await expectLater(fixture.session.stageCopy(), throwsStateError);
      expect(fixture.native.discarded, isTrue);
      expect(await fixture.native.output.exists(), isFalse);
    },
  );

  test('missing ComicInfo cannot pass an all-null metadata check', () async {
    final fixture = await exportFixture();
    fixture.session.setField(EditorialField.publisher, null);
    fixture.native.omitComicInfo = true;
    await expectLater(fixture.session.stageCopy(), throwsStateError);
    expect(fixture.native.discarded, isTrue);
    expect(await fixture.native.output.exists(), isFalse);
  });
}

List<int> _xml(Map<String, String?> fields) => utf8.encode(
  '<ComicInfo>${fields.entries.where((field) => field.value != null).map((field) => '<${field.key}>${const HtmlEscape().convert(field.value!)}</${field.key}>').join()}</ComicInfo>',
);

/// Produces real CBZs for the app parser without using a platform-channel mock
/// as the round-trip oracle. Individual failures simulate a faulty writer.
class _MetadataNative extends EditorialTestNative {
  _MetadataNative(this.root, this.initial);
  final Directory root;
  final Map<String, String?> initial;
  Map<String, String?> receivedFields = {};
  bool ignoreEdits = false, omitComicInfo = false, discarded = false;
  void Function(Map<String, String?>)? mutateOutput;
  File get output => File('${root.path}/staged.cbz');

  @override
  Future<String> fileDigest(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();

  @override
  Future<StagedComicCopy> stageCBZ({
    required String source,
    required int pageCount,
    required Map<String, String?> fields,
    List<Map<String, Object?>>? chapters,
    String? requestId,
  }) async {
    receivedFields = Map.of(fields);
    final projected = {...initial, if (!ignoreEdits) ...fields};
    mutateOutput?.call(projected);
    final original = ZipDecoder().decodeBytes(await File(source).readAsBytes());
    final archive = Archive();
    for (final file in original) {
      if (file.name != 'ComicInfo.xml') archive.addFile(file);
    }
    if (!omitComicInfo) {
      archive.addFile(ArchiveFile.bytes('ComicInfo.xml', _xml(projected)));
    }
    await output.writeAsBytes(ZipEncoder().encode(archive));
    return StagedComicCopy(
      token: 'metadata-fixture',
      path: output.path,
      sourceBytes: await File(source).length(),
      outputBytes: await output.length(),
      preservedPrefixBytes: 0,
    );
  }

  @override
  Future<void> discard(StagedComicCopy copy) async {
    discarded = true;
    if (await File(copy.path).exists()) await File(copy.path).delete();
  }
}
