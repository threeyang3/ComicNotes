import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// The catalog currently stores a credit line, not person identities. Keep
/// combined credits intact: commas, slashes and role labels can be meaningful.
final _authorWhitespace = RegExp(r'\s+');

String libraryAuthorKey(String? author) =>
    (author ?? '').trim().replaceAll(_authorWhitespace, ' ').toLowerCase();

class LibraryAuthorFilter {
  const LibraryAuthorFilter.all() : keys = const {};

  LibraryAuthorFilter(Iterable<String> authors)
    : keys = Set.unmodifiable(authors.map(libraryAuthorKey));

  /// An empty selection means all authors. The empty-string key explicitly
  /// selects series whose author has not been filled in.
  final Set<String> keys;
  bool get isAll => keys.isEmpty;

  bool includes(Series series) =>
      isAll || keys.contains(libraryAuthorKey(series.author));
}

class LibraryAuthorOption {
  const LibraryAuthorOption({
    required this.key,
    required this.label,
    required this.seriesCount,
  });

  final String key, label;
  final int seriesCount;
}

/// Count series once, even when several volumes or editions share the credit.
List<LibraryAuthorOption> libraryAuthorOptions(Iterable<Series> series) {
  final seen = <SeriesId>{};
  final labels = <String, String>{};
  final counts = <String, int>{};
  for (final item in series) {
    if (!seen.add(item.id)) continue;
    final key = libraryAuthorKey(item.author);
    labels.putIfAbsent(
      key,
      () => key.isEmpty
          ? tr('未填写作者')
          : item.author!.trim().replaceAll(_authorWhitespace, ' '),
    );
    counts.update(key, (value) => value + 1, ifAbsent: () => 1);
  }
  return [
    for (final entry in counts.entries)
      LibraryAuthorOption(
        key: entry.key,
        label: labels[entry.key]!,
        seriesCount: entry.value,
      ),
  ]..sort((a, b) {
    if (a.key.isEmpty != b.key.isEmpty) return a.key.isEmpty ? 1 : -1;
    return a.key.compareTo(b.key);
  });
}
