import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum LibraryRemarkKind { series, publication }

/// Personal organization notes, separate from reviews and page annotations.
final class LibraryRemarkTarget {
  LibraryRemarkTarget.series(SeriesId id)
    : kind = LibraryRemarkKind.series,
      id = id.value;
  LibraryRemarkTarget.publication(PublicationId id)
    : kind = LibraryRemarkKind.publication,
      id = id.value;

  final LibraryRemarkKind kind;
  final String id;

  String get label =>
      kind == LibraryRemarkKind.series ? tr('系列备注') : tr('卷册备注');

  @override
  bool operator ==(Object other) =>
      other is LibraryRemarkTarget && kind == other.kind && id == other.id;
  @override
  int get hashCode => Object.hash(kind, id);
}

abstract interface class LibraryRemarksStore {
  String remarkFor(LibraryRemarkTarget target);

  /// Empty text is an explicit clear, retained by sync as a newer revision.
  /// The optional expected value prevents an editor overwriting a remote edit.
  void saveRemark(
    LibraryRemarkTarget target,
    String text, {
    String? expectedText,
  });
}

String normalizeLibraryRemark(String text) {
  if (text.length > 10000 || text.contains('\u0000')) {
    throw FormatException(tr('备注最多 10000 字，不能包含空字符。'));
  }
  return text.trim();
}
