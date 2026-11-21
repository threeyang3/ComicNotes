import 'dart:async';

import 'package:comicnotes/platform/directory_access.dart';
import 'package:comicnotes/platform/local_file_access.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test(
    'directory grant remains until cleanup and concurrent closes share it',
    () async {
      final released = Completer<void>();
      final native = _Access(
        const LocalFileSelection(['/provider/notes'], lease: 'grant'),
        () => released.future,
      );
      final access = (await DirectoryAccess.pick(
        confirmButtonText: '选择',
        fileAccess: native,
      ))!;
      expect(access.path, '/provider/notes');
      expect(native.releases, 0);
      final first = access.close(), second = access.close();
      expect(identical(first, second), isTrue);
      expect(native.releases, 1);
      released.complete();
      await Future.wait([first, second]);
      await access.close();
      expect(native.releases, 1);
    },
  );

  test(
    'failed cleanup can be retried without losing the selected grant',
    () async {
      var attempt = 0;
      final native = _Access(
        const LocalFileSelection(['/provider/notes'], lease: 'grant'),
        () async {
          if (attempt++ == 0) throw StateError('temporary native failure');
        },
      );
      final access = (await DirectoryAccess.pick(
        confirmButtonText: '选择',
        fileAccess: native,
      ))!;
      await expectLater(access.close(), throwsStateError);
      await access.close();
      expect(native.releases, 2);
    },
  );

  test(
    'cancel and invalid multi-directory responses never become a destination',
    () async {
      final cancelled = _Access(null, () async {});
      expect(
        await DirectoryAccess.pick(
          confirmButtonText: '选择',
          fileAccess: cancelled,
        ),
        isNull,
      );
      expect(cancelled.releases, 0);
      for (final paths in [
        ['/provider/one', '/provider/two'],
        ['relative/notes'],
        ['/provider/notes\u0000'],
      ]) {
        final native = _Access(
          LocalFileSelection(paths, lease: 'invalid'),
          () async {},
        );
        await expectLater(
          DirectoryAccess.pick(confirmButtonText: '选择', fileAccess: native),
          throwsFormatException,
        );
        expect(native.releases, 1);
      }
    },
  );
}

class _Access extends LocalFileAccess {
  _Access(this.selection, this.onRelease);
  final LocalFileSelection? selection;
  final Future<void> Function() onRelease;
  int releases = 0;
  @override
  Future<LocalFileSelection?> pick({
    bool folder = false,
    bool forReading = false,
  }) async {
    expect(folder, isTrue);
    expect(forReading, isFalse);
    return selection;
  }

  @override
  Future<void> release(LocalFileSelection value) async {
    expect(value, same(selection));
    releases++;
    await onRelease();
  }
}
