import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/widgets.dart';

import '../reader/reader_preferences_store.dart';
import 'folder_settings.dart';

/// One local preference store is shared by import, source browsing and covers.
/// Directory changes repaint visible covers without decoding source pages again.
class FolderSettingsScope extends InheritedNotifier<ReaderPreferencesStore> {
  FolderSettingsScope({
    super.key,
    required ReaderPreferencesStore store,
    this.catalog,
    required super.child,
  }) : super(notifier: store);

  final LibraryCatalog? catalog;
  final _legacyLocations = <String, FolderLocation?>{};
  ReaderPreferencesStore get store => notifier!;

  static FolderSettingsScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FolderSettingsScope>();

  FolderCoverPolicy coverFor(DocumentId document) {
    if (!store.hasFolderSettings) return FolderCoverPolicy.original;
    var location = store.folderForDocument(document.value);
    if (location == null && catalog != null) {
      if (!_legacyLocations.containsKey(document.value)) {
        final entry = catalog!.browseDocument(document);
        _legacyLocations[document.value] = entry == null
            ? null
            : store.folderForEntry(entry);
        if (_legacyLocations.length > 512) {
          _legacyLocations.remove(_legacyLocations.keys.first);
        }
      }
      location = _legacyLocations[document.value];
    }
    return store.inheritedFolderSettings(location).cover ??
        FolderCoverPolicy.original;
  }
}
