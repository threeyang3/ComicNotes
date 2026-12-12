import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

/// Lazily observes a shelf while it is visible. A transaction may only
/// display the preceding committed rows, never intermediate state.
final class ShelfBrowseSnapshot {
  ShelfBrowseSnapshot(this._catalog, {required this.onChanged});

  final LibraryCatalog _catalog;
  final void Function() onChanged;
  LibraryBrowseObserver? _observer;
  List<LibraryEntry> _rows = const [];
  int? _revision;

  // Only the raw, committed projection is reusable. Apply current privacy,
  // shelf membership and filters again before sorting a fresh list.
  List<LibraryEntry> read() {
    final catalog = _catalog;
    if (catalog is! SqliteLibraryCatalog) return catalog.browseEntries;
    final observer = _observer ??= catalog.observeBrowseChanges(() {
      if (_revision != _observer?.entriesRevision) onChanged();
    });
    if (observer.transactionActive) {
      observer.requestNotificationAfterTransaction();
    } else if (_revision != observer.entriesRevision) {
      _rows = catalog.browseEntries;
      _revision = observer.entriesRevision;
    }
    return _rows;
  }

  void clear() {
    _observer?.dispose();
    _observer = null;
    _rows = const [];
    _revision = null;
  }
}
