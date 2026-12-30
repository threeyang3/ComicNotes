import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/app/ipad_managed_imports.dart';
import 'package:comicnotes/features/discovery/series_metadata.dart';
import 'package:comicnotes/features/documents/local_document_factory.dart';
import 'package:comicnotes/features/editorial/editorial_session.dart';
import 'package:comicnotes/features/library/import_title.dart';
import 'package:comicnotes/features/library/local_comic_import.dart';
import 'package:comicnotes/features/library/local_import_dialog.dart';
import 'package:comicnotes/features/library/local_import_removal.dart';
import 'package:comicnotes/features/sync/library_sync_codec.dart';
import 'package:comicnotes/platform/ipad_original_files.dart';
import 'package:comicnotes/platform/local_file_access.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart'
    show
        CbzDocument,
        ComicDocument,
        ComicInfo,
        ComicPage,
        ImportedComicDocument;
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:image/image.dart' as image;
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import 'remote_format_fixture.dart' show mobiFixture;

Future<Directory> _workspace() async {
  final root = await Directory.systemTemp.createTemp('manjian-local-import-');
  addTearDown(() => root.delete(recursive: true));
  return root;
}

SqliteLibraryCatalog _catalog() {
  final catalog = SqliteLibraryCatalog(sqlite3.openInMemory());
  addTearDown(catalog.close);
  return catalog;
}

Future<File> _file(String path, [List<int> bytes = const []]) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  return file.writeAsBytes(bytes);
}

Future<File> _comic(String path, {String? metadata, int pageWidth = 8}) =>
    _file(
      path,
      ZipEncoder().encode(
        Archive()
          ..addFile(
            ArchiveFile.bytes(
              '001.png',
              image.encodePng(image.Image(width: pageWidth, height: 16)),
            ),
          )
          ..addFile(
            ArchiveFile.bytes(
              '002.png',
              image.encodePng(image.Image(width: pageWidth, height: 16)),
            ),
          )
          ..addFile(
            ArchiveFile.bytes(
              'ComicInfo.xml',
              utf8.encode(metadata ?? '<ComicInfo/>'),
            )..compression = CompressionType.none,
          ),
      ),
    );

Future<File> _pdf(String path) {
  const channel = MethodChannel('comicnotes/pdf');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final page = image.encodePng(image.Image(width: 8, height: 16));
  messenger.setMockMethodCallHandler(channel, (call) async {
    return switch (call.method) {
      'open' => {'handle': 'import-test-pdf', 'pageCount': 2},
      'render' => page,
      'close' => null,
      _ => throw StateError(call.method),
    };
  });
  addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  return _file(
    path,
    ascii.encode('%PDF-1.7\n% synthetic PDF bridge fixture\n%%EOF'),
  );
}

Future<List<String>> _managedFiles(String directory) async =>
    !await Directory(directory).exists()
          ? []
          : [
              await for (final entry in Directory(
                directory,
              ).list(recursive: true))
                if (entry is File) entry.path,
            ]
      ..sort();

class _OriginalFileGrants {
  _OriginalFileGrants() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'createOriginalReference':
          final arguments = call.arguments as Map<Object?, Object?>;
          expect(arguments['lease'], 'authorized-selection');
          final suffix = (++_count).toString().padLeft(12, '0');
          final locator = 'ios-bookmark:00000000-0000-4000-8000-$suffix';
          references[locator] = arguments['path'] as String;
          return locator;
        case 'openOriginalReference':
          final locator = call.arguments as String;
          final path = references[locator];
          if (path == null || !File(path).existsSync()) {
            throw PlatformException(code: 'original_file_unavailable');
          }
          final lease = 'session-${++_count}';
          activeLeases[lease] = path;
          return {
            'path': path,
            'lease': lease,
            'size': File(path).lengthSync(),
          };
        case 'readOriginalReference':
          final arguments = call.arguments as Map<Object?, Object?>;
          final path = activeLeases[arguments['lease']]!;
          final file = File(path).openSync();
          try {
            file.setPositionSync(arguments['offset'] as int);
            return file.readSync(arguments['length'] as int);
          } finally {
            file.closeSync();
          }
        case 'closeOriginalReference':
          expect(activeLeases.remove(call.arguments), isNotNull);
          return null;
        case 'forgetOriginalReference':
          expect(activeLeases, isEmpty);
          references.remove(call.arguments);
          return null;
        default:
          throw UnsupportedError(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  }

