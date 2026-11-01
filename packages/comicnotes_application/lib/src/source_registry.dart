import 'dart:async';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

final class SourceRegistry {
  SourceRegistry([Iterable<StorageSource> sources = const []]) {
    for (final source in sources) {
      register(source);
    }
  }

  final Map<SourceId, StorageSource> _sources = {};
  final _changes = StreamController<void>.broadcast(sync: true);
  Stream<void> get changes => _changes.stream;

  Iterable<StorageSource> get sources => _sources.values;

  bool contains(SourceId id) => _sources.containsKey(id);

  void register(StorageSource source) {
    if (_sources.containsKey(source.id)) {
      throw StateError('Storage source already registered: ${source.id.value}');
    }
    _sources[source.id] = source;
    _changes.add(null);
  }

  void unregister(SourceId id) {
    if (_sources.remove(id) != null) _changes.add(null);
  }

  StorageSource require(SourceId id) {
    final source = _sources[id];
    if (source != null) return source;
    throw SourceException(
      kind: SourceErrorKind.unavailable,
      message: 'Storage source is not registered: ${id.value}',
      retryable: false,
    );
  }
}
