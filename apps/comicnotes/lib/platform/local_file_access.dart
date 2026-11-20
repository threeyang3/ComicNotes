import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

/// Native leases keep selected file URLs readable through a cold launch and
/// until their import or temporary reading session finishes.
class LocalFileSelection {
  const LocalFileSelection(this.paths, {this.lease, this.canReference = false});
  final List<String> paths;
  final String? lease;
  final bool canReference;
  static LocalFileSelection? decode(Object? value) {
    if (value is! Map || value['paths'] is! List) return null;
    final paths = (value['paths'] as List).whereType<String>().toList();
    return paths.isEmpty
        ? null
        : LocalFileSelection(
            paths,
            lease: value['lease'] as String?,
            canReference: value['canReference'] == true,
          );
  }
}

typedef LocalFileOpen =
    Future<({Future<void> closed})?> Function(LocalFileSelection selection);

class LocalFileAccess {
  LocalFileAccess({
    this.channel = const MethodChannel('comicnotes/file-access'),
  });
  final MethodChannel channel;
  bool _closed = false;
  Future<void> _queue = Future<void>.value();

  Future<LocalFileSelection?> pick({
    bool folder = false,
    bool forReading = false,
  }) async {
    try {
      return LocalFileSelection.decode(
        await channel.invokeMethod<Object?>(
          folder
              ? 'pickFolder'
              : forReading
              ? 'pickComicToRead'
              : 'pickFiles',
        ),
      );
    } on MissingPluginException {
      if (folder) {
        final path = await getDirectoryPath(confirmButtonText: '扫描文件夹');
        return path == null ? null : LocalFileSelection([path]);
      }
      if (forReading) {
        final file = await openFile(
          confirmButtonText: '打开',
          acceptedTypeGroups: const [
            XTypeGroup(label: '漫画', extensions: ['cbz', 'pdf', 'epub', 'mobi']),
          ],
        );
        return file == null ? null : LocalFileSelection([file.path]);
      }
      final files = await openFiles(
        confirmButtonText: '导入',
        acceptedTypeGroups: const [
          XTypeGroup(
            label: '漫画及 MangaTag 资料',
            extensions: ['cbz', 'pdf', 'epub', 'mobi', 'json'],
          ),
        ],
      );
      return files.isEmpty
          ? null
          : LocalFileSelection(files.map((file) => file.path).toList());
    }
  }

  Future<void> release(LocalFileSelection value) async {
    if (value.lease == null) return;
    try {
      await channel.invokeMethod<void>('release', value.lease);
    } on MissingPluginException {
      /* Previews have no native lease. */
    }
  }

  Future<void> copyFile(String source, String target) async {
    try {
      await channel.invokeMethod<void>('copyFile', {
        'source': source,
        'target': target,
      });
    } on MissingPluginException {
      await File(source).copy(target);
    }
  }

  Future<List<FileSystemEntity>> listDirectory(String path) async {
    try {
      final rows = await channel.invokeListMethod<Object?>(
        'listDirectory',
        path,
      );
      return [
        for (final row in rows ?? const [])
          if (row is Map && row['path'] is String)
            if (row['directory'] == true)
              Directory(row['path'] as String)
            else
              File(row['path'] as String),
      ];
    } on MissingPluginException {
      return Directory(path).list(followLinks: false).toList();
    }
  }

  Future<void> openSelection(
    LocalFileSelection selection,
    LocalFileOpen onOpen,
  ) async {
    ({Future<void> closed})? reader;
    try {
      if (!_closed) reader = await onOpen(selection);
    } finally {
      if (reader == null) {
        await release(selection);
      } else {
        // Allow the next request to present while this reader still owns its
        // original file. Releasing a security scope early can break later reads.
        unawaited(
          reader.closed
              .whenComplete(() => release(selection))
              .catchError(_reportOpenFailure),
        );
      }
    }
  }

  void _reportOpenFailure(Object error, StackTrace stack) {
    developer.log(
      'Unable to finish an external comic request',
      name: 'comicnotes_file_access',
      error: error,
      stackTrace: stack,
    );
  }

  Future<void> start(LocalFileOpen onOpen) async {
    void enqueue(Object? value) {
      final selection = LocalFileSelection.decode(value);
      if (selection == null) return;
      _queue = _queue
          .then((_) => openSelection(selection, onOpen))
          .catchError(_reportOpenFailure);
    }

    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') enqueue(call.arguments);
    });
    try {
      final pending = await channel.invokeListMethod<Object?>('ready');
      for (final value in pending ?? const []) {
        enqueue(value);
      }
      // Processing a file may keep its reader open. Finish registering the
      // inbox now so other deep-link handlers can also become ready.
      if (pending?.isNotEmpty == true) {
        // Let the first queued request cancel startup restoration before the
        // caller continues; do not wait for the opened reader to be closed.
        await Future<void>.delayed(Duration.zero);
      }
    } on MissingPluginException {
      /* Not an Apple host. */
    }
  }

  void dispose() {
    _closed = true;
    channel.setMethodCallHandler(null);
    channel.invokeMethod<void>('pause').catchError((Object _) {});
  }
}
