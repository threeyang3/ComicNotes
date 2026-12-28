import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/notes/note_attachments.dart';
import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes/features/sync/icloud_drive_sync.dart';
import 'package:comicnotes/features/sync/notes_sync_data.dart';
import 'package:comicnotes/features/sync/nutstore_sync.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/cloud_opds_fixture.dart';

const _series = SeriesId('private-fixture-series');
const _localSeries = SeriesId('independent-fixture-series');
final _pin = _verifier('a');
final _resetPin = _verifier('c');
final _recovery = _verifier('b');
final _resetRecovery = _verifier('d');
const _firstDevice = '00000000-0000-4000-8000-000000000001';
const _secondDevice = 'f0000000-0000-4000-8000-000000000002';

String _verifier(String digit) =>
    'pbkdf2-sha256-v1:${digit * 32}:${digit * 64}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'iCloud Drive carries OPDS, rejects damaged files and keeps newer progress',
    () async {
      final root = await Directory.systemTemp.createTemp('opds-icloud-');
      addTearDown(() => root.delete(recursive: true));
      final folder = _Folder();
      final a = _Peer(root.createTempSync('a-'), folder, false);
      final b = _Peer(root.createTempSync('b-'), folder, false);
      final date = DateTime.utc(2026, 12, 10);
      final source = addOpdsEdition(a.catalog, readAt: date);
      final id = source.documentId;
      final link = a.catalog.onlineCatalogs.promote(id, newSeriesTitle: 'OPDS');
      a.privacy.saveCredentials(pinVerifier: _pin, recoveryVerifier: _recovery);
      a.privacy.setHidden(link.series.id, true);
      await a.connect();
      expect(a.iCloud!.message, isNull);
      final key = folder.files.keys.singleWhere(
        (k) => k.contains('manjian-opds-'),
      );
      final good = folder.files[key]!;
      expect(utf8.decode(good), isNot(contains('temporary-secret')));
      folder.files[key] = utf8.encode('{"version":999}');
      await b.connect();
      expect(b.iCloud!.message, isNotNull);
      expect(b.catalog.onlineCatalogs.connections, isEmpty);
      expect(
        folder.files.keys.where((k) => k.contains('manjian-opds-')),
        hasLength(1),
      );
      folder.files[key] = good;
      await b.syncNow();
      expect(b.iCloud!.message, isNull);
      expect(b.privacy.hiddenSeriesIds, contains(link.series.id));
      expect(b.catalog.entries.single.publication.id, link.publication.id);
      expect(b.catalog.onlineCatalogs.progressForDocument(id)?.pageIndex, 1);
      b.catalog.updateProgress(
        DocumentProgress(
          documentId: id,
          pageIndex: 0,
          pageId: const PageId('opds-book-page-0'),
          updatedAt: date.add(const Duration(hours: 1)),
        ),
      );
      await b.syncNow();
      await a.syncNow();
      expect(a.iCloud!.message, isNull);
      expect(a.catalog.onlineCatalogs.progressForDocument(id)?.pageIndex, 0);
      expect(a.catalog.entries, hasLength(1));
      expect(
        a.catalog.onlineCatalogs
            .syncSnapshot(hidden: a.privacy.hiddenSeriesIds)
            .resources,
        isEmpty,
      );
    },
  );

  for (final (incremental, reassign) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    test('privacy arrives before catalog changes '
        '(incremental=$incremental, reassign=$reassign)', () async {
      final root = await Directory.systemTemp.createTemp('private-sync-test-');
      addTearDown(() => root.delete(recursive: true));
      final folder = _Folder();
      final sender = _Peer(
        root.createTempSync('sender-'),
        folder,
        incremental,
        device: reassign ? _firstDevice : _secondDevice,
      );
      final receiver = _Peer(
        root.createTempSync('receiver-'),
        folder,
        incremental,
        device: reassign ? _secondDevice : _firstDevice,
      );
      sender.catalog.add(_entry(_series));
      sender.privacy.saveCredentials(
        pinVerifier: _pin,
        recoveryVerifier: _recovery,
      );
      sender.privacy.setHidden(_series, true);
      // Independent import of the same exact bytes uses a different series ID.
      if (incremental) receiver.catalog.add(_entry(_localSeries));

      if (incremental) {
        await sender.connectIncrementalFromCompatibility();
      } else {
        await sender.connect();
      }
      expect(folder.publications.first, startsWith('manjian-private-library-'));
      expect(folder.publications[1], startsWith('manjian-progress-'));
      final initialReceiverState = <Set<SeriesId>>[];
      receiver.onMerged = () =>
          initialReceiverState.add(receiver.privacy.hiddenSeriesIds);
      // The data exists, but one directory listing omits its new entry.
      folder.omitPrivacyFromList = true;
      await receiver.connect();
      folder.omitPrivacyFromList = false;
      expect(initialReceiverState, isNotEmpty);
      final effectiveSeries = incremental && !reassign ? _localSeries : _series;
      final hidden = {_series, if (incremental) _localSeries};
      expect(initialReceiverState.first, hidden);
      expect(receiver.catalog.entries.single.series.id, effectiveSeries);
      expect(receiver.privacy.credentials?.pinVerifier, _pin);

      sender.privacy.saveCredentials(
        pinVerifier: _resetPin,
        recoveryVerifier: _resetRecovery,
      );
      await sender.syncNow();
      await receiver.syncNow();
      expect(receiver.privacy.hiddenSeriesIds, hidden);
      expect(receiver.privacy.credentials?.pinVerifier, _resetPin);
      expect(receiver.privacy.credentials?.recoveryVerifier, _resetRecovery);

      receiver.privacy.setHidden(incremental ? _localSeries : _series, false);
      await receiver.syncNow();
      await sender.syncNow();
      expect(sender.privacy.hiddenSeriesIds, isEmpty);
      expect(receiver.privacy.hiddenSeriesIds, isEmpty);
    });
  }

  test(
    'a malformed privacy companion prevents catalog materialization',
    () async {
      final root = await Directory.systemTemp.createTemp('private-sync-test-');
      addTearDown(() => root.delete(recursive: true));
      final folder = _Folder();
      final sender = _Peer(root.createTempSync('sender-'), folder, false);
      final receiver = _Peer(root.createTempSync('receiver-'), folder, false);
      sender.catalog.add(_entry(_series));
      sender.privacy.saveCredentials(
        pinVerifier: _pin,
        recoveryVerifier: _recovery,
      );
      sender.privacy.setHidden(_series, true);
      await sender.connect();
      final name = folder.files.keys.singleWhere(
        (name) => name.contains('manjian-private-library-'),
      );
      final valid = folder.files[name]!;
      folder.files[name] = utf8.encode('{"version":999}');
      await receiver.connect();
      expect(receiver.catalog.entries, isEmpty);

      folder.files[name] = valid;
      await receiver.syncNow();
      expect(receiver.catalog.entries.single.series.id, _series);
      expect(receiver.privacy.hiddenSeriesIds, {_series});
    },
  );
}

