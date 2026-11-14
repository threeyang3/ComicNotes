import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Keep the first report from this process so follow-up framework assertions
/// cannot replace the exception that started the failure.
class LocalErrorLog {
  static const fileName = 'manjian-first-error.json';
  static LocalErrorLog? _active;

  final _recentActions = Queue<Map<String, Object>>();
  final _startedAt = DateTime.now().toUtc();
  Directory? _directory;
  String? _firstReport;

  Future<void> install(Future<Directory> directory) async {
    _active = this;
    final previousFlutterHandler = FlutterError.onError;
    FlutterError.onError = (details) {
      _record(
        'flutter',
        details.exception,
        details.stack,
        library: details.library,
        context: details.context,
      );
      previousFlutterHandler?.call(details);
    };
    final dispatcher = PlatformDispatcher.instance;
    final previousPlatformHandler = dispatcher.onError;
    dispatcher.onError = (error, stack) {
      _record('uncaught', error, stack);
      return previousPlatformHandler?.call(error, stack) ?? false;
    };

    try {
      _directory = await directory;
    } catch (_) {
      debugPrint('Manjian could not open the local error log directory.');
      return;
    }
    _write();
  }

  /// Only screen state and counts are recorded here, without library names.
  static void noteLibraryAction(
    String action, {
    required bool listView,
    required bool singleBooks,
    required int authorCount,
    required int filterCount,
  }) {
    final log = _active;
    if (log == null || log._firstReport != null) return;
    final actions = log._recentActions;
    if (actions.length == 12) actions.removeFirst();
    actions.addLast({
      'at': DateTime.now().toUtc().toIso8601String(),
      'action': action,
      'view': listView ? 'list' : 'gallery',
      'unit': singleBooks ? 'book' : 'series',
      'authorCount': authorCount,
      'filterCount': filterCount,
    });
  }

  void _record(
    String source,
    Object error,
    StackTrace? stack, {
    String? library,
    DiagnosticsNode? context,
  }) {
    if (_firstReport != null) return;
    try {
      _firstReport = const JsonEncoder.withIndent('  ').convert({
        'at': DateTime.now().toUtc().toIso8601String(),
        'startedAt': _startedAt.toIso8601String(),
        'pid': pid,
        'source': source,
        'library': ?library,
        if (context != null) 'context': _bounded(context.toDescription(), 1024),
        'type': error.runtimeType.toString(),
        'error': _bounded(error.toString(), 8192),
        'stack': _bounded((stack ?? StackTrace.current).toString(), 65536),
        if (stack == null) 'stackIsReportLocation': true,
        'recentLibraryActions': _recentActions.toList(),
      });
      _write();
    } catch (_) {
      debugPrint('Manjian could not encode the local error report.');
    }
  }

  void _write() {
    final directory = _directory;
    final report = _firstReport;
    if (directory == null || report == null) return;
    final path = p.join(directory.path, fileName);
    try {
      final pending = File('$path.$pid.tmp');
      pending.writeAsStringSync('$report\n', flush: true);
      pending.renameSync(path);
    } on FileSystemException {
      debugPrint('Manjian could not write the local error report.');
    }
  }

  String _bounded(String value, int maxLength) =>
      value.length <= maxLength ? value : '${value.substring(0, maxLength)}…';
}
