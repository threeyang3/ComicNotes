import 'dart:typed_data';

abstract interface class ComicDocument {
  String get path;
  List<ComicPage> get pages;
  Future<Uint8List> readPage(int index);
  void close();
}

class ComicPage {
  const ComicPage({
    required this.index,
    required this.name,
    required this.size,
  });

  final int index;
  final String name;
  final int size;
}

class ComicDocumentException implements Exception {
  const ComicDocumentException(this.message);

  final String message;

  @override
  String toString() => 'ComicDocumentException: $message';
}
