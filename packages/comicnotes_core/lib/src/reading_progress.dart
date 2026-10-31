import 'ids.dart';

class DocumentProgress {
  const DocumentProgress({
    required this.documentId,
    required this.pageIndex,
    this.pageId,
    required this.updatedAt,
    this.completed = false,
  }) : assert(pageIndex >= 0, 'Page index cannot be negative');
  final DocumentId documentId;
  final PageId? pageId;
  final int pageIndex;
  final DateTime updatedAt;
  final bool completed;

  double fractionOf(int pageCount) =>
      pageCount <= 0 ? 0 : ((pageIndex + 1) / pageCount).clamp(0.0, 1.0);
}
