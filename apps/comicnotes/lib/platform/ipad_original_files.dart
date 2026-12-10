import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math' as math;

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';

/// Keeps durable Apple bookmarks separate from per-open file access leases.
final class IPadOriginalFiles {
  const IPadOriginalFiles({
    this.channel = const MethodChannel('comicnotes/file-access'),
  });

  final MethodChannel channel;

  static final _locator = RegExp(
    r'^(?:ios|macos)-bookmark:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static bool isReference(String locator) =>
      locator.startsWith('ios-bookmark:') ||
      locator.startsWith('macos-bookmark:');

  Future<String> createReference(String path, String selectionLease) async {
    final message = tr('无法保存原文件的访问权限。请确认文件可用后重新选择。');
    final locator = await _invoke('createOriginalReference', {
      'path': path,
      'lease': selectionLease,
    }, message: message);
    if (locator is String &&
        isReference(locator) &&
        _locator.hasMatch(locator)) {
      return locator;
    }
    throw _failure(message);
  }

  Future<IPadOriginalDataSource> openReference(
    String locator, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    if (!_locator.hasMatch(locator)) throw _failure(_unavailable);
    return _acquire('openOriginalReference', locator, cancellation);
  }

  /// Open one in-place picker item for the lifetime of a reading session.
  Future<IPadOriginalDataSource> openSelection(
    String path,
    String selectionLease, {
    CancellationToken? cancellation,
  }) => _acquire('openOriginalSelection', {
    'path': path,
    'lease': selectionLease,
  }, cancellation);

  Future<bool> isReadable(String locator) async {
    try {
      await _stat(SourceLocator(locator));
      return true;
    } on SourceException {
      return false;
    }
  }

  Future<void> forgetReference(String locator) =>
      channel.invokeMethod<void>('forgetOriginalReference', locator);

  Future<SourceStat> _stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => _withFilePath(locator.value, (path) async {
    final FileStat stat;
    try {
      stat = await FileStat.stat(path);
    } on FileSystemException catch (error) {
      throw _failure(_unavailable, error);
    }
    if (stat.type != FileSystemEntityType.file) throw _failure(_unavailable);
    return SourceStat(
      locator: locator,
      kind: SourceEntryKind.file,
      size: stat.size,
      modifiedAt: stat.modified.toUtc(),
    );
  }, cancellation: cancellation);

  Future<T> _withFilePath<T>(
    String locator,
    Future<T> Function(String) action, {
    CancellationToken? cancellation,
  }) async {
    final scope = await openReference(locator, cancellation: cancellation);
    try {
      final result = await action(scope.identifier);
      cancellation?.throwIfCancelled();
      return result;
    } finally {
      await scope.close();
    }
  }

  Future<IPadOriginalDataSource> _acquire(
    String method,
    Object args,
    CancellationToken? cancellation,
  ) async {
    cancellation?.throwIfCancelled();
    final value = await _invoke(method, args, message: _unavailable);
    final lease = switch (value) {
      {'lease': final String id} when id.isNotEmpty => id,
      _ => null,
    };
    try {
      cancellation?.throwIfCancelled();
      if (value case {'path': final String path, 'size': final int size}
          when lease != null &&
              path.startsWith('/') &&
              !path.contains('\u0000') &&
              size >= 0) {
        return IPadOriginalDataSource._(this, path, lease, size);
      }
      throw _failure(_unavailable);
    } catch (_) {
      if (lease != null) await _release(lease);
      rethrow;
    }
  }

  Future<Object?> _invoke(
    String method,
    Object args, {
    required String message,
  }) async {
    try {
      return await channel.invokeMethod<Object?>(method, args);
    } on PlatformException catch (error) {
      if (error.code == 'original_changed') {
        final message = tr('原文件已更改。请选择同一版本的文件，原阅读记录仍保留。');
        throw SourceException(
          kind: SourceErrorKind.integrity,
          message: message,
          retryable: false,
          cause: IPadOriginalFileException(message, cause: error),
        );
      }
      throw _failure(message, error);
    } on MissingPluginException catch (error) {
      throw _failure(message, error);
    }
  }

  Future<Uint8List> _read(String lease, int offset, int length) async {
    final data = await _invoke('readOriginalReference', {
      'lease': lease,
      'offset': offset,
      'length': length,
    }, message: _unavailable);
    if (data is Uint8List && data.length <= length) return data;
    throw _failure(_unavailable);
  }

  Future<void> _release(String lease) async {
    try {
      await channel.invokeMethod<void>('closeOriginalReference', lease);
    } on PlatformException catch (error, stack) {
      developer.log(
        'Could not close an iPad original file lease',
        name: 'comicnotes_file_access',
        error: error,
        stackTrace: stack,
      );
    } on MissingPluginException {
      // The native host has already been torn down.
    }
  }

  static String get _unavailable => Platform.isMacOS
      ? tr('无法读取原文件。请检查文件位置和访问权限，或重新选择同一版本的文件。')
      : tr('无法读取原文件。请在「文件」App 中确认它可用，然后重试或重新选择。');

  static SourceException _failure(
    String message, [
    Object? cause,
  ]) => SourceException(
    // A cloud provider can be temporarily offline. Keep the replica eligible
    // for a subsequent open instead of marking it missing in the catalog.
    kind: SourceErrorKind.unavailable,
    message: message,
    retryable: true,
    cause: IPadOriginalFileException(message, cause: cause),
  );
}

/// Reads only the requested archive range via the iPad file coordinator.
/// The retained grant also authorizes companion lookup at [identifier].
final class IPadOriginalDataSource
    implements CancellableRandomAccessDataSource {
  IPadOriginalDataSource._(
    this._owner,
    this.identifier,
    this._lease,
    this._size,
  );

  final IPadOriginalFiles _owner;
  @override
  final String identifier;
  final String _lease;
  final int _size;
  Future<void> _pendingReads = Future<void>.value();
  Future<void>? _closing;

  @override
  bool get supportsRandomAccess => true;

  @override
  Future<int> length() async {
    _checkOpen();
    return _size;
  }

  @override
  Future<Uint8List> read(int offset, int maxLength) =>
      readCancellable(offset, maxLength);

  @override
  Future<Uint8List> readCancellable(
    int offset,
    int maxLength, {
    CancellationToken? cancellation,
  }) {
    _checkOpen();
    cancellation?.throwIfCancelled();
    if (offset < 0 || offset > _size || maxLength < 0) {
      throw RangeError('Invalid read range for original file of length $_size');
    }
    if (offset == _size || maxLength == 0) return Future.value(Uint8List(0));
    final count = math.min(maxLength, _size - offset);
    final read = _pendingReads.then((_) async {
      cancellation?.throwIfCancelled();
      final bytes = await _owner._read(_lease, offset, count);
      cancellation?.throwIfCancelled();
      return bytes;
    });
    _pendingReads = read.then<void>((_) {}, onError: (_) {});
    return read;
  }

  @override
  Future<void> close() =>
      _closing ??= _pendingReads.then((_) => _owner._release(_lease));

  void _checkOpen() {
    if (_closing != null) throw StateError('Data source is closed');
  }
}

final class IPadOriginalFileException implements Exception {
  const IPadOriginalFileException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => message;
}

/// Ordinary local files and bookmarked originals share the local source ID.
final class IPadReferencedLocalSource extends LocalStorageSource {
  const IPadReferencedLocalSource({this.originals = const IPadOriginalFiles()});

  final IPadOriginalFiles originals;

  @override
  Future<T> withFilePath<T>(
    SourceLocator locator,
    Future<T> Function(String) action, {
    CancellationToken? cancellation,
  }) => IPadOriginalFiles.isReference(locator.value)
      ? originals._withFilePath(
          locator.value,
          action,
          cancellation: cancellation,
        )
      : super.withFilePath(locator, action, cancellation: cancellation);

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => IPadOriginalFiles.isReference(locator.value)
      ? originals._stat(locator, cancellation: cancellation)
      : super.stat(locator, cancellation: cancellation);

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) => IPadOriginalFiles.isReference(locator.value)
      ? originals.openReference(locator.value, cancellation: cancellation)
      : super.openRandomAccess(locator, cancellation: cancellation);
}
