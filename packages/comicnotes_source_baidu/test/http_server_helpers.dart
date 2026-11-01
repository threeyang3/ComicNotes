import 'dart:async';
import 'dart:io';

/// Only expected peer-disconnect failures are tolerated. TestFailure, StateError,
/// and unrelated socket failures must reach the test zone.
Future<void> runServerHandler(FutureOr<void> Function() handler) async {
  try {
    await handler();
  } on SocketException catch (e) {
    if (!{32, 54, 57, 104}.contains(e.osError?.errorCode)) rethrow;
  }
}
