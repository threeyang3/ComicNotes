import 'package:comicnotes_sources/comicnotes_sources.dart'
    show CancellationToken;

import 'shared_web_read.dart';
import 'web_comic_http.dart';

/// The reader only knows about catalogs, chapter lists and page requests.
/// Implementations own their network clients for the lifetime of one route.
abstract interface class WebSourceSession {
  Map get metadata;
  Future<Object?> call(String method, [List args = const []]);
  void close();
}

/// Queueing an extra request on a script worker consumes its execution
/// timeout even while another call is running.
abstract interface class SerialWebSourceSession implements WebSourceSession {}

/// Native catalogs can release obsolete searches and directory requests.
/// Imported scripts keep their original call protocol and serial queue.
abstract interface class CancellableWebCatalogSession
    implements WebSourceSession {
  /// Only settings that affect results or directory metadata belong here.
  Object? get catalogSettings;

  Future<Map> searchWorks(
    String query,
    int page, {
    Object? cursor,
    CancellationToken? cancellation,
    bool refresh = false,
  });

  Future<Map> workDetails(
    String comic, {
    CancellationToken? cancellation,
    bool resuming = false,
  });
}

/// Per-source in-flight requests. Repeated reads share both transport and
/// parsing until the last reader leaves. Never retain a failed response.
final class WebSourceRequests<K, T> {
  final _pending = <K, SharedWebRead<T>>{};

  Future<T> run(
    K key,
    Future<T> Function(CancellationToken) start, {
    CancellationToken? cancellation,
  }) async {
    cancellation?.throwIfCancelled();
    var read = _pending[key];
    if (read == null || read.abandoned) {
      read = _pending[key] = SharedWebRead<T>(start);
    }
    try {
      return await read.join(cancellation);
    } finally {
      if (read.abandoned && identical(_pending[key], read)) {
        _pending.remove(key);
      }
    }
  }

  void cancelAll() {
    for (final read in _pending.values) {
      read.cancel();
    }
    _pending.clear();
  }
}

/// Native sources can stop a chapter request when no readers remain.
/// Implementations also share a pending request with call('chapter', ...).
abstract interface class CancellableWebChapterSession
    implements WebSourceSession {
  Future<List<String>> chapterPages(
    String comic,
    String? episode, {
    CancellationToken? cancellation,
  });
}

/// Built-in sites may keep image connections warm between chapters.
/// The owning route closes this client after its documents have closed.
abstract interface class WebChapterImageSession implements WebSourceSession {
  WebComicHttp get chapterHttp;
}
