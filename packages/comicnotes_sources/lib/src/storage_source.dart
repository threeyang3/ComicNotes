import 'package:comicnotes_core/comicnotes_core.dart';

import 'cancellation.dart';
import 'random_access_data_source.dart';

final class SourceCapabilities {
  const SourceCapabilities({
    this.browse = false,
    this.stat = false,
    this.randomAccess = false,
    this.download = false,
  });

  final bool browse;
  final bool stat;
  final bool randomAccess;
  final bool download;
}

enum SourceEntryKind { file, directory }

final class SourceEntry {
  const SourceEntry({
    required this.locator,
    required this.name,
    required this.kind,
    this.size,
    this.modifiedAt,
    this.revision,
    this.path,
  });

  final SourceLocator locator;
  final String name;
  final SourceEntryKind kind;
  final int? size;
  final DateTime? modifiedAt;
  final String? revision;
  final String? path;
}

final class SourceStat {
  const SourceStat({
    required this.locator,
    required this.kind,
    this.size,
    this.modifiedAt,
    this.revision,
    this.name,
    this.path,
  });

  final SourceLocator locator;
  final SourceEntryKind kind;
  final int? size;
  final DateTime? modifiedAt;
  final String? revision;
  final String? name;
  final String? path;
}

abstract interface class StorageSource {
  SourceId get id;
  String get displayName;
  SourceCapabilities get capabilities;

  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  });

  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  });

  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  });
}

/// Optional lookup for a file whose name is the original name plus a suffix
/// in the same folder, including sources that use opaque file locators.
abstract interface class SiblingStorageSource {
  Future<SourceLocator?> siblingWithSuffix(
    SourceLocator file,
    String suffix, {
    CancellationToken? cancellation,
  });
}

/// Optional whole-file transfer for an explicit download. A reader must still
/// use openRandomAccess and may surface a Range failure.
abstract interface class DownloadStorageSource {
  Stream<List<int>> openDownload(
    SourceLocator locator, {
    CancellationToken? cancellation,
  });
}
