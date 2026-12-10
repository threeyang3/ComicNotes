import 'dart:async';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'local_file_access.dart';

/// A user-selected directory whose File Provider grant remains alive until the
/// whole operation (including preview/confirmation dialogs) has finished.
/// This does not turn a temporary export into a durable destination.
class DirectoryAccess {
  DirectoryAccess._(this.path, this._release);

  final String path;
  final Future<void> Function()? _release;
  bool _closed = false;
  Future<void>? _closing;

  static Future<DirectoryAccess?> pick({
    required String confirmButtonText,
    String? initialDirectory,
    LocalFileAccess? fileAccess,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      final path = await getDirectoryPath(
        confirmButtonText: confirmButtonText,
        initialDirectory: initialDirectory,
      );
      return path == null ? null : DirectoryAccess._(path, null);
    }
    final access = fileAccess ?? LocalFileAccess();
    final selection = await access.pick(folder: true);
    if (selection == null) return null;
    if (selection.paths.length != 1 ||
        !p.isAbsolute(selection.paths.single) ||
        selection.paths.single.contains('\u0000')) {
      await access.release(selection);
      throw FormatException(tr('请选择一个有效文件夹。'));
    }
    return DirectoryAccess._(
      selection.paths.single,
      () => access.release(selection),
    );
  }

  /// Concurrent cleanup shares one release. A failed release can be retried.
  Future<void> close() {
    if (_closed) return Future.value();
    return _closing ??= _close();
  }

  Future<void> _close() async {
    try {
      await _release?.call();
      _closed = true;
    } finally {
      _closing = null;
    }
  }
}
