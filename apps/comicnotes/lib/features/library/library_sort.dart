import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

enum LibrarySort {
  recentRead,
  recentAdded,
  title;

  int compareEntries(LibraryEntry a, LibraryEntry b) {
    int order;
    switch (this) {
      case title:
        order = japaneseSearchKey(
          a.series.title,
        ).compareTo(japaneseSearchKey(b.series.title));
        if (order == 0) {
          order = a.publication.sortOrder.compareTo(b.publication.sortOrder);
        }
        if (order == 0) {
          order = a.publication.title.compareTo(b.publication.title);
        }
      case recentRead:
        order =
            _compareReading(a.progress?.updatedAt, b.progress?.updatedAt) ??
            b.document.createdAt.compareTo(a.document.createdAt);
      case recentAdded:
        order = b.document.createdAt.compareTo(a.document.createdAt);
    }
    return order != 0
        ? order
        : a.document.id.value.compareTo(b.document.id.value);
  }

  /// Sort a fresh list of summaries. Compute each work's key only once for
  /// this sort. In particular, two works with reading progress never require
  /// a scan of their volumes just to break a tie.
  List<SeriesSummary> sortSeries(List<SeriesSummary> series) {
    if (series.length < 2) return series;
    final titles = <SeriesSummary, String>{};
    final dates = <SeriesSummary, DateTime>{};
    String name(SeriesSummary s) =>
        titles[s] ??= japaneseSearchKey(s.series.title);
    DateTime added(SeriesSummary s) => dates[s] ??= s.documents
        .map((entry) => entry.document.createdAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);

    return series..sort((a, b) {
      final order = switch (this) {
        title => name(a).compareTo(name(b)),
        recentAdded => added(b).compareTo(added(a)),
        recentRead =>
          _compareReading(
                a.lastRead?.progress?.updatedAt,
                b.lastRead?.progress?.updatedAt,
              ) ??
              added(b).compareTo(added(a)),
      };
      return order != 0
          ? order
          : a.series.id.value.compareTo(b.series.id.value);
    });
  }
}

// Only two unread items fall back to their newest files. Equal reading dates
// still use the stable ID tie-breaker, independent of new editions.
int? _compareReading(DateTime? a, DateTime? b) => switch ((a, b)) {
  (null, null) => null,
  (null, _) => 1,
  (_, null) => -1,
  (final left?, final right?) => right.compareTo(left),
};
