import 'dart:async';
import 'package:comicnotes_ipad/comicnotes_ipad.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/ipad-files');
  const transfer = IPadFileTransfer();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('cancelled exports do not report success', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => false);
    expect(await transfer.exportDirectory('/tmp/staged'), isFalse);
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await transfer.exportDirectory('/tmp/staged'), isFalse);
  });

  test('absolute path is required before invoking the host', () async {
    var calls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      calls++;
      return true;
    });
    await expectLater(
      transfer.exportDirectory('relative'),
      throwsArgumentError,
    );
    await expectLater(
      transfer.exportDirectory('/tmp/\u0000bad'),
      throwsArgumentError,
    );
    expect(calls, 0);
    expect(await transfer.exportDirectory('/tmp/staged'), isTrue);
    expect(calls, 1);
  });

  test(
    'Android note restore uses its own import method and the same lease',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'importNoteBackup') {
          return {'path': '/tmp/note-copy', 'token': 'note-backup'};
        }
        expect(call.arguments, 'note-backup');
        return null;
      });
      final backup = (await transfer.importBackup(notesOnly: true))!;
      expect(backup.path, '/tmp/note-copy');
      await backup.close();
      expect(calls, ['importNoteBackup', 'releaseImport']);
    },
  );

  test(
    'cancelled import has no lease; malformed replies are rejected',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      expect(await transfer.importBackup(), isNull);
      for (final value in [
        {'path': 'relative', 'token': 'fixture'},
        {'path': '/tmp/staged', 'token': '../user-file'},
        {'path': '/tmp/staged', 'token': 7},
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => value);
        await expectLater(transfer.importBackup(), throwsFormatException);
      }
    },
  );

  test(
    'lease closes once for concurrent callers and retries failed cleanup',
    () async {
      var releases = 0;
      final gate = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'importBackup')
          return {'path': '/tmp/copy', 'token': 'fixture-1'};
        expect(call.method, 'releaseImport');
        expect(call.arguments, 'fixture-1');
        releases++;
        if (releases == 1) throw PlatformException(code: 'cleanup_failed');
        await gate.future;
        return null;
      });
      final backup = (await transfer.importBackup())!;
      expect(backup.path, '/tmp/copy');
      await expectLater(backup.close(), throwsA(isA<PlatformException>()));
      final a = backup.close(), b = backup.close();
      gate.complete();
      await Future.wait([a, b]);
      await backup.close();
      expect(releases, 2);
    },
  );
}
