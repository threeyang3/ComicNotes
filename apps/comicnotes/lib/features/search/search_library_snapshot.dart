import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart' show listEquals;

import '../discovery/discovery_store.dart';
import '../notes/note_workspace_sources.dart' show annotationVisibilityFor;
import '../privacy/privacy_space_controller.dart';
import 'library_search.dart';

/// Belongs to one search page. Read metadata only for book queries and use
/// the same committed, visible document set for tags, notes and content.
class SearchLibrarySnapshot {
  SearchLibrarySnapshot({
    required this.catalog,
    required this.store,
    required this.privacy,
    required this.metadata,
    required this.onChanged,
  }) {
    final library = catalog;
    if (library is SqliteLibraryCatalog) {
      _catalogObserver = library.observeBrowseChanges(_changed);
    }
    if (metadata case final source?) {
      _tagsObserver = _catalogObserver?.observesDatabase(source.db) == true
          ? _catalogObserver
          : LibraryBrowseObserver(source.db, _changed);
    }
  }

  final LibraryCatalog catalog;
  final AnnotationStore store;
  final PrivacySpaceController? privacy;
  final DiscoveryStore? metadata;
  final void Function() onChanged;
  LibraryBrowseObserver? _catalogObserver, _tagsObserver;
  int? _revision, _tagsRevision;
  List<LibraryEntry>? _memoryEntries;
  bool _waiting = false, _watchTags = false;

  Map<DocumentId, LibraryEntry> entries = const {};
  AnnotationVisibility visibility = const AnnotationVisibility(hideAll: true);
  LibrarySearch search = LibrarySearch(const {});

  void _changed() {
    if (_waiting ||
        (_revision != null && _revision != _catalogObserver?.entriesRevision) ||
        (_watchTags && _tagsRevision != _tagsObserver?.metadataRevision)) {
      onChanged();
    }
  }

  void clear() {
    _waiting = _watchTags = false;
    _revision = _tagsRevision = null;
    _memoryEntries = null;
    entries = const {};
    visibility = const AnnotationVisibility(hideAll: true);
    search = LibrarySearch(entries);
  }

  void refresh({required bool withTags}) {
    _watchTags = withTags;
    final observer = _catalogObserver;
    final tags = _tagsObserver;
    final blocked = observer?.transactionActive == true;
    final tagsBlocked = withTags && tags?.transactionActive == true;
    _waiting = blocked || tagsBlocked;
    if (_waiting) {
      // A catalog transaction may change visibility, so never mix an older
      // list with tentative tag data, including across split connections.
      if (blocked) observer!.requestNotificationAfterTransaction();
      if (tagsBlocked && !identical(observer, tags)) {
        tags!.requestNotificationAfterTransaction();
      }
      return;
    }

    if (observer == null || _revision != observer.entriesRevision) {
      final next = catalog.browseEntries;
      final nextVisibility = annotationVisibilityFor(
        privacy,
        catalog,
        store,
        entries: next,
      );
      if (observer != null || !listEquals(next, _memoryEntries)) {
        entries = {
          for (final entry in next)
            if (privacy?.isPrivate(entry.series.id) != true)
              entry.document.id: entry,
        };
        _revision = observer?.entriesRevision;
        _memoryEntries = observer == null ? next : null;
        _tagsRevision = null;
        search = LibrarySearch(entries);
      }
      visibility = nextVisibility;
    }
    if (withTags && tags != null && _tagsRevision != tags.metadataRevision) {
      final projected = metadata!.tagsForSeries(
        entries.values.map((entry) => entry.series.id.value),
      );
      search = LibrarySearch(entries, tagsBySeries: projected);
      _tagsRevision = tags.metadataRevision;
    }
  }

  void dispose() {
    if (!identical(_catalogObserver, _tagsObserver)) _tagsObserver?.dispose();
    _catalogObserver?.dispose();
  }
}
