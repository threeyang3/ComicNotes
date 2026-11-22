import 'dart:io';

import 'package:comicnotes/features/privacy/private_library_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter_test/flutter_test.dart';

const _work = SeriesId('private-work');
final _pin = _verifier('a');
final _recovery = _verifier('b');
final _newPin = _verifier('c');
final _newRecovery = _verifier('d');

String _verifier(String digit) =>
    'pbkdf2-sha256-v1:${digit * 32}:${digit * 64}';

void main() {
  test('persists hide, restore, and atomic credential changes', () async {
    final root = await Directory.systemTemp.createTemp('private-library-test-');
    addTearDown(() => root.delete(recursive: true));
    final file = File.fromUri(root.uri.resolve(PrivateLibraryStore.fileName));
    final first = PrivateLibraryStore(file: file);
    final oldBackup = PrivateLibraryStore();
    addTearDown(first.dispose);
    addTearDown(oldBackup.dispose);

    first.saveCredentials(pinVerifier: _pin, recoveryVerifier: _recovery);
    first.setHidden(_work, true);
    oldBackup.merge(first);
    final reopened = PrivateLibraryStore(file: file);
    addTearDown(reopened.dispose);
    expect(reopened.hiddenSeriesIds, {_work});
    expect(reopened.credentials?.pinVerifier, _pin);

    reopened.saveCredentials(
      pinVerifier: _newPin,
      recoveryVerifier: _newRecovery,
    );
    expect(reopened.hiddenSeriesIds, {_work});
    reopened.setHidden(_work, false);
    reopened.merge(oldBackup);
    final afterReset = PrivateLibraryStore(file: file);
    addTearDown(afterReset.dispose);
    expect(afterReset.hiddenSeriesIds, isEmpty);
    expect(afterReset.credentials, (
      pinVerifier: _newPin,
      recoveryVerifier: _newRecovery,
    ));
  });

  test('concurrent hide wins until an observed restore', () {
    final first = PrivateLibraryStore();
    final second = PrivateLibraryStore();
    final third = PrivateLibraryStore();
    for (final store in [first, second, third]) {
      addTearDown(store.dispose);
    }
    first.saveCredentials(pinVerifier: _pin, recoveryVerifier: _recovery);
    first.setHidden(_work, true);
    second.merge(first);
    final original = first.snapshot;

    first.setHidden(_work, false);
    second.setHidden(_work, false);
    second.setHidden(_work, true);
    final firstReveal = first.snapshot;
    final secondHide = second.snapshot;
    first.merge(second);
    second.mergeSnapshots([firstReveal]);
    third.mergeSnapshots([secondHide, firstReveal]);
    expect(first.hiddenSeriesIds, {_work});
    expect(second.hiddenSeriesIds, {_work});
    expect(third.hiddenSeriesIds, {_work});
    expect(first.snapshot.encode(), third.snapshot.encode());

    third.setHidden(_work, false);
    final restored = PrivateLibrarySnapshot.decode(third.snapshot.encode());
    first.mergeSnapshots([restored, secondHide, original]);
    expect(first.hiddenSeriesIds, isEmpty);
  });

  test(
    'a verified local alias stays hidden on restart and can restore the work',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'private-library-test-',
      );
      addTearDown(() => root.delete(recursive: true));
      final file = File.fromUri(root.uri.resolve(PrivateLibraryStore.fileName));
      const alias = SeriesId('device-local-copy');
      final peer = PrivateLibraryStore();
      addTearDown(peer.dispose);
      peer.saveCredentials(pinVerifier: _pin, recoveryVerifier: _recovery);
      peer.setHidden(_work, true);
      final first = PrivateLibraryStore(file: file);
      addTearDown(first.dispose);
      first.merge(peer);
      first.linkVerifiedSeries([(_work, alias)]);

      final reopened = PrivateLibraryStore(file: file);
      addTearDown(reopened.dispose);
      expect(reopened.hiddenSeriesIds, {_work, alias});
      reopened.setHidden(alias, false);
      peer.mergeSnapshots([reopened.snapshot]);
      expect(peer.hiddenSeriesIds, isEmpty);
    },
  );

  test('unreadable state stays unavailable and is left intact', () async {
    final root = await Directory.systemTemp.createTemp('private-library-test-');
    addTearDown(() => root.delete(recursive: true));
    final file = File.fromUri(root.uri.resolve(PrivateLibraryStore.fileName));
    await file.writeAsString('{"device":"damaged file"}');
    final store = PrivateLibraryStore(file: file);
    addTearDown(store.dispose);
    expect(store.unavailable, isTrue);
    expect(
      () =>
          store.saveCredentials(pinVerifier: _pin, recoveryVerifier: _recovery),
      throwsStateError,
    );
    expect(() => store.snapshot, throwsStateError);
    expect(await file.readAsString(), '{"device":"damaged file"}');
  });
}
