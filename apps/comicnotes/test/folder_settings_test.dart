import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/folders/folder_settings.dart';
import 'package:comicnotes/features/reader/reader_preferences_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  FolderLocation remote(
    String id, {
    String account = 'account-a',
    String provider = 'quark',
    List<String> parents = const [],
  }) => FolderLocation.remote(
    provider: provider,
    accountId: account,
    locator: id,
    ancestorLocators: parents,
    displayPath: '同名文件夹',
  );

  test(
    'nearest folder fields inherit separately, series remains authoritative',
    () {
      final store = ReaderPreferencesStore();
      store.setDefaults(const ReaderPreferences(layout: 'vertical'));
      final root = FolderLocation.local('/漫画');
      final child = FolderLocation.local('/漫画/日漫');
      final leaf = FolderLocation.local('/漫画/日漫/作品');
      store.saveFolder(
        root,
        const FolderSettings(
          reading: ReaderPreferences(direction: 'rightToLeft'),
          cover: FolderCoverPolicy.leftHalf,
        ),
      );
      store.saveFolder(
        child,
        const FolderSettings(cover: FolderCoverPolicy.rightHalf),
      );
      store.rememberDocumentFolder('book', leaf);
      expect(
        store.forSeries('series', documentId: 'book').direction,
        'rightToLeft',
      );
      expect(
        store.inheritedFolderSettings(leaf).cover,
        FolderCoverPolicy.rightHalf,
      );
      store.save('series', const ReaderPreferences(layout: 'continuous'));
      expect(
        store.forSeries('series', documentId: 'book').layout,
        'continuous',
      );
      store.reset('series');
      expect(
        store.forSeries('series', documentId: 'book').direction,
        'rightToLeft',
      );
      store.saveFolder(child, const FolderSettings());
      expect(
        store.inheritedFolderSettings(leaf).cover,
        FolderCoverPolicy.leftHalf,
      );
      store.saveFolder(root, const FolderSettings());
      expect(store.forSeries('series', documentId: 'book').layout, 'vertical');
    },
  );

  test(
    'local paths normalize dot segments without matching sibling name prefixes',
    () {
      final store = ReaderPreferencesStore();
      store.saveFolder(
        FolderLocation.local('/漫画/系列/./'),
        const FolderSettings(reading: ReaderPreferences(layout: 'continuous')),
      );
      expect(
        store.forSeries('a', localFilePath: '/漫画/系列/版本/01.cbz').layout,
        'continuous',
      );
      expect(
        store.forSeries('b', localFilePath: '/漫画/系列续篇/01.cbz').layout,
        'horizontal',
      );
      expect(
        FolderLocation.local('/漫画/系列').key,
        FolderLocation.local('/漫画/other/../系列/').key,
      );
    },
  );

  test(
    'remote directory identity isolates account, provider and opaque ID',
    () {
      final store = ReaderPreferencesStore();
      store.saveFolder(
        remote('directory:1'),
        const FolderSettings(
          reading: ReaderPreferences(direction: 'rightToLeft'),
        ),
      );
      final nested = remote('directory:2', parents: ['root', 'directory:1']);
      expect(store.forSeries('a', folder: nested).direction, 'rightToLeft');
      expect(
        store
            .forSeries('a', folder: remote('directory:1', account: 'account-b'))
            .direction,
        isNull,
      );
      expect(
        store
            .forSeries('a', folder: remote('directory:1', provider: '115'))
            .direction,
        isNull,
      );
      expect(
        store.forSeries('a', folder: remote('directory:10')).direction,
        isNull,
      );
      FolderLocation webdav(String endpoint) => FolderLocation.remote(
        provider: 'webdav',
        accountId: 'same-user',
        locator: 'webdav:/books',
        ancestorLocators: [],
        displayPath: 'Books',
        sourceScope: endpoint,
      );
      store.saveFolder(
        webdav('https://first.example/dav'),
        const FolderSettings(cover: FolderCoverPolicy.rightHalf),
      );
      expect(
        store
            .inheritedFolderSettings(webdav('https://second.example/dav'))
            .cover,
        isNull,
      );
    },
  );

  test(
    'restart keeps folder identities, clear inheritance and document origins',
    () async {
      final dir = Directory.systemTemp.createTempSync('folder-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/preferences.json');
      final store = ReaderPreferencesStore(file: file);
      final parent = remote('parent');
      final child = remote('child', parents: ['parent']);
      store.saveFolder(
        parent,
        const FolderSettings(
          reading: ReaderPreferences(layout: 'continuous'),
          cover: FolderCoverPolicy.leftHalf,
        ),
      );
      store.saveFolder(
        child,
        const FolderSettings(cover: FolderCoverPolicy.original),
      );
      store.rememberDocumentFolders({'one': child, 'two': child});
      store.rememberLastRead('one');
      store.save('override', const ReaderPreferences(doublePage: true));
      await store.flush();
      final restored = ReaderPreferencesStore(file: file);
      expect(restored.folderForDocument('one')!.key, child.key);
      expect(restored.folderForDocument('two')!.ancestors, ['parent']);
      expect(restored.forSeries('a', documentId: 'one').layout, 'continuous');
      expect(
        restored.inheritedFolderSettings(child).cover,
        FolderCoverPolicy.original,
      );
      expect(
        restored.forSeries('override', documentId: 'one').doublePage,
        isTrue,
      );
      expect(restored.lastReadDocumentId, 'one');
      restored.saveFolder(child, const FolderSettings());
      await restored.flush();
      expect(
        ReaderPreferencesStore(file: file).inheritedFolderSettings(child).cover,
        FolderCoverPolicy.leftHalf,
      );
    },
  );

  test(
    'legacy local imports use original directory rather than managed copy',
    () {
      final store = ReaderPreferencesStore();
      const id = DocumentId('book');
      final series = Series(id: const SeriesId('series'), title: 'Series');
      final entry = LibraryEntry(
        series: series,
        publication: Publication(
          id: const PublicationId('volume'),
          seriesId: series.id,
          title: 'Volume',
        ),
        document: Document(id: id, format: DocumentFormat.cbz, pageCount: 1),
        replica: DocumentReplica(
          id: const DocumentReplicaId('replica'),
          documentId: id,
          sourceId: const SourceId('local'),
          kind: DocumentReplicaKind.managedLocal,
          location: '/应用数据/documents/book.cbz',
        ),
        originLocations: [
          Uri.file(
            Platform.isWindows ? r'D:\漫画\作品\01.cbz' : '/漫画/作品/01.cbz',
          ).toString(),
        ],
      );
      expect(
        store.folderForEntry(entry)!.locator,
        p.join(Platform.isWindows ? r'D:\' : '/', '漫画', '作品'),
      );
      final known = remote('stable-folder');
      store.rememberDocumentFolder(id.value, known);
      expect(store.folderForEntry(entry)!.key, known.key);
    },
  );

  test(
    'malformed folder entry does not discard valid settings or legacy defaults',
    () {
      final dir = Directory.systemTemp.createTempSync('folder-settings-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final location = FolderLocation.local('/漫画');
      final file = File('${dir.path}/preferences.json')
        ..writeAsStringSync(
          jsonEncode({
            'version': 3,
            'defaults': const ReaderPreferences(layout: 'vertical').toJson(),
            'series': <String, Object>{},
            'folders': [
              {'location': 'broken', 'settings': {}},
              {
                'location': location.toJson(),
                'settings': const FolderSettings(
                  cover: FolderCoverPolicy.rightHalf,
                ).toJson(),
              },
            ],
            'documentFolders': {'bad': false, 'good': location.toJson()},
          }),
        );
      final restored = ReaderPreferencesStore(file: file);
      expect(restored.forSeries('a').layout, 'vertical');
      expect(restored.folderForDocument('bad'), isNull);
      expect(restored.folderForDocument('good')!.key, location.key);
      expect(
        restored.inheritedFolderSettings(location).cover,
        FolderCoverPolicy.rightHalf,
      );
    },
  );

  test('failed flush preserves saved folder settings and bindings', () async {
    final dir = Directory.systemTemp.createTempSync('folder-settings-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/preferences.json');
    final store = ReaderPreferencesStore(file: file);
    addTearDown(store.dispose);
    final old = FolderLocation.local('/旧目录');
    final next = FolderLocation.local('/新目录');
    store.saveFolder(
      old,
      const FolderSettings(cover: FolderCoverPolicy.leftHalf),
    );
    store.rememberDocumentFolder('book', old);
    await store.flush();
    final blocked = await Directory('${file.path}.tmp').create();
    store.saveFolder(old, const FolderSettings());
    store.rememberDocumentFolder('book', next);
    await expectLater(store.flush(), throwsA(isA<FileSystemException>()));
    final committed = ReaderPreferencesStore(file: file);
    addTearDown(committed.dispose);
    expect(
      committed.inheritedFolderSettings(old).cover,
      FolderCoverPolicy.leftHalf,
    );
    expect(committed.folderForDocument('book')!.key, old.key);
    await blocked.delete();
    await store.flush();
    final retried = ReaderPreferencesStore(file: file);
    addTearDown(retried.dispose);
    expect(retried.inheritedFolderSettings(old).isEmpty, isTrue);
    expect(retried.folderForDocument('book')!.key, next.key);
  });
}
