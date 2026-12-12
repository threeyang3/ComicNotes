/// The reader only knows about catalogs, chapter lists and page requests.
/// Implementations own their network clients for the lifetime of one route.
abstract interface class WebSourceSession {
  Map get metadata;
  Future<Object?> call(String method, [List args = const []]);
  void close();
}
