import 'dart:async';
import 'package:comicnotes_sources/comicnotes_sources.dart';

/// One logical random read shares budgets across metadata, token and CDN layers.
/// Six is a ceiling, not a retry target: at most two metadata attempts per dlink
/// generation and two Range attempts. Credential exchange consumes it as well.
class BaiduReadBudget {
  static final Object _key = Object();
  static BaiduReadBudget? get current => Zone.current[_key] as BaiduReadBudget?;
  static Future<T> run<T>(Future<T> Function() operation) => current != null
      ? operation()
      : runZoned(operation, zoneValues: {_key: BaiduReadBudget()});
  int _requests = 6, _refreshes = 1, _links = 1;
  void request() {
    if (_requests-- <= 0) _exhausted();
  }

  void refresh() {
    if (_refreshes-- <= 0) _exhausted();
    request();
  }

  void link() {
    if (_links-- <= 0) _exhausted();
  }

  Never _exhausted() => throw const SourceException(
    kind: SourceErrorKind.unavailable,
    message: 'Remote read retry budget exhausted',
    retryable: false,
  );
}
