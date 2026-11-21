import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late Directory covers;
  late Directory ranges;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('comic-cache-budget-');
    addTearDown(() => root.delete(recursive: true));
    covers = await Directory(p.join(root.path, 'covers')).create();
    ranges = await Directory(p.join(root.path, 'remote-range-cache')).create();
  });

  DiskCacheBudget createBudget(int limit) => DiskCacheBudget(
    directory: root,
    cacheDirectories: ['covers', 'remote-range-cache'],
    maxBytes: limit,
  );

  Future<File> write(Directory directory, String name, int bytes) async {
    final file = File(p.join(directory.path, name));
    await file.parent.create(recursive: true);
    return file.writeAsBytes(Uint8List(bytes));
  }

  test(
    'evicts the oldest across caches before writing any new bytes',
    () async {
      final oldCover = await write(covers, 'older.png', 40);
      final oldRange = await write(ranges, 'older.block', 40);
      final newest = await write(covers, 'recent.png', 20);
      final offline = await write(root, 'offline/book.cbz', 200);
      final imported = await write(root, 'documents/book.cbz', 200);
      await oldCover.setLastModified(DateTime.utc(2025, 1));
      await oldRange.setLastModified(DateTime.utc(2025, 2));
      await newest.setLastModified(DateTime.utc(2025, 3));
      final budget = createBudget(110);

      // A read touches the older cover. It stays active until release, and its
      // updated age is still respected during the next application launch.
      final release = (await budget.protect(oldCover))!;
      final reservation = await budget.reserve(covers, 45);
      expect(reservation, isNotNull);
      expect(await oldRange.exists(), isFalse);
      expect(await oldCover.exists(), isTrue);
      expect(await newest.exists(), isTrue);
      final newCover = await write(covers, 'new.png', 45);
      await reservation!.finish(published: newCover);
      release();
      release();

      final reopened = createBudget(90);
      await reopened.trim();
      expect(await newest.exists(), isFalse);
      expect(await oldCover.exists(), isTrue);
      expect(await newCover.exists(), isTrue);
      expect(await offline.length(), 200);
      expect(await imported.length(), 200);
    },
  );

  test(
    'reservations are atomic and reducing the cap waits for in-use files',
    () async {
      final budget = createBudget(100);
      final concurrent = await Future.wait([
        budget.reserve(covers, 60),
        budget.reserve(ranges, 60),
      ]);
      expect(concurrent.whereType<DiskCacheReservation>(), hasLength(1));
      final saved = await write(covers, 'active.png', 60);
      final release = await concurrent.first!.finish(
        published: saved,
        holdPublished: true,
      );
      expect(release, isNotNull);
      await budget.setLimit(30);
      expect(await saved.exists(), isTrue);
      expect(await budget.reserve(ranges, 1), isNull);
      release!();
      await budget.trim();
      expect(await saved.exists(), isFalse);
      final next = await budget.reserve(ranges, 30);
      expect(next, isNotNull);
      await next!.finish();
    },
  );

  test(
    'new launch recovers staged files and never follows linked paths',
    () async {
      final staging = await write(ranges, '.part-crashed', 200);
      final outside = await write(root, 'offline/book.cbz', 200);
      final link = Link(p.join(covers.path, 'linked'));
      await link.create(outside.parent.path);
      final budget = createBudget(40);
      await budget.trim();
      expect(await staging.exists(), isFalse);
      expect(await budget.reserve(Directory(link.path), 1), isNull);
      expect(await outside.length(), 200);
      expect(await link.exists(), isTrue);
    },
    skip: Platform.isWindows,
  );

  test(
    'range index recovers from eviction by a different cache writer',
    () async {
      final budget = createBudget(75);
      final cache = PersistentRangeCache(ranges, budget: budget);
      Future<PersistentRangeCacheSession> open() => cache.open(
        identity: 'cloud/book.cbz',
        revision: 'revision-1',
        length: 16,
        blockSize: 16,
      );
      final bytes = Uint8List.fromList(List.generate(16, (i) => i));
      final first = await open();
      addTearDown(first.close);
      first.write(0, bytes);
      await first.close();
      final active = await open();
      addTearDown(active.close);
      expect(await active.read(0, 16), bytes);

      final reservation = (await budget.reserve(covers, 36))!;
      final cover = await write(covers, 'recent.png', 36);
      await reservation.finish(published: cover);
      expect(await active.read(0, 16), isNull);
      active.write(0, bytes);
      await active.close();
      expect(await cover.exists(), isFalse);

      final reopened = await open();
      addTearDown(reopened.close);
      expect(await reopened.read(0, 16), bytes);
    },
  );

  test('range recovery reuses the shared scan after a cache clear', () async {
    final bytes = Uint8List.fromList(List.generate(16, (i) => i));
    Future<PersistentRangeCacheSession> open(PersistentRangeCache cache) =>
        cache.open(
          identity: 'cloud/book.cbz',
          revision: 'revision-1',
          length: 16,
          blockSize: 16,
        );
    final writer = await open(PersistentRangeCache(ranges));
    addTearDown(writer.close);
    writer.write(0, bytes);
    await writer.close();
    await write(ranges, '.part-interrupted', 16);

    final inspected = _CountingDirectory(ranges);
    final budget = createBudget(100);
    var generation = 0;
    final cache = PersistentRangeCache(
      inspected,
      budget: budget,
      generation: () => generation,
    );
    final recovered = await open(cache);
    addTearDown(recovered.close);
    expect(await recovered.read(0, 16), bytes);
    expect(inspected.listCalls, 0);
    expect(
      await File(p.join(ranges.path, '.part-interrupted')).exists(),
      false,
    );
    await recovered.close();

    await ranges.delete(recursive: true);
    await budget.didClear(ranges);
    generation++;
    final emptied = await open(cache);
    addTearDown(emptied.close);
    expect(await emptied.read(0, 16), isNull);
    expect(inspected.listCalls, 0);
    emptied.write(0, bytes);
    await emptied.close();
    final reopened = await open(cache);
    addTearDown(reopened.close);
    expect(await reopened.read(0, 16), bytes);
  });
}

class _CountingDirectory implements Directory {
  _CountingDirectory(this.delegate);
  final Directory delegate;
  int listCalls = 0;

  @override
  String get path => delegate.path;

  @override
  Future<Directory> create({bool recursive = false}) =>
      delegate.create(recursive: recursive);

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) {
    listCalls++;
    return delegate.list(recursive: recursive, followLinks: followLinks);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
