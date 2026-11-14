import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/app/local_error_log.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test(
    'preserves the first exception even before the log path is ready',
    () async {
      final directory = await Directory.systemTemp.createTemp('manjian-error-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File(p.join(directory.path, LocalErrorLog.fileName));
      final previousFlutterHandler = FlutterError.onError;
      final dispatcher = PlatformDispatcher.instance;
      final previousPlatformHandler = dispatcher.onError;
      addTearDown(() {
        FlutterError.onError = previousFlutterHandler;
        dispatcher.onError = previousPlatformHandler;
      });
      final forwarded = <Object>[];
      FlutterError.onError = (details) => forwarded.add(details.exception);
      dispatcher.onError = (error, stack) {
        forwarded.add(error);
        return true;
      };

      final destination = Completer<Directory>();
      final installation = LocalErrorLog().install(destination.future);
      LocalErrorLog.noteLibraryAction(
        'applyFilters',
        listView: false,
        singleBooks: false,
        authorCount: 1,
        filterCount: 1,
      );
      final first = StateError('First exception');
      final followUp = StateError('Follow-up assertion');
      final stack = StackTrace.fromString(
        '#0  firstFailure (library.dart:42:7)',
      );
      FlutterError.reportError(
        FlutterErrorDetails(exception: first, stack: stack, library: 'widgets'),
      );
      expect(dispatcher.onError!(followUp, StackTrace.current), isTrue);
      expect(forwarded, [first, followUp]);
      expect(file.existsSync(), isFalse);

      destination.complete(directory);
      await installation;
      final original = file.readAsStringSync();
      final report = jsonDecode(original) as Map<String, dynamic>;
      expect(report['source'], 'flutter');
      expect(report['library'], 'widgets');
      expect(report['error'], contains('First exception'));
      expect(report['stack'], stack.toString());
      expect(report['recentLibraryActions'], [
        containsPair('action', 'applyFilters'),
      ]);

      await LocalErrorLog().install(Future.value(directory));
      expect(file.readAsStringSync(), original);
      final later = StateError('First exception of next session');
      expect(dispatcher.onError!(later, stack), isTrue);
      final nextReport =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      expect(nextReport['source'], 'uncaught');
      expect(nextReport['error'], contains('First exception of next session'));
      expect(forwarded, [first, followUp, later]);
    },
  );
}
