import 'dart:io';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'remote_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late File source;
  late Document record;
  var opens = 0;
  Future<ComicDocument> open(DocumentId id) async {
    opens++;
    return CbzDocument.open(source.path, id: id);
  }

  CoverCache cache() =>
      CoverCache(directory: '${root.path}/covers', openDocument: open);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('manjian-cover-');
    source = await File(
      '${root.path}/comic.cbz',
    ).writeAsBytes(remoteArchive(count: 2));
    record = Document(
      id: const DocumentId('opaque/book/id'),
      format: DocumentFormat.cbz,
      pageCount: 2,
      fingerprint: 'edition-1',
    );
    opens = 0;
  });
  tearDown(() async => root.delete(recursive: true));

  test(
    'existing book gets a real thumbnail; concurrent and restarted reads reuse disk',
    () async {
      final first = cache();
      final results = await Future.wait([
        first.load(record),
        first.load(record),
      ]);
      expect(opens, 1);
      expect(results[0]!.path, results[1]!.path);
      final thumbnail = img.decodePng(await results.first!.readAsBytes())!;
      expect(thumbnail.width, 440);
      first.dispose();
      // Source can be offline after restart and the cover remains available.
      await source.rename('${source.path}.offline');
      final second = cache();
      expect((await second.load(record))!.path, results.first!.path);
      expect(opens, 1);
      second.dispose();
    },
  );

  test(
    'corrupt cache is repaired and new edition receives a different thumbnail',
    () async {
      final first = cache();
      final image = (await first.load(record))!;
      first.dispose();
      await image.writeAsBytes([1, 2, 3]);
      final second = cache();
      expect(await second.load(record), isNotNull);
      expect(img.decodePng(await image.readAsBytes()), isNotNull);
      final changed = Document(
        id: record.id,
        format: record.format,
        pageCount: 2,
        fingerprint: 'edition-2',
      );
      expect((await second.load(changed))!.path, isNot(image.path));
      expect(opens, 3);
      second.dispose();
    },
  );

  test(
    'unavailable source fails softly and can retry when available',
    () async {
      final first = cache();
      final original = await source.readAsBytes();
      await source.delete();
      expect(await first.load(record), isNull);
      await source.writeAsBytes(original);
      expect(await first.load(record), isNotNull);
      first.dispose();
    },
  );
  test(
    'remote cover reads bounded ranges and restart makes no source calls',
    () async {
      final remote = RemoteFixture(remoteArchive(count: 12));
      Future<ComicDocument> remoteOpen(DocumentId id) async =>
          CbzDocument.openSource(
            await remote.openRandomAccess(candidate.locator),
            id: id,
          );
      final first = CoverCache(
        directory: '${root.path}/remote-covers',
        openDocument: remoteOpen,
      );
      expect(await first.load(record), isNotNull);
      expect(remote.transferred, lessThan(remote.bytes.length ~/ 2));
      expect(remote.closes, 1);
      final reads = remote.reads;
      first.dispose();
      remote.readError = StateError('offline');
      final restarted = CoverCache(
        directory: '${root.path}/remote-covers',
        openDocument: remoteOpen,
      );
      expect(await restarted.load(record), isNotNull);
      expect(remote.reads, reads);
      expect(remote.opens, 1);
      restarted.dispose();
    },
  );
}
