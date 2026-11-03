import 'dart:io';
import 'package:archive/archive.dart';
import 'package:comicnotes/features/covers/cover_cache.dart';
import 'package:comicnotes/features/covers/comic_cover.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

  for (final seriesCover in [true, false]) {
    testWidgets(
      'cover decodes to physical display size and remains sharp after resize (seriesCover=$seriesCover)',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1000);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final covers = cache();
        addTearDown(covers.dispose);
        late File file;
        await tester.runAsync(() async {
          file = seriesCover
              ? await File('${root.path}/online-cover.png').writeAsBytes(
                  img.encodePng(img.Image(width: 1600, height: 2400)),
                )
              : (await covers.load(record))!;
        });
        for (final width in [52.0, 164.0]) {
          await tester.runAsync(() async {
            await tester.pumpWidget(
              MaterialApp(
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: width,
                      height: width * 1.5,
                      child: ComicCover(
                        document: record,
                        title: '测试封面',
                        cache: covers,
                        seriesCover: seriesCover ? file.uri : null,
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();
            final image = find.byType(Image);
            await precacheImage(
              tester.widget<Image>(image).image,
              tester.element(image),
            );
          });
          await tester.pumpAndSettle();
          final image = tester
              .renderObject<RenderImage>(find.byType(RawImage))
              .image!;
          expect(image.width, (width * 2).round());
          expect(
            image.height,
            seriesCover ? (width * 3).round() : (width * 2).round(),
          );
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'landscape page fills the detail width and centers in its thumbnail',
    (tester) async {
      const detailKey = ValueKey('detail-cover');
      const thumbnailKey = ValueKey('volume-cover');
      await tester.runAsync(() async {
        final covers = cache();
        addTearDown(covers.dispose);
        final archive = Archive()
          ..addFile(
            ArchiveFile.bytes(
              'cover.png',
              img.encodePng(img.Image(width: 320, height: 160)),
            ),
          );
        await source.writeAsBytes(ZipEncoder().encode(archive));
        expect(await covers.load(record), isNotNull);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  SizedBox(
                    width: 160,
                    child: ComicCover(
                      key: detailKey,
                      document: record,
                      title: '横向封面',
                      cache: covers,
                      adaptiveHeight: true,
                    ),
                  ),
                  SizedBox(
                    width: 40,
                    height: 60,
                    child: ComicCover(
                      key: thumbnailKey,
                      document: record,
                      title: '卷册缩略图',
                      cache: covers,
                      centerInFrame: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        for (final key in [detailKey, thumbnailKey]) {
          final image = find.descendant(
            of: find.byKey(key),
            matching: find.byType(Image),
          );
          await precacheImage(
            tester.widget<Image>(image).image,
            tester.element(image),
          );
        }
      });
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(detailKey)), const Size(160, 80));
      expect(tester.getSize(find.byKey(thumbnailKey)), const Size(40, 60));
      final thumbnail = tester.renderObject<RenderImage>(
        find.descendant(
          of: find.byKey(thumbnailKey),
          matching: find.byType(RawImage),
        ),
      );
      expect(thumbnail.fit, BoxFit.contain);
      expect(thumbnail.alignment, Alignment.center);
      expect(opens, 1);
      await tester.pumpWidget(const SizedBox());
    },
  );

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

  test('cache-only covers never open or repair a comic', () async {
    final covers = cache();
    addTearDown(covers.dispose);
    expect(await covers.load(record, cachedOnly: true), isNull);
    expect(opens, 0);

    final cached = (await covers.load(record))!;
    expect(opens, 1);
    expect((await covers.load(record, cachedOnly: true))?.path, cached.path);

    const broken = [1, 2, 3];
    await cached.writeAsBytes(broken);
    expect(await covers.load(record, cachedOnly: true), isNull);
    expect(await cached.readAsBytes(), broken);
    expect(opens, 1);
  });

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
