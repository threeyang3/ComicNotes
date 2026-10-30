import 'package:comicnotes_core/comicnotes_core.dart';

class LibraryEntry {
  const LibraryEntry({
    required this.series,
    required this.publication,
    this.progress,
  });

  final Series series;
  final Publication publication;
  final ReadingProgress? progress;

  double get progressFraction =>
      progress?.fractionOf(publication.pageCount) ?? 0;
}
