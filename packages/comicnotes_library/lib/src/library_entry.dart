import 'package:comicnotes_core/comicnotes_core.dart';

class LibraryEntry {
  const LibraryEntry({
    required this.series,
    required this.publication,
    required this.document,
    this.progress,
    this.replica,
  });

  final Series series;
  final Publication publication;
  final Document document;
  final DocumentReplica? replica;
  final DocumentProgress? progress;

  double get progressFraction => progress?.fractionOf(document.pageCount) ?? 0;
}
