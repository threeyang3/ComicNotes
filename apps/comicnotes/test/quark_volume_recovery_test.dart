import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:comicnotes/features/accounts/cloud_accounts.dart'
    show quarkExperimentEnabled;
import 'package:comicnotes/features/library/remote_file_relocation.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:sqlite3/sqlite3.dart';

import 'remote_fixture.dart' show checkImage;

const _fid = 'same/opaque-FID';
const _cdn = 'dl-pc-zb-cf.pds.quark.cn';

void main() {
  test(
    'local Quark recovery checks content before attaching to the old volume',
    () async {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      final catalog = SqliteLibraryCatalog(db);
      final records = SqliteSourceAccountStore(db);
      final documents = SqliteDocumentStore(db);
      final notes = SqliteAnnotationStore(db);
      final registry = SourceRegistry();
      final now = DateTime.utc(2026, 11, 8);
      final pages = [_page(12), _page(35)];
      final originalBytes = _archive(pages);
      final differentBytes = _archive([pages.first, _page(55)]);
      expect(differentBytes.length, originalBytes.length);

      (SourceAccount, QuarkStorageSource) connect(
        String name,
        Uint8List bytes,
      ) {
        final row = SourceAccount(
          id: SourceId(name),
          provider: 'quark',
          accountId: 'local:${generateUuidV4()}',
          authProfileId: quarkLocalAuthProfileId,
          displayName: '同名读者',
          credentialRef: 'fixture/$name',
          lifecycle: SourceLifecycle.configured,
          enabled: true,
          createdAt: now,
          updatedAt: now,
        );
        records.save(row);
        final session = SourceSession();
        addTearDown(session.revoke);
        final source = QuarkStorageSource(
          id: row.id,
          displayName: row.displayName,
          api: QuarkApi(
            session: QuarkSession.fromCookieHeader('session=$name'),
            transport: _QuarkTransport(bytes),
          ),
          session: session,
        );
        registry.register(source);
        return (row, source);
      }

      const factory = DefaultDocumentFactory();
      final original = connect('original', originalBytes);
      final wrong = connect('wrong', differentBytes);
      final matching = connect('matching', originalBytes);
      final locator = QuarkLocator.file(_fid);
      final cancellation = CancellationController().token;
      final originalBinding = SourceBinding(registry, original.$2);
      final entry = (await const BrowseDirectory().execute(
        originalBinding,
        QuarkLocator.root,
        cancellation: cancellation,
      )).single;
      final imported =
          (await AddRemotePublication(
                catalog: catalog,
                validateFirstPage: checkImage,
                inspector: factory,
              ).execute(
                binding: originalBinding,
                entry: entry,
                title: '卷一',
                newSeriesTitle: '测试系列',
                cancellation: cancellation,
              ))
              .entry;
      final document = imported.document;
      final previous = imported.replica!;
      final page = catalog.pagesForDocument(document.id)[1];
      catalog.updateProgress(
        DocumentProgress(
          documentId: document.id,
          pageId: page.id,
          pageIndex: 1,
          updatedAt: now,
        ),
      );
      notes.save(
        Annotation(
          id: 'fixture-note',
          documentId: document.id,
          pageId: page.id,
          kind: AnnotationKind.region,
          body: '原卷册笔记',
          region: NormalizedRect(.1, .1, .3, .3),
          createdAt: now,
          updatedAt: now,
        ),
      );

      original.$2.session.revoke();
      registry.unregister(original.$1.id);
      records.save(
        original.$1.change(
          lifecycle: SourceLifecycle.disconnected,
          enabled: false,
        ),
      );
      Future<bool> recover(QuarkStorageSource source) =>
          verifyLocalQuarkVolumeRecovery(
            catalog: catalog,
            inspector: factory,
            binding: SourceBinding(registry, source),
            document: document,
            previous: previous,
            cancellation: cancellation,
            isCurrent: () => true,
          );

      expect(await recover(wrong.$2), isFalse);
      expect(catalog.findRemote(wrong.$1.id, locator), isNull);
      expect(documents.replicasForDocument(document.id).single.id, previous.id);
      expect(catalog.browseDocument(document.id)!.progress!.pageId, page.id);

      expect(await recover(matching.$2), isTrue);
      expect(catalog.entries.single.document.id, document.id);
      final replicas = documents.replicasForDocument(document.id);
      expect(
        replicas.map((replica) => replica.sourceId),
        unorderedEquals([original.$1.id, matching.$1.id]),
      );
      expect(
        catalog.findRemote(matching.$1.id, locator)?.document.id,
        document.id,
      );
      expect(
        replicas
            .singleWhere((replica) => replica.sourceId == original.$1.id)
            .id,
        previous.id,
      );
      expect(catalog.findRemote(wrong.$1.id, locator), isNull);
      expect(catalog.pagesForDocument(document.id)[1].id, page.id);
      expect(catalog.browseDocument(document.id)!.progress!.pageIndex, 1);
      final retainedNote = notes.forDocument(document.id).single;
      expect(retainedNote.pageId, page.id);
      expect(retainedNote.body, '原卷册笔记');
      expect(
        records.all().singleWhere((row) => row.id == original.$1.id).enabled,
        isFalse,
      );

      final reopened = await OpenDocumentUseCase(
        documents: documents,
        replicas: documents,
        pageMaps: catalog,
        sources: registry,
        factory: factory,
      ).execute(document.id);
      try {
        expect(reopened.id, document.id);
        expect(reopened.documentPages[1].id, page.id);
        expect(await reopened.readPage(1), pages[1]);
      } finally {
        await reopened.close();
      }
    },
    skip: !quarkExperimentEnabled ? 'Requires MANJIAN_QUARK_EXPERIMENT' : false,
  );
}

