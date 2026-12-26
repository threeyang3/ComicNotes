import 'dart:async';

import 'package:flutter/material.dart';

import 'baozi_publisher_covers.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

int webCoverDecodeWidth(Uri cover, double width, double pixelRatio) {
  // Twi4 publishes the same landscape PNG in every view. One bounded decode
  // lets Flutter share both the in-flight download and the decoded thumbnail.
  final logicalWidth =
      cover.host == 'sai-zen-sen.jp' && cover.path.startsWith('/comics/twi4/')
      ? 144.0
      : width;
  return (((logicalWidth * pixelRatio) / 32).ceil() * 32).clamp(32, 512);
}

Widget publisherCoverImage(Uri cover, int pixels, Widget placeholder) =>
    Tooltip(
      message: tr('封面来自快看漫画'),
      child: Image.network(
        cover.toString(),
        cacheWidth: pixels,
        fit: BoxFit.cover,
        semanticLabel: tr('快看漫画封面'),
        frameBuilder: (_, child, frame, _) =>
            frame == null ? placeholder : child,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );

/// Allow a slow origin time to paint before looking up a publisher cover.
/// An origin that paints before the deadline disposes this widget and timer.
class DelayedCoverFallback extends StatefulWidget {
  const DelayedCoverFallback({
    super.key,
    required this.placeholder,
    required this.buildFallback,
  });
  final Widget placeholder;
  final Widget Function() buildFallback;

  @override
  State<DelayedCoverFallback> createState() => _DelayedCoverFallbackState();
}

class _DelayedCoverFallbackState extends State<DelayedCoverFallback> {
  late final Timer _timer;
  bool _elapsed = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(seconds: 2),
      () => setState(() => _elapsed = true),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _elapsed ? widget.buildFallback() : widget.placeholder;
}

/// Lists without publisher credits can reuse a verified cover but do not search.
class BaoziCoverFallback extends StatefulWidget {
  const BaoziCoverFallback({
    super.key,
    required this.covers,
    required this.workKey,
    required this.title,
    required this.author,
    required this.pixels,
    required this.placeholder,
    required this.failed,
  });
  final BaoziPublisherCovers covers;
  final String workKey, title, author;
  final int pixels;
  final Widget placeholder;
  final bool failed;

  @override
  State<BaoziCoverFallback> createState() => _BaoziCoverFallbackState();
}

class _BaoziCoverFallbackState extends State<BaoziCoverFallback> {
  Future<Uri?>? _result;
  Object get _identity =>
      (widget.covers, widget.workKey, widget.title, widget.author);

  @override
  void didUpdateWidget(BaoziCoverFallback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.covers != widget.covers ||
        oldWidget.workKey != widget.workKey ||
        oldWidget.title != widget.title ||
        oldWidget.author != widget.author) {
      _result = null;
    }
  }

  Widget _lookup() => FutureBuilder<Uri?>(
    key: ValueKey(_identity),
    future: _result ??= widget.covers.lookup(
      widget.workKey,
      widget.title,
      widget.author,
    ),
    builder: (_, snapshot) => snapshot.data == null
        ? widget.placeholder
        : publisherCoverImage(
            snapshot.data!,
            widget.pixels,
            widget.placeholder,
          ),
  );
  @override
  Widget build(BuildContext context) {
    final cached = widget.covers.cached(widget.workKey);
    if (cached != null) {
      return publisherCoverImage(cached, widget.pixels, widget.placeholder);
    }
    if (widget.author.isEmpty) return widget.placeholder;
    return widget.failed
        ? _lookup()
        : DelayedCoverFallback(
            key: ValueKey(_identity),
            placeholder: widget.placeholder,
            buildFallback: _lookup,
          );
  }
}