LibraryEntry _entry(SeriesId id) => LibraryEntry(
  series: Series(id: id, title: 'Fixture', createdAt: DateTime.utc(2026)),
  publication: Publication(
    id: PublicationId('${id.value}-publication'),
    seriesId: id,
    title: 'Fixture',
    type: PublicationType.volume,
  ),
  document: Document(
    id: DocumentId('${id.value}-document'),
    format: DocumentFormat.cbz,
    fingerprint: 'a' * 64,
    pageCount: 2,
  ),
);

final class _Peer {
  _Peer(
    Directory directory,
    _Folder folder,
    this.incremental, {
    String? device,
  }) {
    final database = sqlite3.openInMemory();
    catalog = SqliteLibraryCatalog(database);
    final accounts = SqliteSourceAccountStore(database);
    final registry = SourceRegistry();
    final notes = NotesSyncData(
      store: SqliteAnnotationStore(database),
      attachments: NoteAttachments('${directory.path}/attachments'),
    );
    final source = _source = WebDavStorageSource.forFolderSync(
      id: _sourceId,
      folder: folder,
    );
    privacy = PrivateLibraryStore(
      file: File.fromUri(directory.uri.resolve(PrivateLibraryStore.fileName)),
    );
    final settings = File.fromUri(directory.uri.resolve('nutstore.json'));
    if (incremental) {
      settings.writeAsStringSync(
        jsonEncode({
          'version': 1,
          'source': _sourceId.value,
          'directory': WebDavStorageSource.root.value,
          'device': device,
          'enabled': false,
        }),
      );
    }
    nutstore = NutstoreSyncController(
      settings: settings,
      notes: notes,
      catalog: catalog,
      accounts: accounts,
      registry: registry,
      folderSource: source,
      onLibraryMerged: () => onMerged?.call(),
    );
    if (incremental) {
      nutstore.attachPrivateLibrary(privacy);
    } else {
      final channel = MethodChannel('test/private-sync/${directory.path}');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, folder.handle);
      _clearChannel = () => messenger.setMockMethodCallHandler(channel, null);
      iCloud = ICloudDriveSyncController(
        settings: File.fromUri(directory.uri.resolve('icloud.json')),
        notes: notes,
        catalog: catalog,
        accounts: accounts,
        registry: registry,
        nutstore: nutstore,
        onLibraryMerged: () => onMerged?.call(),
        channel: channel,
      )..attachPrivateLibrary(privacy);
    }
    addTearDown(() {
      iCloud?.dispose();
      nutstore.dispose();
      _source.dispose();
      _clearChannel?.call();
      privacy.dispose();
      catalog.close();
    });
  }

  static const _sourceId = SourceId('private-sync-fixture');
  final bool incremental;
  late final SqliteLibraryCatalog catalog;
  late final PrivateLibraryStore privacy;
  late final NutstoreSyncController nutstore;
  late final WebDavStorageSource _source;
  ICloudDriveSyncController? iCloud;
  void Function()? _clearChannel;
  void Function()? onMerged;

  Future<void> connect() async {
    if (iCloud case final controller?) {
      await controller.chooseFolder();
    } else {
      await nutstore.restore();
      await nutstore.chooseFolder(
        _sourceId,
        WebDavStorageSource.root,
        incremental: true,
      );
    }
  }

  Future<void> syncNow() => iCloud?.syncNow() ?? nutstore.syncNow();

  Future<void> connectIncrementalFromCompatibility() async {
    await nutstore.restore();
    await nutstore.chooseFolder(_sourceId, WebDavStorageSource.root);
    await nutstore.migrateToIncremental();
    expect(nutstore.target?.incremental, isTrue);
  }
}

