import 'ids.dart';

class ReadingProgress {
  const ReadingProgress({
    required this.publicationId,
    required this.pageIndex,
    required this.updatedAt,
  }) : assert(pageIndex >= 0, 'Page index cannot be negative');

  final EntityId publicationId;
  final int pageIndex;
  final DateTime updatedAt;

  double fractionOf(int pageCount) {
    if (pageCount <= 0) return 0;
    return ((pageIndex + 1) / pageCount).clamp(0.0, 1.0);
  }
}
