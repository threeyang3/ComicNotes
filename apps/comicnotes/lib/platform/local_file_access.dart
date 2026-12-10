import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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

  static const _androidPickerPrefix = '/__manjian_android_saf__/';
  static final _androidIdentity = RegExp(
    r'^android-saf-document:[a-f0-9]{64}$',
  );

  /// An internal name preserves import identity and folder hints for a SAF
  /// selection. It is never a readable source outside its active selection.
  static bool isAndroidSelection(String path) =>
      path.startsWith(_androidPickerPrefix);

  static bool isAndroidDocumentIdentity(String value) =>
      _androidIdentity.hasMatch(value);

  static String displayLocation(String path) {
    if (!isAndroidSelection(path)) return path;
    final name = path
        .substring(_androidPickerPrefix.length)
        .split('/')
        .skip(1)
        .join('/');
    return name.isEmpty ? tr('系统文件选择器') : name;
  }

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
        final path = await getDirectoryPath(confirmButtonText: tr('扫描文件夹'));
        return path == null ? null : LocalFileSelection([path]);
      }
      if (forReading) {
        final file = await openFile(
          confirmButtonText: tr('打开'),
          acceptedTypeGroups: [
            XTypeGroup(
              label: tr('漫画'),
              extensions: const ['cbz', 'pdf', 'epub', 'mobi'],
            ),
          ],
        );
        return file == null ? null : LocalFileSelection([file.path]);
      }
      final files = await openFiles(
        confirmButtonText: tr('导入'),
        acceptedTypeGroups: [
          XTypeGroup(
            label: tr('漫画及 MangaTag 资料'),
            extensions: const ['cbz', 'pdf', 'epub', 'mobi', 'json'],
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

  Future<Uint8List?> bookmarkImportFolder(LocalFileSelection selection) async {
    final lease = selection.lease;
    if (lease == null || !selection.canReference) return null;
    return channel.invokeMethod<Uint8List>('bookmarkImportFolder', lease);
  }

  Future<LocalFileSelection?> reopenImportFolder(Uint8List bookmark) async =>
      LocalFileSelection.decode(
        await channel.invokeMethod<Object?>('reopenImportFolder', bookmark),
      );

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

  Future<String?> androidDocumentIdentity(String path) async {
    if (!isAndroidSelection(path)) return null;
    final identity = await channel.invokeMethod<String>(
      'documentIdentity',
      path,
    );
    return identity != null && isAndroidDocumentIdentity(identity)
        ? identity
        : null;
  }

  Future<Uint8List?> readSmallFile(String path, int limit) async {
    if (isAndroidSelection(path)) {
      return channel.invokeMethod<Uint8List>('readFile', {
        'path': path,
        'limit': limit,
      });
    }
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw FormatException(tr('请选择普通文件。'));
    }
    final file = await File(path).open();
    try {
      if (await file.length() > limit) return null;
      final bytes = await file.read(limit + 1);
      return bytes.length <= limit ? bytes : null;
    } finally {
      await file.close();
    }
  }

  Future<String?> readMangaTagSidecar(String path) async {
    if (!isAndroidSelection(path)) return readLocalMangaTagSidecar(path);
    try {
      final bytes = await channel.invokeMethod<Uint8List>(
        'readMangaTagSidecar',
        {'path': path, 'limit': mangaTagSidecarMaxBytes},
      );
      return bytes == null ? null : utf8.decode(bytes);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on FormatException {
      return null;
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
