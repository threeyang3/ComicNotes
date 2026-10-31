import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

final class SourceRegistry {
  SourceRegistry([Iterable<StorageSource> sources = const []]) {
    for (final source in sources) {
      register(source);
    }
  }

  final Map<SourceId, StorageSource> _sources = {};

  Iterable<StorageSource> get sources => _sources.values;

  bool contains(SourceId id) => _sources.containsKey(id);

  void register(StorageSource source) {
    if (_sources.containsKey(source.id)) {
      throw StateError('Storage source already registered: ${source.id.value}');
    }
    _sources[source.id] = source;
  }

  void unregister(SourceId id) {
    _sources.remove(id);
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
