import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart';

const _fast = 1024 * 1024;
const _slow = 768 * 1024;
const _economyStart = 192 * 1024;
const _economyEnd = 320 * 1024;
const _smallPage = 256 * 1024;

int? _speed(ComicDocument document) =>
    document.screenTransferBytesPerSecond ??
    switch (document) {
      final RemoteReadThroughput meter => meter.recentBytesPerSecond,
      _ => null,
    };

/// A prepared spread uses one setting for both halves. Zero is the original.
/// Use existing archive transfers only, never issue a separate speed probe.
int archiveOpeningWidth(
  ComicDocument document,
  int screenWidth, {
  int pageBytes = 0,
}) {
  final rate = _speed(document);
  final preferred = switch (rate) {
    null => screenWidth,
    >= _fast => 0,
    < _economyStart => 800,
    _ => screenWidth,
  };
  return _automaticWidth(document, pageBytes, preferred, screenWidth);
}

int _automaticWidth(
  ComicDocument document,
  int bytes,
  int preferred,
  int screenWidth,
) {
  // Small entries are commonly already web-sized. A direct range avoids a
  // render round trip and another lossy encode, even on an unmeasured link.
  if (bytes > 0 && bytes <= _smallPage) return 0;
  // A burst on the ZIP tail or a tiny rendered image does not predict the
  // time to fetch a multi-MiB scan. Require half-second end-to-end capacity.
  if (preferred == 0 && bytes >= _slow) {
    if (document case final RemoteReadThroughput meter) {
      if ((meter.recentBytesPerSecond ?? 0) < bytes * 2) return screenWidth;
    }
  }
  return preferred;
}

/// Choose only on cache misses. A connection change cannot interrupt a turn,
/// replace an already painted page or invalidate useful read-ahead.
final class ArchiveImageQuality {
  ArchiveImageQuality(this.document, this.width, {required bool automatic})
    : _automatic = automatic {
    final opening = automatic ? archiveOpeningWidth(document, width) : width;
    _original = opening == 0;
    _economy = opening == 800 && width > 800;
  }

  final ComicDocument document;
  final int width;
  bool _automatic;
  bool _original = false;
  bool _economy = false;
  int _fastReads = 0;
  bool _mixed = false;
  int get currentWidth => _original ? 0 : (_economy ? 800 : width);
  int? _lastRenditionBytes;

  int widthFor(int page) => _automatic
      ? _automaticWidth(
          document,
          document.pageAt(page).size,
          currentWidth,
          width,
        )
      : width;

  /// Only a verified rendition in this session can relax a neighboring
  /// transfer's budget. A fallback immediately returns us to original sizes.
  int? estimatedRenditionBytes(int page) {
    final recent = _lastRenditionBytes;
    if (recent == null || widthFor(page) == 0) return null;
    return math.max(_smallPage, recent * 2);
  }

  // A display cache can contain all three sizes. Avoid retaining evicted bytes and
  // never infer a page's provenance from the *current* speed or file length.
  final _widths = Expando<int>();
  int? widthOf(Uint8List bytes) => _widths[bytes];
  bool isOriginal(Uint8List bytes) => widthOf(bytes) == 0;

  void prepared(Iterable<Uint8List> pages, int? preparedWidth) {
    if (pages.isEmpty) return;
    final actual = preparedWidth ?? width;
    // A warm 800 image may have completed in the hysteresis band. Avoid
    // upgrading the very next request before the recovery threshold.
    if (_automatic && actual == 800 && width > 800) {
      _economy = true;
      _observe(_speed(document));
    }
    for (final bytes in pages) {
      _record(bytes, actual);
    }
  }

  void _record(Uint8List bytes, int selected) {
    final actual = ComicScreenRead.usedOriginalFallback(bytes) ? 0 : selected;
    _lastRenditionBytes = actual == 0 ? null : bytes.length;
    if (actual != width) _mixed = true;
    _widths[bytes] = actual;
  }

  void _observe(int? rate) {
    if (rate == null || rate < _slow) {
      _original = false;
      _fastReads = 0;
    }
    // A missing/expired observation is not evidence of a stalled connection.
    _economy =
        width > 800 &&
        rate != null &&
        rate < (_economy ? _economyEnd : _economyStart);
  }

  /// A manual choice must also apply to resident and in-flight images.
  /// Keep the cache if the transition does not change any rendition.
  bool keepForMode({required bool automatic}) {
    if (automatic == _automatic) return true;
    if (_mixed ||
        (automatic && archiveOpeningWidth(document, width) != width)) {
      return false;
    }
    _automatic = automatic;
    _original = false;
    _economy = false;
    _fastReads = 0;
    return true;
  }

  Future<Uint8List> read(
    int page, {
    int? adjacentPage,
    CancellationToken? cancellation,
  }) async {
    if (_automatic) _observe(_speed(document));
    final selected = widthFor(page);
    if (selected != width ||
        (!_automatic && document.pageAt(page).size <= _smallPage)) {
      _mixed = true;
    }
    if (adjacentPage != null &&
        (adjacentPage < 0 ||
            adjacentPage >= document.pageCount ||
            widthFor(adjacentPage) != selected)) {
      adjacentPage = null;
    }
    final bytes = await document.readForScreen(
      page,
      selected == 0 ? null : selected,
      adjacentPage: selected == 0 ? null : adjacentPage,
      cancellation: cancellation,
    );
    _record(bytes, selected);
    if (_automatic) {
      // Fall back promptly, but do not promote on a single fast response.
      final rate = _speed(document);
      _observe(rate);
      _fastReads = rate != null && rate >= _fast ? _fastReads + 1 : 0;
      if (_fastReads >= 2) _original = true;
    }
    return bytes;
  }
}
