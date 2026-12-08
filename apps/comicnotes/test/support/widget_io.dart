import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

/// Lets real file I/O finish while continuing to service the test's fake clock
/// and microtasks, including writes that were started before this call.
Future<T> finishWidgetIO<T>(WidgetTester tester, Future<T> operation) async {
  var done = false;
  late T value;
  Object? failure;
  StackTrace? failureStack;
  unawaited(
    operation.then<void>(
      (result) {
        value = result;
        done = true;
      },
      onError: (Object error, StackTrace stack) {
        failure = error;
        failureStack = stack;
        done = true;
      },
    ),
  );
  for (var attempt = 0; !done && attempt < 300; attempt++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  if (!done) fail('File I/O did not finish while pumping the widget test');
  if (failure case final error?) {
    Error.throwWithStackTrace(error, failureStack!);
  }
  return value;
}