final class _Folder implements SyncFolderAccess {
  final _directories = <String>{''};
  final files = <String, Uint8List>{};
  final publications = <String>[];
  bool omitPrivacyFromList = false;

  List<String> _path(Object? value) => (value as List).cast<String>();

  Future<Object?> handle(MethodCall call) async {
    final arguments = call.arguments;
    return switch (call.method) {
      'choose' || 'status' => {'name': 'test folder'},
      'list' =>
        (await list(_path(arguments)))
            ?.map(
              (entry) => {
                'name': entry.name,
                'directory': entry.directory,
                'size': entry.size,
              },
            )
            .toList(),
      'read' => read(
        _path(arguments['path']),
        maxBytes: arguments['maxBytes'] as int,
      ),
      'mkdir' => createDirectory(_path(arguments)),
      'write' => write(
        _path(arguments['path']),
        arguments['bytes'] as Uint8List,
        createOnly: arguments['createOnly'] as bool,
      ),
      'move' => move(
        _path(arguments['from']),
        _path(arguments['to']),
        overwrite: arguments['overwrite'] as bool,
      ),
      'delete' => delete(_path(arguments)),
      _ => throw UnsupportedError(call.method),
    };
  }

  @override
  Future<List<SyncFolderEntry>?> list(List<String> path) async {
    if (!_directories.contains(path.join('/'))) return null;
    final prefix = path.isEmpty ? '' : '${path.join('/')}/';
    String? child(String key) {
      if (!key.startsWith(prefix)) return null;
      final name = key.substring(prefix.length);
      return name.isEmpty || name.contains('/') ? null : name;
    }

    return [
      for (final key in _directories)
        if (child(key) case final name?) SyncFolderEntry(name, directory: true),
      for (final entry in files.entries)
        if (child(entry.key) case final name?
            when !omitPrivacyFromList ||
                !name.startsWith('manjian-private-library-'))
          SyncFolderEntry(name, directory: false, size: entry.value.length),
    ];
  }

  @override
  Future<Uint8List?> read(List<String> path, {required int maxBytes}) async {
    final data = files[path.join('/')];
    if ((data?.length ?? 0) > maxBytes) {
      throw StateError('Fixture exceeds limit');
    }
    return data;
  }

  @override
  Future<bool> createDirectory(List<String> path) async =>
      _directories.add(path.join('/'));

  @override
  Future<bool> delete(List<String> path) async =>
      files.remove(path.join('/')) != null;

  @override
  Future<bool> move(
    List<String> from,
    List<String> to, {
    required bool overwrite,
  }) async {
    if (!overwrite && files.containsKey(to.join('/'))) return false;
    final bytes = files.remove(from.join('/'));
    if (bytes == null) return false;
    return write(to, bytes, createOnly: false);
  }

  @override
  Future<bool> write(
    List<String> path,
    Uint8List bytes, {
    required bool createOnly,
  }) async {
    final key = path.join('/');
    if (createOnly && files.containsKey(key)) return false;
    files[key] = bytes;
    final name = path.last;
    if (name.startsWith('manjian-private-library-') ||
        name.startsWith('manjian-progress-')) {
      publications.add(name);
    }
    return true;
  }
}
