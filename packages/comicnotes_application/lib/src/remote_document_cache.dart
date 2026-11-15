import 'dart:convert';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

const defaultRemoteCacheBlockSize = 256 * 1024;
const defaultRemoteCacheMaxBytes = 32 * 1024 * 1024;

/// Uses the same persistent range identity for import and later reader opens.
CachedRandomAccessDataSource cacheRemoteDocumentSource(
  RandomAccessDataSource input, {
  required SourceId sourceId,
  required SourceLocator locator,
  required int blockSize,
  required int maxCachedBytes,
  required CancellationToken? cancellation,
  required PersistentRangeCache? persistentCache,
}) => CachedRandomAccessDataSource(
  input,
  blockSize: blockSize,
  maxCachedBytes: maxCachedBytes,
  ownerCancellation: cancellation,
  persistentCache: persistentCache,
  persistentIdentity: jsonEncode([sourceId.value, locator.value]),
);
