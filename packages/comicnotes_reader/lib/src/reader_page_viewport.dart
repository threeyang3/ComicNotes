import 'dart:typed_data';

import 'package:flutter/foundation.dart' show SynchronousFuture, listEquals;
import 'package:flutter/widgets.dart';

import 'reader_page_cache.dart';

/// Geometry lookups only need mounted pages, even after thousands of turns.
/// Projected images can still be decoding without a context, so each viewport
/// owns its registrations for its lifetime, independently of image readiness.
final class ReaderViewportImages {
  final _mounted = <int, ({GlobalKey key, Object owner})>{};

  Iterable<int> get pages => _mounted.keys;
  GlobalKey? operator [](int page) => _mounted[page]?.key;

  void _attach(List<int> pages, Object owner) {
    for (final page in pages) {
      _mounted[page] = (key: GlobalKey(), owner: owner);
    }
  }

  void _detach(List<int> pages, Object owner) {
    // A replacement spread can mount before Flutter disposes the old one.
    for (final page in pages) {
      if (identical(_mounted[page]?.owner, owner)) _mounted.remove(page);
    }
  }
}

/// The mounted viewport owns its completed load independently of the LRU.
/// Rebuilding toolbars, annotations or image geometry must not start another
/// source read, especially for pages too large to fit in the encoded cache.
/// This state goes away with its lazy page item; it does not retain the book.
class ReaderPageViewport extends StatefulWidget {
  const ReaderPageViewport({
    super.key,
    required this.cache,
    required this.images,
    required this.pages,
    required this.builder,
    this.keepAlive = false,
  });

  final ReaderPageCache cache;
  final ReaderViewportImages images;
  final List<int> pages;
  final bool keepAlive;
  final Widget Function(
    BuildContext context,
    AsyncSnapshot<List<Uint8List>> snapshot,
    VoidCallback retry,
  )
  builder;

  @override
  State<ReaderPageViewport> createState() => _ReaderPageViewportState();
}

class _ReaderPageViewportState extends State<ReaderPageViewport>
    with AutomaticKeepAliveClientMixin<ReaderPageViewport> {
  List<ReaderPageRequest> _requests = [];
  late Future<List<Uint8List>> _bytes = _load();
  final _owner = Object();

  @override
  bool get wantKeepAlive => widget.keepAlive;

  @override
  void initState() {
    super.initState();
    widget.images._attach(widget.pages, _owner);
  }

  Future<List<Uint8List>> _load() {
    final previous = _requests;
    // Future.wait inserts a waiting frame even for an already decoded
    // spread. Only publish synchronously when *every* page is resident.
    final ready = widget.pages.map(widget.cache.cachedPage).nonNulls.toList();
    if (ready.length == widget.pages.length) {
      _requests = [];
      for (final request in previous) {
        request.dispose();
      }
      return SynchronousFuture(ready);
    }
    // Acquire first so an overlapping spread can adopt the same queued or
    // in-flight page before the old viewport releases its last interest.
    _requests = widget.pages.map(widget.cache.request).toList();
    for (final request in previous) {
      request.dispose();
    }
    final result = Future.wait(_requests.map((request) => request.future));
    // A retry can fail before the next frame attaches its FutureBuilder, or
    // be replaced before it is built. Keep the error observable by the view
    // while also consuming it for detached or not-yet-built attempts.
    result.ignore();
    return result;
  }

  @override
  void didUpdateWidget(covariant ReaderPageViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keepAlive != widget.keepAlive) updateKeepAlive();
    final pagesChanged = !listEquals(oldWidget.pages, widget.pages);
    if (pagesChanged || !identical(oldWidget.images, widget.images)) {
      oldWidget.images._detach(oldWidget.pages, _owner);
      widget.images._attach(widget.pages, _owner);
    }
    if (pagesChanged || !identical(oldWidget.cache, widget.cache)) {
      _bytes = _load();
    }
  }

  @override
  void dispose() {
    widget.images._detach(widget.pages, _owner);
    for (final request in _requests) {
      request.dispose();
    }
    super.dispose();
  }

  void _retry() {
    setState(() {
      _bytes = _load();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return FutureBuilder<List<Uint8List>>(
      key: ObjectKey(_bytes),
      future: _bytes,
      builder: (context, snapshot) => widget.builder(context, snapshot, _retry),
    );
  }
}
