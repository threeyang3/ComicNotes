import 'package:comicnotes_core/comicnotes_core.dart';
import 'library_entry.dart';

abstract interface class LibraryCatalog {
  List<LibraryEntry> get entries;
  void add(LibraryEntry entry);
  void updateProgress(ReadingProgress progress);
}

class MemoryLibraryCatalog implements LibraryCatalog {
  MemoryLibraryCatalog([Iterable<LibraryEntry> seed = const []])
    : _entries = [...seed];

  final List<LibraryEntry> _entries;

  @override
  List<LibraryEntry> get entries => List.unmodifiable(_entries);

  @override
  void add(LibraryEntry entry) {
    _entries.removeWhere(
      (current) => current.publication.id == entry.publication.id,
    );
    _entries.add(entry);
  }

  @override
  void updateProgress(ReadingProgress progress) {
    final index = _entries.indexWhere(
      (entry) => entry.publication.id == progress.publicationId,
    );
    if (index < 0) return;
    final entry = _entries[index];
    _entries[index] = LibraryEntry(
      series: entry.series,
      publication: entry.publication,
      progress: progress,
    );
  }
}
