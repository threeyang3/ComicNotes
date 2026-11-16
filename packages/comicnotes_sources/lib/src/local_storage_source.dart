import 'dart:io';

import 'package:comicnotes_core/comicnotes_core.dart';

import 'cancellation.dart';
import 'local_file_data_source.dart';
import 'random_access_data_source.dart';
import 'source_exception.dart';
import 'storage_source.dart';

base class LocalStorageSource implements StorageSource {
  const LocalStorageSource({this.id = const SourceId('local')});

  @override
  final SourceId id;

  @override
  String get displayName => 'Local';

  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(browse: true, stat: true, randomAccess: true);

  /// Runs a file operation while any platform access required by [locator]
  /// remains valid. The resolved path must only be used inside [action].
  Future<T> withFilePath<T>(
    SourceLocator locator,
    Future<T> Function(String) action, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final result = await action(locator.value);
    cancellation?.throwIfCancelled();
    return result;
  }

  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final directory = Directory(locator.value);
    if (!await directory.exists()) {
      throw SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Directory does not exist: ${locator.value}',
        retryable: false,
      );
    }
    final result = <SourceEntry>[];
    await for (final entity in directory.list(followLinks: false)) {
      cancellation?.throwIfCancelled();
      final stat = await entity.stat();
      result.add(
        SourceEntry(
          locator: SourceLocator(entity.path),
          name: _basename(entity.path),
          kind: stat.type == FileSystemEntityType.directory
              ? SourceEntryKind.directory
              : SourceEntryKind.file,
          size: stat.type == FileSystemEntityType.file ? stat.size : null,
          modifiedAt: stat.modified.toUtc(),
        ),
      );
    }
    return result;
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    final stat = await FileStat.stat(locator.value);
    cancellation?.throwIfCancelled();
    if (stat.type == FileSystemEntityType.notFound) {
      throw SourceException(
        kind: SourceErrorKind.notFound,
        message: 'Path does not exist: ${locator.value}',
        retryable: false,
      );
    }
    return SourceStat(
      locator: locator,
      kind: stat.type == FileSystemEntityType.directory
          ? SourceEntryKind.directory
          : SourceEntryKind.file,
      size: stat.type == FileSystemEntityType.file ? stat.size : null,
      modifiedAt: stat.modified.toUtc(),
    );
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    LocalFileDataSource? source;
    try {
      source = await LocalFileDataSource.open(locator.value);
      cancellation?.throwIfCancelled();
      return source;
    } on FileSystemException catch (error) {
      throw SourceException(
        kind: error.osError?.errorCode == 2 || error.osError?.errorCode == 20
            ? SourceErrorKind.notFound
            : SourceErrorKind.unavailable,
        message: 'Could not open local file',
        retryable: false,
        cause: error,
      );
    } catch (_) {
      if (source != null) await source.close();
      rethrow;
    }
  }

  static String _basename(String value) {
    final normalized = value.replaceAll('\\', '/');
    final parts = normalized.split('/').where((part) => part.isNotEmpty);
    return parts.isEmpty ? value : parts.last;
  }
}