Uint8List _page(int color) {
  final image = img.Image(width: 256, height: 256);
  img.fill(image, color: img.ColorRgb8(color, 10, 20));
  return img.encodePng(image, level: 0);
}

Uint8List _archive(List<Uint8List> pages) {
  final archive = Archive();
  for (final (index, bytes) in pages.indexed) {
    archive.addFile(
      ArchiveFile.bytes('page-$index.png', bytes)
        ..compression = CompressionType.none,
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

final class _QuarkTransport implements QuarkTransport {
  _QuarkTransport(this.bytes);

  final Uint8List bytes;

  @override
  Future<QuarkResponse> send(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    String? body,
    required CancellationToken cancellation,
  }) async {
    cancellation.throwIfCancelled();
    if (uri.host == _cdn) {
      expect(method, 'GET');
      final range = RegExp(
        r'^bytes=(\d+)-(\d+)$',
      ).firstMatch(headers['Range']!)!;
      final start = int.parse(range[1]!);
      final end = int.parse(range[2]!);
      return QuarkResponse(
        statusCode: 206,
        headers: {
          'content-range': ['bytes $start-$end/${bytes.length}'],
        },
        body: Stream.value(Uint8List.sublistView(bytes, start, end + 1)),
      );
    }

    expect(uri.host, 'drive-pc.quark.cn');
    final file = {
      'fid': _fid,
      'file': true,
      'dir': false,
      'file_name': '卷一.cbz',
      'pdir_fid': '0',
      'size': bytes.length,
      'updated_at': 1794096000000,
    };
    final Object data = switch (uri.path) {
      '/1/clouddrive/file/sort' => {
        'list': [file],
      },
      '/1/clouddrive/file/info' when uri.queryParameters['fid'] == _fid => file,
      '/1/clouddrive/file/download' => [
        {...file, 'download_url': 'https://$_cdn/fixture'},
      ],
      _ => throw StateError('Unexpected Quark recovery fixture request'),
    };
    return QuarkResponse(
      statusCode: 200,
      body: Stream.value(utf8.encode(jsonEncode({'code': 0, 'data': data}))),
    );
  }

  @override
  void close() {}
}