  static const _channel = MethodChannel('comicnotes/test-original-import');
  final bridge = const IPadOriginalFiles(channel: _channel);
  final references = <String, String>{};
  final activeLeases = <String, String>{};
  int _count = 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'named CBZ and PDF editions share a publication and keep progress',
    () async {
      final root = await _workspace();
      final database = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);

      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
        lookupSeriesMetadata: (title) async =>
            throw StateError('Unexpected online lookup for $title'),
      );
      final main = await _comic(
        p.join(root.path, '海岸 第1卷.cbz'),
        metadata: '<ComicInfo><Writer>原作作者</Writer></ComicInfo>',
      );
      final series = (await importer.importFile(main.path)).entry.series.id;
      final source = await _comic(
        p.join(root.path, '海岸手稿 [台版].cbz'),
        metadata:
            '<ComicInfo><Series>海岸</Series><Title>海岸手稿</Title>'
            '<Format>Art Book</Format><Number>7</Number>'
            '<Writer>画集作者</Writer>'
            '<LanguageISO>zh-TW</LanguageISO></ComicInfo>',
      );
      await File('${source.path}.mangatag.json').writeAsString(
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'sha256': sha256.convert(await source.readAsBytes()).toString(),
          'metadata': {'original_title': '画集原名'},
        }),
      );
      final pdf = await _pdf(p.join(root.path, '海岸手稿.pdf'));
      final alternate = await _comic(
        p.join(root.path, '海岸手稿 [日版].cbz'),
        metadata: '<ComicInfo><LanguageISO>ja</LanguageISO></ComicInfo>',
        pageWidth: 12,
      );
      expect(
        importer.publicationTypeForPath(source.path),
        PublicationType.artbook,
      );
      final preview = importer.titleForPath(source.path);
      expect(preview.series, '海岸');
      expect(preview.publication, '海岸手稿');
      expect(preview.number, isNull);

      final first = (await importer.importFile(source.path)).entry;
      expect(first.series.id, series);
      expect(first.publication.number, isNull);
      expect(catalog.findSeries(series)?.author, '原作作者');
      expect(catalog.findSeries(series)?.originalTitle, isNull);
      database.execute('UPDATE publications SET sort_order=? WHERE id=?', [
        17,
        first.publication.id.value,
      ]);
      final second = (await importer.importFile(
        pdf.path,
        reviewDuplicate: (review) async {
          expect(review.publicationType, PublicationType.artbook);
          expect(
            review.matches.single.kind,
            LocalDuplicateKind.samePublication,
          );
          return LocalDuplicateDecision.importInto(series);
        },
      )).entry;
      final third = (await importer.importFile(alternate.path)).entry;
      expect({
        first.document.id,
        second.document.id,
        third.document.id,
      }, hasLength(3));
      expect({
        first.document.fingerprint,
        second.document.fingerprint,
        third.document.fingerprint,
      }, hasLength(3));
      expect(second.document.format, DocumentFormat.pdf);
      for (final entry in [first, second, third]) {
        expect(entry.publication.id, first.publication.id);
        expect(entry.publication.type, PublicationType.artbook);
        expect(entry.publication.title, '海岸手稿');
      }
      expect(second.publication.sortOrder, 17);
      expect(third.publication.sortOrder, 17);
      expect(first.document.originalFilename, '海岸手稿 [台版].cbz');
      expect(first.edition, '台版');
      expect(third.edition, '日版');
      expect(
        catalog
            .editorialContent(third.document.id)
            ?.metadata[EditorialField.language],
        'ja',
      );
      catalog.updateProgress(
        DocumentProgress(
          documentId: first.document.id,
          pageIndex: 1,
          updatedAt: DateTime.utc(2026, 11, 21),
        ),
      );
      expect(catalog.browseDocument(first.document.id)?.progress?.pageIndex, 1);
      expect(catalog.browseDocument(second.document.id)?.progress, isNull);
      expect(catalog.browseDocument(third.document.id)?.progress, isNull);
      expect(
        catalog.browseDocument(first.document.id)?.publication.number,
        isNull,
      );
    },
  );

  test('PDF joins a manually reclassified numbered artbook', () async {
    final root = await _workspace();
    final catalog = _catalog();
    final importer = LocalComicImporter(
      catalog: catalog,
      directory: p.join(root.path, 'managed'),
    );
    final original = await _comic(p.join(root.path, '星图 第3卷.cbz'));
    final first = (await importer.importFile(original.path)).entry;
    expect(first.publication.number, 3);
    catalog.savePublicationTitles(
      {
        first.publication.id: (
          title: '星图画集',
          expectedTitle: first.publication.title,
        ),
      },
      types: {
        first.publication.id: (
          type: PublicationType.artbook,
          expectedType: PublicationType.volume,
        ),
      },
      useAsDisplayTitles: true,
    );

    final pdf = await _pdf(p.join(root.path, '星图画集.pdf'));
    final result = await importer.importFile(
      pdf.path,
      reviewDuplicate: (review) async {
        expect(review.matches.single.kind, LocalDuplicateKind.samePublication);
        return LocalDuplicateDecision.importInto(first.series.id);
      },
    );
    expect(result.existing, isFalse);
    expect(result.entry.document.id, isNot(first.document.id));
    expect(result.entry.publication.id, first.publication.id);
    expect(result.entry.publication.type, PublicationType.artbook);
    expect(result.entry.publication.number, 3);
    expect(result.entry.publication.sortOrder, first.publication.sortOrder);
    expect(result.entry.publication.title, '星图画集');
  });

  test(
    'artbook and material cues preserve the full named publication',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
      );
      final main = await _comic(p.join(root.path, '明日 第01卷.cbz'));
      final series = (await importer.importFile(main.path)).entry.series.id;
      final materials = await _comic(
        p.join(root.path, '明日 冬日题材设定集 02.cbz'),
        metadata: '<ComicInfo><Number>2</Number></ComicInfo>',
      );
      final explicit = await _comic(
        p.join(root.path, '远方 第03卷.cbz'),
        metadata:
            '<ComicInfo><Type>Artbook</Type><Number>3</Number></ComicInfo>',
      );
      await File('${explicit.path}.mangatag.json').writeAsString(
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'sha256': sha256.convert(await explicit.readAsBytes()).toString(),
          'metadata': {'description': '远方资料'},
        }),
      );
      final ordinary = await _comic(
        p.join(root.path, '明日画集 第04卷.cbz'),
        metadata:
            '<ComicInfo><Format>Artbook</Format><Number>4</Number></ComicInfo>',
      );
      final anthology = await _comic(p.join(root.path, '漫画短篇作品集 第05卷.cbz'));
      final scan = await scanLocalComicFolder(
        root.path,
        knownPaths: importer.knownPaths,
        isKnownSeries: importer.isKnownSeries,
        recursive: false,
      );
      final row = scan.files.singleWhere((item) => item.path == materials.path);
      expect(row.inferredPublicationType, PublicationType.other);
      expect(row.title.series, '明日');
      expect(row.title.number, isNull);
      final guide = (await importer.importFile(materials.path)).entry;
      expect(guide.series.id, series);
      expect(guide.publication.type, PublicationType.other);
      expect(guide.publication.title, '明日 冬日题材设定集 02');
      expect(guide.publication.number, isNull);
      final collection = (await importer.importFile(explicit.path)).entry;
      expect(collection.publication.type, PublicationType.artbook);
      expect(collection.publication.title, '远方 第03卷');
      expect(collection.publication.number, isNull);
      final overridden = (await importer.importFile(
        ordinary.path,
        publicationType: PublicationType.volume,
      )).entry;
      expect(overridden.publication.type, PublicationType.volume);
      expect(overridden.publication.number, 4);
      expect(
        importer.publicationTypeForPath(anthology.path),
        PublicationType.volume,
      );
      final anthologyResult = (await importer.importFile(anthology.path)).entry;
      expect(anthologyResult.publication.type, PublicationType.volume);
      expect(anthologyResult.publication.number, 5);
    },
  );

  test(
    'same-name same-format books and distinct series stay independent',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
      );
      final firstSeries = (await importer.importFile(
        (await _comic(p.join(root.path, '灯塔 第1卷.cbz'))).path,
      )).entry.series.id;
      final secondSeries = (await importer.importFile(
        (await _comic(p.join(root.path, '港口 第1卷.cbz'))).path,
      )).entry.series.id;
      const filename = '夜色画集.cbz';
      final a = (await importer.importFile(
        (await _comic(
          p.join(root.path, '灯塔', 'a', filename),
          pageWidth: 8,
        )).path,
      )).entry;
      final b = (await importer.importFile(
        (await _comic(
          p.join(root.path, '灯塔', 'b', filename),
          pageWidth: 9,
        )).path,
      )).entry;
      final c = (await importer.importFile(
        (await _comic(p.join(root.path, '港口', filename), pageWidth: 10)).path,
      )).entry;
      expect(a.series.id, firstSeries);
      expect(b.series.id, firstSeries);
      expect(c.series.id, secondSeries);
      expect({
        a.publication.id,
        b.publication.id,
        c.publication.id,
      }, hasLength(3));
    },
  );

  test(
    'reattaching synced artbook content preserves its stored type',
    () async {
      final root = await _workspace();
      final sourceCatalog = _catalog();
      final peerCatalog = _catalog();
      final source = await _comic(
        p.join(root.path, '制作资料.cbz'),
        metadata:
            '<ComicInfo><Number>7</Number><Format>Artbook</Format></ComicInfo>',
      );
      final first = (await LocalComicImporter(
        catalog: sourceCatalog,
        directory: p.join(root.path, 'owned'),
      ).importFile(source.path, publicationType: PublicationType.other)).entry;
      peerCatalog.mergeLibraryEntries(sourceCatalog.exportLibraryEntries());
      expect(
        peerCatalog.browseDocument(first.document.id)?.isSyncedOnly,
        isTrue,
      );

      final restored = (await LocalComicImporter(
        catalog: peerCatalog,
        directory: p.join(root.path, 'peer'),
      ).importFile(source.path)).entry;
      expect(restored.document.id, first.document.id);
      expect(restored.publication.id, first.publication.id);
      expect(restored.publication.type, PublicationType.other);
      expect(restored.publication.number, isNull);
      expect(restored.replica?.availability, DocumentAvailability.available);
      expect(peerCatalog.browseEntries, hasLength(1));
    },
  );

  test(
    'Android file and folder aliases share a durable provider identity',
    () async {
      final root = await _workspace();
      final fixture = await _comic(p.join(root.path, 'fixture.cbz'));
      final fileAlias = p.join(root.path, 'single', '旅行 第01卷.cbz');
      final folderAlias = p.join(root.path, 'tree', '旅行', '旅行 第01卷.cbz');
      final managed = p.join(root.path, 'managed');
      final catalog = _catalog();
      final identity = 'android-saf-document:${'a' * 64}';
      var copies = 0;
      LocalComicImporter importer() => LocalComicImporter(
        catalog: catalog,
        directory: managed,
        androidDocumentIdentity: (path) async {
          expect(path, anyOf(fileAlias, folderAlias));
          return identity;
        },
        copyFile: (_, target) async {
          copies++;
          await fixture.copy(target);
        },
      );

      final original = (await importer().importFile(fileAlias)).entry;
      final folderImporter = importer();
      expect(
        await folderImporter.findKnownDocument(folderAlias),
        original.document.id,
      );
      final duplicate = await folderImporter.importFile(folderAlias);
      expect(duplicate.existing, isTrue);
      expect(duplicate.entry.document.id, original.document.id);
      expect(copies, 1);
      expect(await _managedFiles(managed), [original.replica!.location]);
      expect(
        catalog.browseEntries.single.originLocations,
        containsAll([fileAlias, folderAlias, identity]),
      );
    },
  );

  test(
    'Android aliases from different providers reuse the only byte-identical copy',
    () async {
      final root = await _workspace();
      final fixture = await _comic(p.join(root.path, 'fixture.cbz'));
      final downloads = p.join(root.path, 'downloads', '旅行 第01卷.cbz');
      final folder = p.join(root.path, 'external', '旅行', '旅行 第01卷.cbz');
      final managed = p.join(root.path, 'managed');
      final catalog = _catalog();
      final downloadsIdentity = 'android-saf-document:${'d' * 64}';
      final folderIdentity = 'android-saf-document:${'e' * 64}';
      var copies = 0;
      LocalComicImporter importer() => LocalComicImporter(
        catalog: catalog,
        directory: managed,
        androidDocumentIdentity: (path) async =>
            path == downloads ? downloadsIdentity : folderIdentity,
        copyFile: (_, target) async {
          copies++;
          await fixture.copy(target);
        },
      );

      final first = (await importer().importFile(downloads)).entry;
      final priorReplica = first.replica!.id;
      final routed = await importer().importFile(folder);
      expect(routed.existing, isTrue);
      expect(routed.entry.document.id, first.document.id);
      expect(routed.entry.replica!.id, priorReplica);
      expect(await _managedFiles(managed), [first.replica!.location]);
      expect(
        catalog.browseEntries.single.originLocations,
        containsAll([downloads, folder, downloadsIdentity, folderIdentity]),
      );
      expect(copies, 2);
      expect((await importer().importFile(folder)).existing, isTrue);
      expect(copies, 2);
    },
  );

  test(
    'legacy Android import learns the provider identity only after byte comparison',
    () async {
      final root = await _workspace();
      final fixture = await _comic(
        p.join(root.path, 'original', '旅行 第01卷.cbz'),
      );
      final differentArchive = await _comic(
        p.join(root.path, 'different', fixture.uri.pathSegments.last),
        metadata: '<ComicInfo><Publisher>新版资料</Publisher></ComicInfo>',
      );
      final managed = p.join(root.path, 'managed');
      final catalog = _catalog();
      final first = (await LocalComicImporter(
        catalog: catalog,
        directory: managed,
      ).importFile(fixture.path)).entry;
      const legacyPath = '/__manjian_android_saf__/legacy/旅行/旅行 第01卷.cbz';
      catalog.rememberImportLocations(first.document.id, [legacyPath]);
      final sameIdentity = 'android-saf-document:${'b' * 64}';
      final differentIdentity = 'android-saf-document:${'c' * 64}';
      LocalComicImporter importer(File source, String identity) =>
          LocalComicImporter(
            catalog: catalog,
            directory: managed,
            androidDocumentIdentity: (_) async => identity,
            copyFile: (_, target) async => source.copy(target),
          );
      final other = await importer(
        differentArchive,
        differentIdentity,
      ).importFile(p.join(root.path, 'other-route', '旅行 第01卷.cbz'));
      expect(other.existing, isFalse);
      expect(other.entry.document.id, isNot(first.document.id));
      final same = await importer(
        fixture,
        sameIdentity,
      ).importFile(p.join(root.path, 'folder-route', '旅行 第01卷.cbz'));
      expect(same.existing, isTrue);
      expect(same.entry.document.id, first.document.id);
      expect(
        catalog.browseDocument(first.document.id)!.originLocations,
        containsAll([legacyPath, sameIdentity]),
      );
      final syncedLocations =
          encodeLibraryEntries([
                catalog.browseDocument(first.document.id)!,
              ]).single['locations']
              as List;
      expect(syncedLocations, isNot(contains(legacyPath)));
      expect(syncedLocations, isNot(contains(sameIdentity)));
      expect(
        await _managedFiles(managed),
        unorderedEquals([
          first.replica!.location,
          other.entry.replica!.location,
        ]),
      );
    },
  );

  test(
    'Android folder selection streams once into a durable managed copy',
    () async {
      final root = await _workspace();
      final fixture = await _comic(p.join(root.path, 'fixture.cbz'));
      final sourceBytes = await fixture.readAsBytes();
      final selectedFolder = p.join(root.path, 'provider-alias', '旅行');
      final selectedBook = p.join(selectedFolder, '旅行 第01卷.cbz');
      final directory = p.join(root.path, 'managed');
      final catalog = _catalog();
      const channel = MethodChannel('comicnotes/test-android-file-access');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var selectionActive = false;
      var streamed = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'pickFolder':
            selectionActive = true;
            return {
              'paths': [selectedFolder],
              'lease': 'tree',
            };
          case 'listDirectory':
            expect(selectionActive, isTrue);
            expect(call.arguments, selectedFolder);
            return [
              {'path': selectedBook, 'directory': false},
            ];
          case 'copyFile':
            expect(selectionActive, isTrue);
            expect(call.arguments['source'], selectedBook);
            streamed++;
            await File(
              call.arguments['target'] as String,
            ).writeAsBytes(sourceBytes);
            return null;
          case 'release':
            expect(call.arguments, 'tree');
            selectionActive = false;
            return null;
          default:
            throw UnsupportedError(call.method);
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final access = LocalFileAccess(channel: channel);
      LocalComicImporter importer() => LocalComicImporter(
        catalog: catalog,
        directory: directory,
        copyFile: access.copyFile,
        listDirectory: access.listDirectory,
      );
      final selection = (await access.pick(folder: true))!;
      expect(selection.canReference, isFalse);
      final scan = await scanLocalComicFolder(
        selection.paths.single,
        knownPaths: const {},
        listDirectory: access.listDirectory,
      );
      expect(scan.files.single.path, selectedBook);
      expect(streamed, 0);
      expect(await Directory(selectedFolder).exists(), isFalse);
      final first = await importer().importFile(scan.files.single.path);
      await access.release(selection);
      final replica = first.entry.replica!;
      expect(replica.kind, DocumentReplicaKind.managedLocal);
      expect(await File(replica.location).readAsBytes(), sourceBytes);
      expect(await _managedFiles(directory), [replica.location]);
      final retry = (await access.pick(folder: true))!;
      expect((await importer().importFile(selectedBook)).existing, isTrue);
      await access.release(retry);
      expect(selectionActive, isFalse);
      expect(streamed, 1);
      expect(catalog.entries, hasLength(1));
      expect(await fixture.readAsBytes(), sourceBytes);
    },
  );

  test('received comics keep only a managed copy and filename hints', () async {
    final workspace = await _workspace();
    final staging = Directory(p.join(workspace.path, '东立'));
    final received = await _comic(p.join(staging.path, '旅行 第01卷.cbz'));
    final library = p.join(workspace.path, 'documents');
    final importer = LocalComicImporter(
      catalog: _catalog(),
      directory: library,
      temporarySources: true,
    );
    final entry = (await importer.importFile(received.path)).entry;

    expect(entry.series.title, '旅行');
    expect(entry.document.originalFilename, '旅行 第01卷.cbz');
    expect(entry.edition, isNull);
    expect(entry.originLocations, isNot(contains(received.path)));
    expect(importer.importedOrigins, isEmpty);
    expect(entry.replica?.kind, DocumentReplicaKind.managedLocal);
    expect(await received.exists(), isFalse);
    await staging.delete(recursive: true);
    expect(await _managedFiles(library), [entry.replica!.location]);
  });

  test(
    'receiving the same archive again preserves the existing record',
    () async {
      final workspace = await _workspace();
      final directory = p.join(workspace.path, 'documents');
      final catalog = _catalog();
      LocalComicImporter receiver() => LocalComicImporter(
        catalog: catalog,
        directory: directory,
        temporarySources: true,
      );
      final firstFile = await _comic(
        p.join(workspace.path, 'upload-1', '旅行 第01卷.cbz'),
        metadata: '<ComicInfo><Title>甲版</Title></ComicInfo>',
      );
      final bytes = await firstFile.readAsBytes();
      final session = receiver();
      final first = (await session.importFile(firstFile.path)).entry;
      catalog.savePublicationTitle(first.publication.id, '手动卷名');
      final remark = LibraryRemarkTarget.publication(first.publication.id);
      catalog.saveRemark(remark, '保留批注');

      for (final (importer, folder, name) in [
        (session, 'upload-2', '旅行 第01卷.cbz'),
        (receiver(), 'upload-3', '重复下载.cbz'),
      ]) {
        final retry = await _file(p.join(workspace.path, folder, name), bytes);
        final result = await importer.importFile(retry.path);
        expect(result.existing, isTrue);
        expect(result.entry.document.id, first.document.id);
        expect(result.entry.publication.title, '手动卷名');
        expect(catalog.remarkFor(remark), '保留批注');
        expect(await retry.exists(), isFalse);
      }
      expect(catalog.entries, hasLength(1));
      expect(await _managedFiles(directory), [first.replica!.location]);

      final otherArchive = await _comic(
        p.join(workspace.path, 'upload-4', '旅行 乙版 第01卷.cbz'),
        metadata: '<ComicInfo><Title>乙版</Title></ComicInfo>',
      );
      expect(await otherArchive.length(), bytes.length);
      final other = await session.importFile(otherArchive.path);
      expect(other.entry.document.fingerprint, first.document.fingerprint);
      expect(other.existing, isFalse);
      expect(catalog.entries, hasLength(2));
      expect(await otherArchive.exists(), isFalse);
      expect(await _managedFiles(directory), hasLength(2));
    },
  );

  test(
    'a received archive that fails validation remains available to retry',
    () async {
      final workspace = await _workspace();
      final invalid = await _file(p.join(workspace.path, '损坏.cbz'), [1, 2, 3]);
      final directory = p.join(workspace.path, 'documents');
      final catalog = _catalog();
      final receiver = LocalComicImporter(
        catalog: catalog,
        directory: directory,
        temporarySources: true,
      );
      await expectLater(receiver.importFile(invalid.path), throwsException);
      expect(catalog.entries, isEmpty);
      expect(await _managedFiles(directory), isEmpty);
      expect(await invalid.readAsBytes(), [1, 2, 3]);
    },
  );

  test('coordinated iPad MOBI reads do not create a full-file cache', () async {
    final workspace = await _workspace();
    final source = await _file(
      p.join(workspace.path, '漫画.mobi'),
      mobiFixture(),
    );
    final owned = p.join(workspace.path, 'documents');
    final cache = p.join(workspace.path, 'cache');
    final catalog = _catalog();
    final grants = _OriginalFileGrants();
    final entry =
        (await LocalComicImporter(
              catalog: catalog,
              directory: owned,
              originalFiles: grants.bridge,
            ).importFile(
              source.path,
              mode: LocalImportMode.reference,
              selectionLease: 'authorized-selection',
            ))
            .entry;

    final book = await LocalDocumentFactory(pdfCacheDirectory: cache).open(
      document: entry.document,
      source: await grants.bridge.openReference(entry.replica!.location),
      pageMap: entry.documentPages,
    );
    try {
      expect((await book.readPage(0)).isNotEmpty, isTrue);
      expect(await _managedFiles(owned), isEmpty);
      expect(await _managedFiles(cache), isEmpty);
    } finally {
      await book.close();
    }
    expect(grants.activeLeases, isEmpty);
  });

  test(
    'referenced originals reopen and can gain an offline copy of the same book',
    () async {
      final workspace = await _workspace();
      final original = await _comic(
        p.join(workspace.path, '东立', '作品', '第 1 卷.cbz'),
      );
      final originalBytes = await original.readAsBytes();
      final directory = p.join(workspace.path, 'documents');
      final databasePath = p.join(workspace.path, 'library.sqlite');
      var database = sqlite3.open(databasePath);
      var catalog = SqliteLibraryCatalog(database);
      addTearDown(() => catalog.close());
      SqliteDocumentStore replicas() => SqliteDocumentStore(database);
      final grants = _OriginalFileGrants();
      LocalComicImporter importer() => LocalComicImporter(
        catalog: catalog,
        directory: directory,
        replicaStore: replicas(),
        originalFiles: grants.bridge,
      );
      OpenDocumentUseCase reader() => OpenDocumentUseCase(
        documents: replicas(),
        replicas: replicas(),
        pageMaps: catalog,
        sources: SourceRegistry([
          IPadReferencedLocalSource(originals: grants.bridge),
        ]),
        factory: const LocalDocumentFactory(),
      );

      final entry = (await importer().importFile(
        original.path,
        mode: LocalImportMode.reference,
        selectionLease: 'authorized-selection',
      )).entry;
      final id = entry.document.id;
      final reference = entry.replica!;
      expect(reference.kind, DocumentReplicaKind.local);
      expect(IPadOriginalFiles.isReference(reference.location), isTrue);
      expect(entry.originLocations, [original.path]);
      expect(await _managedFiles(directory), isEmpty);
      expect(grants.activeLeases, isEmpty);
      final page = catalog.pagesForDocument(id).first;
      final now = DateTime.utc(2026, 11, 16);
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: page.id,
          pageIndex: 0,
          updatedAt: now,
        ),
      );
      final note = Annotation(
        id: 'keep-note',
        documentId: id,
        pageId: page.id,
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: '保留',
        createdAt: now,
        updatedAt: now,
      );
      SqliteAnnotationStore(database).save(note);

      catalog.close();
      database = sqlite3.open(databasePath);
      catalog = SqliteLibraryCatalog(database);
      final reopened = await reader().execute(id);
      try {
        expect((await reopened.readPage(0)).isNotEmpty, isTrue);
        expect(grants.activeLeases, hasLength(1));
      } finally {
        await reopened.close();
      }
      expect(grants.activeLeases, isEmpty);
      expect(await _managedFiles(directory), isEmpty);

      final moved = await original.rename(p.join(workspace.path, '改名后的原件.cbz'));
      await expectLater(
        reader().execute(id),
        throwsA(
          isA<SourceException>().having(
            (exception) => exception.cause,
            'cause',
            isA<IPadOriginalFileException>(),
          ),
        ),
      );
      expect(
        replicas().replicasForDocument(id).single.availability,
        DocumentAvailability.available,
      );
      expect(catalog.browseDocument(id)?.progress?.pageId, page.id);
      expect(
        SqliteAnnotationStore(database).query(AnnotationQuery()).single.body,
        '保留',
      );

      final restored = (await importer().importFile(
        moved.path,
        reattachTo: id,
        mode: LocalImportMode.reference,
        selectionLease: 'authorized-selection',
      )).entry;
      expect(restored.document.id, id);
      final copied = (await importer().importFile(moved.path)).entry;
      expect(copied.document.id, id);
      expect(copied.replica?.kind, DocumentReplicaKind.managedLocal);
      expect(await _managedFiles(directory), hasLength(1));
      expect(
        await importer().isReadable(id, mode: LocalImportMode.reference),
        isTrue,
      );
      expect(
        (await importer().importFile(
          moved.path,
          mode: LocalImportMode.reference,
          selectionLease: 'authorized-selection',
        )).existing,
        isTrue,
      );
      expect(catalog.browseEntries, hasLength(1));
      final handled = await reader().execute(id);
      try {
        expect((await handled.readPage(0)).isNotEmpty, isTrue);
        expect(
          grants.activeLeases,
          isEmpty,
          reason: 'the explicit offline copy takes priority',
        );
      } finally {
        await handled.close();
      }

      final removal = LocalImportRemoval(
        replicas: replicas(),
        usage: ReplicaUsage(),
        offline: SqliteOfflineStore(database),
        documentsDirectory: directory,
        originalFiles: grants.bridge,
      );
      await removal.remove(id);
      expect(await moved.readAsBytes(), originalBytes);
      expect(grants.references, isEmpty);
      expect(await _managedFiles(directory), isEmpty);
      expect(catalog.browseDocument(id)?.progress?.pageId, page.id);
      expect(
        SqliteAnnotationStore(database).query(AnnotationQuery()).single.body,
        '保留',
      );
    },
  );

  test(
    'failed direct import discards its grant without copying or deleting the original',
    () async {
      final workspace = await _workspace();
      final original = await _file(p.join(workspace.path, '损坏.cbz'), [1, 2, 3]);
      final catalog = _catalog();
      final directory = p.join(workspace.path, 'documents');
      final grants = _OriginalFileGrants();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: directory,
        originalFiles: grants.bridge,
      );
      await expectLater(
        importer.importFile(
          original.path,
          mode: LocalImportMode.reference,
          selectionLease: 'authorized-selection',
        ),
        throwsException,
      );
      expect(grants.references, isEmpty);
      expect(grants.activeLeases, isEmpty);
      expect(await _managedFiles(directory), isEmpty);
      expect(await original.readAsBytes(), [1, 2, 3]);
      expect(catalog.browseEntries, isEmpty);
    },
  );

  test(
    'iOS container relocation preserves identities and app-owned imports',
    () async {
      final workspace = await _workspace();
      const oldId = 'A1B2C3D4-0000-4555-8666-E9F012345678';
      const newId = 'A1B2C3D4-1111-4555-8666-E9F012345678';
      const otherId = 'A1B2C3D4-2222-4555-8666-E9F012345678';
      String documents(String containerId, {String? root}) => p.join(
        root ?? workspace.path,
        'Containers',
        'Data',
        'Application',
        containerId,
        'Library',
        'Application Support',
        'documents',
      );
      final beforeRoot = documents(oldId);
      final currentRoot = documents(newId);
      final database = sqlite3.openInMemory();
      final catalog = SqliteLibraryCatalog(database);
      addTearDown(catalog.close);
      final annotations = SqliteAnnotationStore(database);
      final replicas = SqliteDocumentStore(database);
      final source = await _comic(p.join(workspace.path, '第一卷.cbz'));
      final entry = (await LocalComicImporter(
        catalog: catalog,
        directory: beforeRoot,
      ).importFile(source.path)).entry;
      final id = entry.document.id;
      final initialReplica = entry.replica!;
      final pageId = catalog.pagesForDocument(id).first.id;
      final now = DateTime.utc(2026, 11, 15);
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: pageId,
          pageIndex: 0,
          updatedAt: now,
        ),
      );
      final note = Annotation(
        id: 'relocated-note',
        documentId: id,
        publicationId: entry.publication.id,
        pageId: pageId,
        pageIndex: 0,
        kind: AnnotationKind.pageNote,
        body: '同一个页面',
        createdAt: now,
        updatedAt: now,
      );
      annotations.save(note);

      await Directory(p.dirname(currentRoot)).create(recursive: true);
      await Directory(beforeRoot).rename(currentRoot);
      final after = p.join(
        currentRoot,
        p.relative(initialReplica.location, from: beforeRoot),
      );
      expect(await File(initialReplica.location).exists(), isFalse);
      expect(await File(after).exists(), isTrue);

      String candidate(String directory, String owner) =>
          p.join(directory, owner, 'original.cbz');
      const claimed = 'cbz-xYs721';
      const collision = 'cbz-zZ1479';
      const linkedDirectory = 'cbz-Zx9876';
      const linkedFile = 'cbz-bA2210';
      final negative = {
        'offline-fixture': candidate(beforeRoot, 'cbz-xx1234'),
        'external-sandbox': candidate(
          documents(oldId, root: p.join(workspace.path, 'external')),
          'cbz-aa1234',
        ),
        'external-flat': candidate(beforeRoot, 'custom-folder'),
        'directory-link': candidate(beforeRoot, linkedDirectory),
        'file-link': candidate(beforeRoot, linkedFile),
        'current-claim': candidate(currentRoot, claimed),
        'stale-claim': candidate(beforeRoot, claimed),
        'collision-first': candidate(beforeRoot, collision),
        'collision-second': candidate(documents(otherId), collision),
        'unavailable-copy': candidate(beforeRoot, 'cbz-zz1234'),
      };
      for (final owner in [
        'cbz-xx1234',
        'cbz-aa1234',
        'custom-folder',
        claimed,
        collision,
      ]) {
        await _file(candidate(currentRoot, owner));
      }
      final external = await _file(
        p.join(workspace.path, 'outside', 'original.cbz'),
      );
      await Link(
        p.join(currentRoot, linkedDirectory),
      ).create(external.parent.path);
      await Directory(p.join(currentRoot, linkedFile)).create();
      await Link(candidate(currentRoot, linkedFile)).create(external.path);
      for (final MapEntry(key: idString, value: location) in negative.entries) {
        replicas.saveReplica(
          DocumentReplica(
            id: DocumentReplicaId(idString),
            documentId: id,
            sourceId: const SourceId('local'),
            location: location,
            kind: DocumentReplicaKind.managedLocal,
            updatedAt: now,
          ),
        );
      }
      Map<String, Map<String, Object?>> rows() => {
        for (final row in database.select('SELECT * FROM document_replicas'))
          row['id'] as String: Map<String, Object?>.of(row),
      };
      final expected = rows();
      expected[initialReplica.id.value]!['location'] = after;

      relocateIPadManagedImports(database, catalog, currentRoot);
      expect(rows(), expected);
      relocateIPadManagedImports(database, catalog, currentRoot);
      expect(rows(), expected, reason: 'Reopening is idempotent');
      expect(annotations.forDocument(id).single.toJson(), note.toJson());
      expect(catalog.browseDocument(id)?.progress?.pageId, pageId);
      final reopened = await CbzDocument.open(
        after,
        id: id,
        pageMap: catalog.pagesForDocument(id),
        expectedFingerprint: entry.document.fingerprint,
      );
      try {
        expect(reopened.pageAt(0).id, pageId);
        expect(reopened.fingerprint, entry.document.fingerprint);
      } finally {
        await reopened.close();
      }
    },
  );

  testWidgets(
    'folder import preview stops after its current file and resumes the remaining selection',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final root = Directory.systemTemp.createTempSync(
        'manjian-import-preview-',
      );
      addTearDown(() => root.deleteSync(recursive: true));
      final catalog = MemoryLibraryCatalog();
      final first = Completer<ImportedComicDocument>();
      final opened = <_PreviewDocument>[];
      String? firstLocation;
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
        importCopy: (path, directory, id) async {
          final document = _PreviewDocument(id);
          opened.add(document);
          final location = p.join(directory, '${id.value}.cbz');
          if (opened.length == 1) {
            firstLocation = location;
            return first.future;
          }
          return ImportedComicDocument(
            document: document,
            replicaLocation: location,
          );
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.iOS),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showLocalImportDialog(
                  context,
                  importer: importer,
                  files: [
                    p.join(root.path, '作品-01.cbz'),
                    p.join(root.path, '作品-02.cbz'),
                  ],
                ),
                child: const Text('选择漫画'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('选择漫画'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('导入所选 2 本'));
      await tester.pump();
      expect(opened, hasLength(1));
      await tester.tap(find.text('停止'));
      await tester.pump();
      first.complete(
        ImportedComicDocument(
          document: opened.first,
          replicaLocation: firstLocation!,
        ),
      );
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      expect(opened.single.closed, isTrue);
      expect(catalog.entries, hasLength(1));
      expect(find.text('导入所选 1 本'), findsOneWidget);
      await tester.tap(find.text('导入所选 1 本'));
      await tester.pumpAndSettle();
      expect(opened, hasLength(2));
      expect(opened.every((document) => document.closed), isTrue);
      expect(catalog.entries, hasLength(2));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
    },
  );

  test(
    'folder scanning skips hidden entries and links, sorts volumes and identifies duplicates',
    () async {
      final root = await _workspace();
      final library = p.join(root.path, '风之谷');
      final known = await _file(p.join(library, '风之谷 02.CBZ'));
      final first = await _file(p.join(library, '风之谷-01.cbz'));
      final tenth = await _file(p.join(library, '风之谷-10.epub'));
      final nested = await _file(p.join(library, '短篇', '短篇 01.pdf'));
      await _file(p.join(library, '短篇', '短篇 02.mobi'));
      await _file(p.join(library, 'readme.txt'));
      await _file(p.join(library, '.hidden.cbz'));
      await _file(p.join(library, '.cache', 'hidden.cbz'));
      await _file(p.join(library, '__MACOSX', 'hidden.cbz'));
      await Link(p.join(library, 'cycle')).create(library);
      await Link(p.join(library, 'copy.cbz')).create(first.path);
      final scan = await scanLocalComicFolder(
        library,
        knownPaths: {
          normalizedLocalComicPath(known.path): const DocumentId('existing'),
        },
      );
      expect(scan.files, hasLength(5));
      expect(scan.issues, isEmpty);
      expect(scan.directories, 2);
      expect(
        scan.files
            .where((file) => file.title.series == '风之谷')
            .map((file) => file.path),
        [first.path, known.path, tenth.path],
      );
      expect(
        scan.files.singleWhere((file) => file.path == known.path).existing,
        const DocumentId('existing'),
      );
      expect(
        scan.files.singleWhere((file) => file.path == nested.path).title.series,
        '短篇',
      );
      final shallow = await scanLocalComicFolder(
        library,
        knownPaths: {},
        recursive: false,
      );
      expect(shallow.files, hasLength(3));
    },
  );

  test(
    'folder scan can stop between directories and reports unreadable roots',
    () async {
      final root = await _workspace();
      await _file(p.join(root.path, 'root.cbz'));
      await _file(p.join(root.path, 'child', 'nested.cbz'));
      final cancel = CancellationController();
      final scan = await scanLocalComicFolder(
        root.path,
        knownPaths: {},
        cancellation: cancel.token,
        onProgress: (_) => cancel.cancel(),
      );
      expect(scan.cancelled, isTrue);
      expect(scan.files.map((item) => item.name), ['root.cbz']);
      final missing = await scanLocalComicFolder(
        p.join(root.path, 'missing'),
        knownPaths: {},
      );
      expect(missing.files, isEmpty);
      expect(missing.issues, hasLength(1));
    },
  );

  test(
    'catalog series hints agree in folder preview and direct import from Downloads',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final folder = p.join(root.path, 'Downloads');
      final directory = p.join(root.path, 'managed');
      final first = await _comic(p.join(folder, '风之谷-01.cbz'));
      final initial = await LocalComicImporter(
        catalog: catalog,
        directory: directory,
      ).importFile(first.path);
      final second = await _comic(p.join(folder, '风之谷-2.cbz'), pageWidth: 9);
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: directory,
      );
      final scan = await scanLocalComicFolder(
        folder,
        knownPaths: importer.knownPaths,
        isKnownSeries: importer.isKnownSeries,
      );
      final hint = scan.files
          .singleWhere((item) => item.path == second.path)
          .title;
      expect(hint.series, '风之谷');
      expect(hint.number, 2);
      expect(importer.titleForPath(second.path).publication, '第 2 卷');

      final result = await importer.importFile(second.path);
      expect(result.entry.series.id, initial.entry.series.id);
      expect(result.entry.publication.number, 2);
      expect(result.entry.publication.title, '第 2 卷');
      expect(catalog.entries, hasLength(2));
      expect(
        catalog.entries.map((entry) => entry.series.id).toSet(),
        hasLength(1),
      );
    },
  );

  test(
    'embedded metadata wins over guessed names and a manual override wins explicitly',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final source = await _comic(
        p.join(root.path, '文件名系列', '文件名系列 第99卷.cbz'),
        metadata: '''
<ComicInfo><Series>风之谷</Series><Title>风之谷 第02卷：腐海</Title>
<Number>2</Number><Writer>宫崎骏</Writer><Year>2026</Year><Month>4</Month><Day>16</Day></ComicInfo>''',
      );
      await File('${source.path}.mangatag.json').writeAsString(
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'sha256': sha256.convert(await source.readAsBytes()).toString(),
          'fields': {
            'title': {'value': '不覆盖内嵌标题'},
            'author': {'value': '不覆盖内嵌作者'},
            'original_title': {'value': '風の谷のナウシカ'},
          },
          'chapters': [
            {
              'title': '第一话',
              'start': {'index': 0, 'resource': '001.png'},
            },
          ],
        }),
      );
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
      );
      final result = await importer.importFile(
        source.path,
        hint: const ImportTitle('猜测系列', '猜测卷名', 99),
      );
      expect(result.entry.series.title, '风之谷');
      expect(result.entry.series.author, '宫崎骏');
      expect(result.entry.series.originalTitle, '風の谷のナウシカ');
      expect(result.entry.publication.title, '第 2 卷 · 腐海');
      expect(result.entry.publication.number, 2);
      expect(result.entry.publication.releaseDate, DateTime.utc(2026, 4, 16));
      expect(result.entry.originLocations, [source.path]);
      expect(catalog.chapterCache(result.entry.document.id)?.chapters, [
        (title: '第一话', pageIndex: 0),
      ]);
      final second = await _comic(
        p.join(root.path, '另一个文件.cbz'),
        metadata:
            '<ComicInfo><Series>在线系列</Series><Title>在线标题</Title><Number>8</Number></ComicInfo>',
      );
      final manual = await importer.importFile(
        second.path,
        hint: const ImportTitle('人工系列', '人工卷名', 3),
        overrideTitles: true,
      );
      expect(manual.entry.series.title, '人工系列');
      expect(manual.entry.publication.title, '人工卷名');
      expect(manual.entry.publication.number, 3);
    },
  );

  test(
    'single-file duplicate review reuses an identical renamed archive',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final directory = p.join(root.path, 'managed');
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: directory,
      );
      final source = await _comic(p.join(root.path, '作品 第1卷.cbz'));
      final original = (await importer.importFile(source.path)).entry;
      final copied = await _file(
        p.join(root.path, '另一个文件名.cbz'),
        await source.readAsBytes(),
      );

      for (final path in [source.path, copied.path]) {
        final result = await importer.importFile(
          path,
          reviewDuplicate: (review) async {
            final match = review.matches.single;
            expect(match.kind, LocalDuplicateKind.identical);
            expect(match.canOpenExisting, isTrue);
            expect(match.entry.document.id, original.document.id);
            return LocalDuplicateDecision.openExisting(match.entry.document.id);
          },
        );
        expect(result.existing, isTrue);
        expect(result.entry.document.id, original.document.id);
      }

      await expectLater(
        importer.importFile(copied.path, reviewDuplicate: (_) async => null),
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      expect(catalog.entries, hasLength(1));
      expect(await _managedFiles(directory), [original.replica!.location]);
      expect(await copied.exists(), isTrue);
    },
  );

  test(
    'reviewed local replacement restores a missing matching known copy',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final directory = p.join(root.path, 'managed');
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: directory,
      );
      final source = await _comic(p.join(root.path, '作品 第1卷.cbz'));
      final original = (await importer.importFile(source.path)).entry;
      await File(original.replica!.location).delete();

      final result = await importer.importFile(
        source.path,
        reviewDuplicate: (review) async {
          final match = review.matches.single;
          expect(match.kind, LocalDuplicateKind.samePages);
          expect(match.canOpenExisting, isFalse);
          return LocalDuplicateDecision.importInto(match.entry.series.id);
        },
      );

      expect(result.entry.document.id, original.document.id);
      expect(catalog.entries, hasLength(1));
      expect(await _managedFiles(directory), [result.entry.replica!.location]);
    },
  );

  test(
    'source and alias names group other editions under the canonical series',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final directory = p.join(root.path, 'managed');
      final taiwanese = await _comic(
        p.join(root.path, '台湾文件 01.cbz'),
        metadata:
            '<ComicInfo><Series>台湾版作品名</Series><Number>1</Number>'
            '<LanguageISO>zh-TW</LanguageISO></ComicInfo>',
      );
      final first = (await LocalComicImporter(
        catalog: catalog,
        directory: directory,
      ).importFile(taiwanese.path)).entry;
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: directory,
        seriesMetadata: (id) => id == first.series.id
            ? SeriesMetadata({
                'id': 7,
                'name': '作品の原題',
                'name_cn': '台湾版作品名',
                'aliases': ['別名'],
              })
            : null,
      );
      final japanese = await _comic(
        p.join(root.path, '另一个命名规范 [日文].cbz'),
        metadata:
            '<ComicInfo><Series>作品の原題</Series><Number>1</Number>'
            '<Title>作品の原題 第1巻：副題</Title></ComicInfo>',
      );
      final second = (await importer.importFile(
        japanese.path,
        reviewDuplicate: (review) async {
          expect(review.title.series, '台湾版作品名');
          expect(review.title.publication, '第 1 卷 · 副題');
          expect(review.matches.single.kind, LocalDuplicateKind.samePages);
          return LocalDuplicateDecision.importInto(
            review.matches.single.entry.series.id,
          );
        },
      )).entry;
      expect(second.series.id, first.series.id);
      expect(second.series.title, '台湾版作品名');
      expect(second.publication.title, '第 1 卷 · 副題');
      expect(second.edition, '日版');

      final japaneseSecond = await _comic(
        p.join(root.path, '不同文件名 [日文].cbz'),
        metadata: '<ComicInfo><Title>別名 (2)</Title></ComicInfo>',
        pageWidth: 9,
      );
      final third = (await importer.importFile(
        japaneseSecond.path,
        reviewDuplicate: (_) async => fail('different volume needs no review'),
      )).entry;
      expect(third.series.id, first.series.id);
      expect(third.publication.number, 2);
      expect(third.publication.title, '第 2 卷');
      expect(catalog.seriesSummaries, hasLength(1));
    },
  );

  for (final (savedProvider, incomingProvider, same) in [
    (null, 'bangumi', true),
    (null, 'ja_wikipedia', false),
    ('ja_wikipedia', 'bangumi', false),
    ('ja_wikipedia', 'ja_wikipedia', true),
  ]) {
    test(
      'online identification from $savedProvider to $incomingProvider reuses series=$same',
      () async {
        final root = await _workspace();
        final catalog = _catalog();
        final directory = p.join(root.path, 'managed');
        final source = await _comic(p.join(root.path, '书库名 第1卷.cbz'));
        final first = (await LocalComicImporter(
          catalog: catalog,
          directory: directory,
        ).importFile(source.path)).entry;
        final japanese = await _comic(
          p.join(root.path, '不包含系列的文件名.cbz'),
          metadata:
              '<ComicInfo><Series>オンライン名</Series><Number>2</Number></ComicInfo>',
          pageWidth: 9,
        );
        final queries = <String>[];
        final importer = LocalComicImporter(
          catalog: catalog,
          directory: directory,
          seriesMetadata: (id) => id == first.series.id
              ? SeriesMetadata({
                  'provider': ?savedProvider,
                  'id': 7,
                  'name': '书库名',
                })
              : null,
          lookupSeriesMetadata: (query) async {
            queries.add(query);
            return [
              SeriesMetadata({
                'provider': incomingProvider,
                'id': 7,
                'name': 'オンライン名',
              }),
              SeriesMetadata({'id': 8, 'name': 'オンライン名 番外編'}),
            ];
          },
        );
        final result = await importer.importFile(japanese.path);
        expect(queries, ['オンライン名']);
        expect(result.entry.series.id == first.series.id, same);
        expect(result.entry.publication.number, 2);
        expect(catalog.seriesSummaries, hasLength(same ? 1 : 2));
      },
    );
  }

  test(
    'an ambiguous series alias lets the reader choose an existing series',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final directory = p.join(root.path, 'managed');
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: directory,
      );
      final existing = <SeriesId, SeriesMetadata>{};
      for (final (title, width) in [('甲', 8), ('乙', 9)]) {
        final file = await _comic(
          p.join(root.path, '$title 第1卷.cbz'),
          pageWidth: width,
        );
        final entry = (await importer.importFile(file.path)).entry;
        existing[entry.series.id] = SeriesMetadata({
          'id': width,
          'name': title,
          'aliases': ['別名'],
        });
      }
      final source = await _comic(p.join(root.path, '別名 2.cbz'), pageWidth: 10);
      final result =
          await LocalComicImporter(
            catalog: catalog,
            directory: directory,
            seriesMetadata: (id) => existing[id],
          ).importFile(
            source.path,
            reviewDuplicate: (review) async {
              expect(review.matches.map((m) => m.kind), [
                LocalDuplicateKind.sameSeries,
                LocalDuplicateKind.sameSeries,
              ]);
              return LocalDuplicateDecision.importInto(existing.keys.last);
            },
          );
      expect(result.entry.series.title, '乙');
      expect(result.entry.publication.number, 2);
      expect(catalog.seriesSummaries, hasLength(2));
    },
  );

  test(
    'same-name sidecar fills library and editorial fields on import',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final source = await _comic(p.join(root.path, '灌篮高手 第01卷 桜木君[台版].cbz'));
      final sidecar = File('${source.path}.mangatag.json');
      final metadata = {
        'title': '灌籃高手 第1卷',
        'series': '灌籃高手',
        'volume': '1',
        'publisher': '大然文化',
        'edition': '大然台灣中文版 單行本掃描',
        'language': 'zh-Hant-TW',
        'original_language': 'ja',
        'isbn': '9577252273',
        'publication_date': '1992-12-15',
      };
      Future<void> writeSidecar(String digest) => sidecar.writeAsString(
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'sha256': digest,
          'metadata': metadata,
        }),
      );

      await writeSidecar(sha256.convert(await source.readAsBytes()).toString());
      final result = await LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
      ).importFile(source.path);
      final id = result.entry.document.id;
      expect(result.entry.publication.title, '第 1 卷 · 桜木君');
      expect(result.entry.publication.number, 1);
      expect(result.entry.publication.releaseDate, DateTime.utc(1992, 12, 15));
      expect(result.entry.edition, metadata['edition']);
      expect(result.entry.editionIsManual, isFalse);
      expect(
        catalog.editorialContent(id)?.metadata,
        containsPair(EditorialField.publisher, '大然文化'),
      );
      expect(
        catalog.editorialContent(id)?.metadata,
        containsPair(EditorialField.isbn, '9577252273'),
      );

      await writeSidecar('0' * 64);
      final mismatchCatalog = _catalog();
      final mismatch = await LocalComicImporter(
        catalog: mismatchCatalog,
        directory: p.join(root.path, 'managed-mismatch'),
      ).importFile(source.path);
      expect(
        mismatchCatalog.editorialContent(mismatch.entry.document.id),
        isNull,
      );
      expect(mismatch.entry.edition, '台版');
    },
  );

  test('backfill preserves explicit values and explicit clears', () async {
    final root = await _workspace();
    final catalog = _catalog();
    final source = await _comic(p.join(root.path, '未整理.cbz'));
    final result = await LocalComicImporter(
      catalog: catalog,
      directory: p.join(root.path, 'managed'),
    ).importFile(source.path);
    final entry = result.entry;
    final id = entry.document.id;
    catalog.savePublicationTitles({
      entry.publication.id: (
        title: '我的卷名',
        expectedTitle: entry.publication.title,
      ),
    }, useAsDisplayTitles: true);
    catalog.saveDocumentEdition(id, null);
    catalog.saveEditorial(
      id,
      EditorialContent(metadata: {EditorialField.publisher: null}),
      actor: 'test-user',
      expectedRevision: catalog.editorialState(id).revision,
    );
    const sidecar = ComicInfo(
      title: '侧车标题',
      number: '7',
      edition: '台版',
      publisher: '大然文化',
      languageIso: 'zh-TW',
    );
    expect(
      fillComicSourceMetadata(
        catalog,
        id,
        entry.document.fingerprint!,
        sidecar,
      ),
      isTrue,
    );
    final after = catalog.browseDocument(id)!;
    expect(after.publication.title, '我的卷名');
    expect(after.publication.number, 7);
    expect(after.publication.sortOrder, 7);
    expect(after.edition, isNull);
    expect(after.editionIsManual, isTrue);
    expect(
      catalog.editorialContent(id)?.metadata,
      containsPair(EditorialField.publisher, null),
    );
    expect(
      catalog.editorialContent(id)?.metadata,
      containsPair(EditorialField.language, 'zh-TW'),
    );
    final revision = catalog.editorialState(id).revision;
    expect(
      fillComicSourceMetadata(
        catalog,
        id,
        entry.document.fingerprint!,
        sidecar,
      ),
      isFalse,
    );
    expect(catalog.editorialState(id).revision, revision);
  });

  test(
    'local import uses original folder hints and lets file metadata win',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
      );
      final sample = await _comic(
        p.join(root.path, '台版', '作品', '東立', 'PDF', '01.cbz'),
      );
      final imported = await importer.importFile(sample.path);
      expect(imported.entry.series.title, '作品');
      expect(imported.entry.publication.title, '东立 · 台版 · 第 1 卷');
      expect(imported.entry.publication.number, 1);
      expect(imported.entry.edition, '东立 · 台版');
      expect(imported.entry.editionIsManual, isFalse);
      expect(imported.entry.originLocations, [sample.path]);

      final official = await _comic(
        p.join(root.path, '作品', '某某汉化组', '02.cbz'),
        pageWidth: 9,
      );
      await File('${official.path}.mangatag.json').writeAsString(
        jsonEncode({
          'version': 1,
          'format': 'cbz',
          'sha256': sha256.convert(await official.readAsBytes()).toString(),
          'metadata': {
            'publisher': '東立出版社',
            'edition': '普通版',
            'translator': '官方译者',
          },
        }),
      );
      final metadata = await importer.importFile(official.path);
      expect(metadata.entry.publication.title, '第 2 卷');
      expect(metadata.entry.editionPublisher, '東立出版社');
      expect(metadata.entry.edition, '普通版');
    },
  );

  test(
    'Taiwan locale is an edition fallback, not a generic Chinese tag',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
      );

      for (final (name, language, expected) in [
        ('台湾版作品 第01卷', 'zh-TW', '台版'),
        ('带文字标签 第01卷', 'ZH_Hant_TW', '台版'),
        ('繁体中文作品 第01卷', 'zh-Hant', null),
        ('香港作品 第01卷', 'zh-HK', null),
        ('明确版别 第01卷[港版]', 'zh-TW', '港版'),
      ]) {
        final source = await _comic(
          p.join(root.path, '$name.cbz'),
          metadata:
              '<ComicInfo><LanguageISO>$language</LanguageISO></ComicInfo>',
        );
        final result = await importer.importFile(source.path);
        expect(result.entry.edition, expected, reason: name);
        expect(result.entry.editionIsManual, isFalse);
      }
    },
  );

  test(
    'repeated import preserves manual edits, remarks, progress and the original copy',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final source = await _comic(p.join(root.path, '风之谷', '风之谷-01.cbz'));
      final directory = p.join(root.path, 'managed');
      final first = await LocalComicImporter(
        catalog: catalog,
        directory: directory,
      ).importFile(source.path);
      final id = first.entry.document.id;
      final publication = first.entry.publication.id;
      final series = first.entry.series;
      catalog.savePublicationTitle(publication, '人工卷名');
      catalog.saveSeries(
        Series(
          id: series.id,
          title: series.title,
          author: '人工作者',
          description: '个人整理简介',
          publicationStatus: PublicationStatus.completed,
          createdAt: series.createdAt,
        ),
      );
      catalog.saveRemark(
        LibraryRemarkTarget.publication(publication),
        '缺第 4 页',
      );
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: catalog.pagesForDocument(id)[1].id,
          pageIndex: 1,
          updatedAt: DateTime.utc(2026),
        ),
      );
      final files = await _managedFiles(directory);
      final importer = LocalComicImporter(
        catalog: catalog,
        directory: directory,
      );
      final second = await importer.importFile(source.path);
      expect(second.existing, isTrue);
      expect(second.entry.document.id, id);
      expect(second.entry.publication.id, publication);
      expect(second.entry.publication.title, '人工卷名');
      expect(second.entry.series.author, '人工作者');
      expect(
        second.entry.series.publicationStatus,
        PublicationStatus.completed,
      );
      expect(second.entry.progress!.pageIndex, 1);
      expect(
        catalog.remarkFor(LibraryRemarkTarget.publication(publication)),
        '缺第 4 页',
      );
      expect(await _managedFiles(directory), files);
      expect(catalog.entries, hasLength(1));
    },
  );

  test(
    'a missing managed copy can reattach without losing library identity or remarks',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final source = await _comic(p.join(root.path, '风之谷', '风之谷-01.cbz'));
      final directory = p.join(root.path, 'managed');
      final first = await LocalComicImporter(
        catalog: catalog,
        directory: directory,
      ).importFile(source.path);
      final publication = first.entry.publication.id;
      catalog.savePublicationTitle(publication, '保留的手动卷名');
      catalog.saveRemark(LibraryRemarkTarget.publication(publication), '待确认缺页');
      await File(first.entry.replica!.location).delete();
      final restored = await LocalComicImporter(
        catalog: catalog,
        directory: directory,
      ).importFile(source.path);
      expect(restored.entry.document.id, first.entry.document.id);
      expect(restored.entry.publication.id, publication);
      expect(restored.entry.publication.title, '保留的手动卷名');
      expect(
        catalog.remarkFor(LibraryRemarkTarget.publication(publication)),
        '待确认缺页',
      );
      expect(catalog.entries, hasLength(1));
      expect(await File(restored.entry.replica!.location).exists(), isTrue);
    },
  );

  test(
    'post-commit observer failures keep new and reattached SQLite books readable',
    () async {
      final root = await _workspace();
      final catalog = _catalog();
      final source = await _comic(p.join(root.path, '风之谷', '风之谷-01.cbz'));
      final directory = p.join(root.path, 'managed');
      var changes = 0;
      var followups = 0;
      final seriesNotifications = <SeriesId>[];
      final subscription = catalog.organizationChanges.listen((_) => changes++);
      addTearDown(subscription.cancel);
      void failingSyncNotification() {
        followups++;
        throw StateError('simulated sync notification failure');
      }

      catalog.onLocalLibraryChanged = failingSyncNotification;
      catalog.onNewSeriesImported = (series) {
        seriesNotifications.add(series.id);
        throw StateError('simulated metadata notification failure');
      };
      Future<LocalComicImportResult> import() => LocalComicImporter(
        catalog: catalog,
        directory: directory,
      ).importFile(source.path);
      Future<void> expectReadable(LibraryEntry entry) async {
        final document = await CbzDocument.open(
          entry.replica!.location,
          id: entry.document.id,
        );
        try {
          expect(await document.readPage(1), isNotEmpty);
        } finally {
          await document.close();
        }
      }

      final first = await import();
      final id = first.entry.document.id;
      final publication = first.entry.publication.id;
      expect(changes, 1);
      expect(followups, 1);
      // A failed sync callback does not prevent the later metadata callback.
      expect(seriesNotifications, [first.entry.series.id]);
      await expectReadable(first.entry);

      catalog.onLocalLibraryChanged = null;
      catalog.savePublicationTitle(publication, '保留的手动卷名');
      catalog.saveRemark(LibraryRemarkTarget.publication(publication), '缺页待核对');
      catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageId: catalog.pagesForDocument(id)[1].id,
          pageIndex: 1,
          updatedAt: DateTime.utc(2026),
        ),
      );
      final progress = catalog.browseDocument(id)!.progress!;
      await File(first.entry.replica!.location).delete();
      final beforeReattach = changes;
      catalog.onLocalLibraryChanged = failingSyncNotification;

      final restored = await import();
      expect(restored.entry.document.id, id);
      expect(restored.entry.publication.id, publication);
      expect(restored.entry.publication.title, '保留的手动卷名');
      expect(restored.entry.progress!.pageId, progress.pageId);
      expect(restored.entry.progress!.pageIndex, progress.pageIndex);
      expect(restored.entry.progress!.updatedAt, progress.updatedAt);
      expect(
        catalog.remarkFor(LibraryRemarkTarget.publication(publication)),
        '缺页待核对',
      );
      expect(catalog.entries, hasLength(1));
      expect(changes, beforeReattach + 1);
      expect(followups, 2);
      expect(seriesNotifications, [first.entry.series.id]);
      expect(await _managedFiles(directory), [
        restored.entry.replica!.location,
      ]);
      await expectReadable(restored.entry);
    },
  );

  test(
    'cancelled CBZ import removes only its new managed copy and retains external originals',
    () async {
      final root = await _workspace();
      final source = await _comic(p.join(root.path, '原件.cbz'));
      final before = await source.readAsBytes();
      final directory = p.join(root.path, 'managed');
      final survivor = await _file(
        p.join(directory, 'keep.txt'),
        utf8.encode('existing unrelated data'),
      );
      final catalog = _catalog();
      final cancel = CancellationController();
      final pending = LocalComicImporter(
        catalog: catalog,
        directory: directory,
      ).importFile(source.path, cancellation: cancel.token);
      cancel.cancel();
      await expectLater(
        pending,
        throwsA(
          isA<SourceException>().having(
            (error) => error.kind,
            'kind',
            SourceErrorKind.cancelled,
          ),
        ),
      );
      expect(catalog.entries, isEmpty);
      expect(await _managedFiles(directory), [survivor.path]);
      expect(await source.readAsBytes(), before);
    },
  );

  test(
    'catalog failure and damaged archives leave no orphan managed CBZ',
    () async {
      final root = await _workspace();
      final source = await _comic(p.join(root.path, '原件.cbz'));
      final directory = p.join(root.path, 'managed');
      final importer = LocalComicImporter(
        catalog: _RejectingCatalog(),
        directory: directory,
      );
      await expectLater(importer.importFile(source.path), throwsStateError);
      expect(await _managedFiles(directory), isEmpty);
      expect(await source.exists(), isTrue);
      final invalid = await _file(p.join(root.path, 'bad.cbz'), [1, 2, 3]);
      await expectLater(
        importer.importFile(invalid.path),
        throwsA(isA<Exception>()),
      );
      expect(await _managedFiles(directory), isEmpty);
    },
  );

  test(
    'optional post-import hooks cannot report a committed book as a failed import',
    () async {
      final root = await _workspace();
      final source = await _comic(p.join(root.path, '原件.cbz'));
      final catalog = _catalog();
      final result = await LocalComicImporter(
        catalog: catalog,
        directory: p.join(root.path, 'managed'),
        onMetadata: (_, _, _) =>
            throw StateError('optional metadata callback failed'),
        onImported: (_, _) =>
            throw StateError('optional folder callback failed'),
      ).importFile(source.path);
      expect(result.entry.document.id, catalog.entries.single.document.id);
      expect(await File(result.entry.replica!.location).exists(), isTrue);
    },
  );

  test(
    'known series prefixes are removed without truncating dates or embedded title words',
    () {
      expect(
        ImportTitle.publicationTitle('风之谷 第02卷：腐海', series: '风之谷', number: 2),
        '第 2 卷 · 腐海',
      );
      expect(
        ImportTitle.publicationTitle('风之谷 · 王虫与风之谷', series: '风之谷'),
        '王虫与风之谷',
      );
      expect(ImportTitle.publicationTitle('风之谷外传', series: '风之谷'), '风之谷外传');
      expect(ImportTitle.publicationTitle('再见绘梨', series: '再见绘梨'), '再见绘梨');
      expect(ImportTitle.forScan('风之谷（０２）.cbz', '风之谷').number, 2);
      expect(ImportTitle.forScan('风之谷-10.cbz', '风之谷').number, 10);
      expect(ImportTitle.forScan('漫画2024.cbz', '漫画').number, isNull);
      expect(ImportTitle.forScan('漫画2024-10.cbz', '漫画').number, isNull);
    },
  );
}

class _RejectingCatalog extends MemoryLibraryCatalog {
  @override
  void add(LibraryEntry entry) =>
      throw StateError('simulated failed catalog write');
}

class _PreviewDocument extends ComicDocument {
  _PreviewDocument(this.id);
  @override
  final DocumentId id;
  bool closed = false;
  @override
  String get fingerprint => 'a' * 64;
  @override
  List<ComicPage> get pages => [
    ComicPage(
      id: PageId('${id.value}-page'),
      index: 0,
      locator: _locator,
      size: 1,
    ),
  ];
  @override
  List<DocumentPage> get documentPages => [
    DocumentPage(
      id: PageId('${id.value}-page'),
      pageIndex: 0,
      sourceName: 'page.png',
      locator: _locator,
    ),
  ];
  static const _locator = SourcePageLocator(
    entryName: 'page.png',
    entryOccurrence: 0,
    archiveOrder: 0,
    uncompressedSize: 1,
    crc32: 1,
  );
  @override
  Future<Uint8List> readPage(int index) async => Uint8List(1);
  @override
  Future<void> close() async => closed = true;
}
