import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

const _id = '00000000-0000-4000-8000-000000000001';
const _stage = 'staging/$_id.part';

void main() {
  late Directory root;
  late OfflineFiles files;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('offline-checkpoint-files-');
    addTearDown(() => root.delete(recursive: true));
    files = OfflineFiles(await root.resolveSymbolicLinks());
  });

  Future<void> stage(List<int> bytes, [String path = _stage]) async {
    final writer = await files.create(path);
    try {
      await writer.write(Uint8List.fromList(bytes));
      await writer.flush();
    } finally {
      await writer.close();
    }
  }

  for (final selected in [false, true]) {
    final mode = selected ? 'selected volume' : 'private storage';
    group('offline publication in $mode', () {
      const location = '00000000-0000-4000-8000-000000000002';
      final prefix = selected ? 'locations/$location/' : '';
      final staging = '${prefix}$_stage';
      final target = '${prefix}objects/$_id.cbz';

      setUp(() async {
        final dir = await Directory('${root.path}/离线 漫画').create();
        final path = await dir.resolveSymbolicLinks();
        files = OfflineFiles(
          path,
          resolveLocation: (id) async => id == location ? path : null,
        );
      });

      test('publishes verified bytes with recoverable ownership', () async {
        expect(await files.length(target), isNull);
        expect(await files.readCheckpoint(staging), isNull);
        await files.deleteCheckpoint(staging);
        await stage([1, 2, 3], staging);
        await files.publish(staging, target);
        final moved = files.movesStagingOnPublish(target);
        expect(
          moved,
          selected &&
              (Platform.isWindows || Platform.isMacOS || Platform.isIOS),
        );
        expect(await files.length(staging), moved ? isNull : 3);
        if (!moved) await files.delete(staging);
        expect(await File(await files.path(target)).readAsBytes(), [1, 2, 3]);
      });

      test('a collision preserves both files', () async {
        await stage([1, 2, 3], staging);
        final existing = File(await files.path(target));
        await existing.parent.create(recursive: true);
        await existing.writeAsBytes([4, 5]);
        await expectLater(
          files.publish(staging, target),
          throwsA(isA<FileSystemException>()),
        );
        expect(await existing.readAsBytes(), [4, 5]);
        expect(await File(await files.path(staging)).readAsBytes(), [1, 2, 3]);
      });
    });
  }

  test(
    'append discards uncheckpointed tail and preserves the verified prefix',
    () async {
      await stage([0, 1, 2, 3, 90, 91, 92]);
      final writer = await files.resume(_stage, 4);
      try {
        await writer.write(Uint8List.fromList([4, 5, 6]));
        await writer.flush();
      } finally {
        await writer.close();
      }
      expect(await File(await files.path(_stage)).readAsBytes(), [
        0,
        1,
        2,
        3,
        4,
        5,
        6,
      ]);
      final blocks = await files.readPrefix(_stage, 6, chunkSize: 4).toList();
      expect(blocks, [
        [0, 1, 2, 3],
        [4, 5],
      ]);
    },
  );

  test(
    'bounded atomic metadata replacement keeps the previous complete checkpoint',
    () async {
      await stage([1, 2, 3]);
      await files.writeCheckpoint(_stage, '{"offset":1}');
      await files.writeCheckpoint(_stage, '{"offset":2}');
      expect(await files.readCheckpoint(_stage), '{"offset":2}');
      expect(
        await File('${root.path}/staging/$_id.resume.tmp').exists(),
        isFalse,
      );
      await expectLater(
        files.writeCheckpoint(
          _stage,
          'x' * (OfflineFiles.maximumCheckpointBytes + 1),
        ),
        throwsFormatException,
      );
      expect(await files.readCheckpoint(_stage), '{"offset":2}');
      await files.deleteCheckpoint(_stage);
      expect(await files.readCheckpoint(_stage), isNull);
      expect(await files.length(_stage), 3);
    },
  );

  test(
    'short stage and oversized metadata are rejected without extending the file',
    () async {
      await stage([1, 2, 3]);
      await expectLater(files.resume(_stage, 4), throwsFormatException);
      await expectLater(
        files.readPrefix(_stage, 4, chunkSize: 2).drain<void>(),
        throwsFormatException,
      );
      expect(await files.length(_stage), 3);
      await File(
        '${root.path}/staging/$_id.resume.json',
      ).writeAsString('x' * (OfflineFiles.maximumCheckpointBytes + 1));
      await expectLater(files.readCheckpoint(_stage), throwsFormatException);
    },
  );

  for (final suffix in ['resume.json', 'resume.tmp']) {
    test(
      'checkpoint $suffix symlink cannot read, write or delete an external file',
      () async {
        await stage([1, 2, 3]);
        final external = File('${root.path}/keep.txt');
        await external.writeAsString('keep this content');
        await Link('${root.path}/staging/$_id.$suffix').create(external.path);
        await expectLater(
          files.writeCheckpoint(_stage, 'new'),
          throwsStateError,
        );
        await expectLater(files.deleteCheckpoint(_stage), throwsStateError);
        if (suffix == 'resume.json') {
          await expectLater(files.readCheckpoint(_stage), throwsStateError);
        }
        expect(await external.readAsString(), 'keep this content');
        expect(await files.length(_stage), 3);
      },
    );
  }

  test('only a staging part can be resumed or own a checkpoint', () async {
    await expectLater(files.resume('objects/$_id.cbz', 1), throwsStateError);
    await expectLater(
      files.writeCheckpoint('../outside.part', 'data'),
      throwsStateError,
    );
    await expectLater(
      files.writeCheckpoint('staging/$_id.resume.json', 'data'),
      throwsStateError,
    );
  });
}
