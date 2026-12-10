import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Writes one complete snapshot after a quiet period. An explicit flush joins
/// any in-flight write and drains changes made while that write was running.
class ReaderPreferencesPersistence {
  ReaderPreferencesPersistence(this.file, this.snapshot);

  static const debounce = Duration(milliseconds: 250);
  final File file;
  final Map<String, Object?> Function() snapshot;
  Timer? _timer;
  Future<void>? _writing;
  int _revision = 0;
  int _written = 0;

  void changed() {
    _revision++;
    _timer?.cancel();
    _timer = Timer(debounce, () => unawaited(flushBestEffort()));
  }

  Future<void> flush({bool drain = true}) async {
    _timer?.cancel();
    _timer = null;
    final requested = _revision;
    while (_written < (drain ? _revision : requested)) {
      await (_writing ??= _write().whenComplete(() => _writing = null));
    }
  }

  Future<void> flushBestEffort() async {
    try {
      await flush();
    } on FileSystemException catch (error) {
      debugPrint('阅读偏好暂未写入 · ${error.message}'); // l10n-ignore
    }
  }

  Future<void> _write() async {
    final revision = _revision;
    final content = jsonEncode(snapshot());
    final temporary = File('${file.path}.tmp');
    await file.parent.create(recursive: true);
    try {
      await temporary.writeAsString(content, flush: true);
      await temporary.rename(file.path);
      _written = revision;
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }
}
