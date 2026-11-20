import 'dart:async';

import 'package:comicnotes_reader/src/reader_session_exit.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'only the active exit confirms and a cancelled exit can retry',
    () async {
      final exit = ReaderSessionExit();
      final choice = Completer<bool>();
      var cancelled = 0;
      Future<bool> tryExit(Future<bool> Function()? confirm) => exit.prepare(
        stillCurrent: () => true,
        cancelVolume: () => cancelled++,
        confirmDiscard: confirm,
      );
      final first = tryExit(() => choice.future);
      expect(await tryExit(null), isFalse);
      expect(cancelled, 1);
      choice.complete(false);
      expect(await first, isFalse);
      expect(exit.leaving, isFalse);
      expect(await tryExit(null), isTrue);
      expect(exit.leaving, isTrue);
      expect(await tryExit(null), isFalse);
      expect(cancelled, 2);
    },
  );

  test(
    'a released or superseded document cannot leave a newer route',
    () async {
      final exit = ReaderSessionExit();
      final choice = Completer<bool>();
      final close = Completer<void>();
      var releases = 0;
      final preparing = exit.prepare(
        stillCurrent: () => true,
        cancelVolume: () {},
        confirmDiscard: () => choice.future,
      );
      final first = exit.release(() {
        releases++;
        return close.future;
      });
      expect(exit.release(() async => releases++), same(first));
      choice.complete(true);
      expect(await preparing, isFalse);
      expect(releases, 1);
      close.complete();
      await first;
    },
  );
}
