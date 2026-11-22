import 'media_library_filter.dart';

/// Lightweight navigation state, separate from the disposable library index.
/// The library shell keeps this when search or another sidebar page is opened.
class MediaLibraryViewState {
  MediaLibraryViewState({
    this.filter = const MediaLibraryFilter(),
    this.expanded,
    this.scrollOffset = 0,
  });

  MediaLibraryFilter filter;
  bool? expanded;
  double scrollOffset;
  bool singleBooks = false;
}
