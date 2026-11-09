import 'dart:io';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'cover_cache.dart';
import 'landscape_cover_matte.dart';

class ComicCover extends StatefulWidget {
  const ComicCover({
    super.key,
    required this.document,
    required this.title,
    this.cache,
    this.cachedOnly = false,
    this.priority = CoverPriority.normal,
    this.seriesCover,
    this.adaptiveHeight = false,
    this.centerInFrame = false,
    this.centerLandscapeInFrame = false,
  });
  final Uri? seriesCover;
  final Document document;
  final String title;
  final CoverCache? cache;
  final bool cachedOnly;
  final CoverPriority priority;
  final bool adaptiveHeight;
  final bool centerInFrame;
  final bool centerLandscapeInFrame;
  @override
  State<ComicCover> createState() => _ComicCoverState();
}

class _ComicCoverState extends State<ComicCover> {
  Future<File?>? _image;
  CoverRequest? _request;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final previous = _request;
    final cover = widget.seriesCover;
    _request = cover?.scheme == 'file' && File.fromUri(cover!).existsSync()
        ? null
        : widget.cache?.request(
            widget.document,
            cachedOnly: widget.cachedOnly,
            priority: widget.priority,
          );
    _image = _request?.future;
    // Register the new interest first: changing only priority must not cancel
    // the same in-flight cover that the replacement widget still needs.
    previous?.dispose();
  }

  @override
  void dispose() {
    _request?.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(ComicCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seriesCover != widget.seriesCover ||
        oldWidget.cache != widget.cache ||
        oldWidget.cachedOnly != widget.cachedOnly ||
        oldWidget.priority != widget.priority ||
        oldWidget.document.id != widget.document.id ||
        oldWidget.document.needsPreparation !=
            widget.document.needsPreparation ||
        oldWidget.document.preparationError !=
            widget.document.preparationError ||
        oldWidget.document.fingerprint != widget.document.fingerprint) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final poster = CNPosterPlaceholder(
      title: widget.title,
      seed: widget.document.id.value,
      showTitle: false,
    );
    Widget withPosterRatio(Widget child) => widget.adaptiveHeight
        ? AspectRatio(aspectRatio: CNLayout.posterAspectRatio, child: child)
        : child;
    final placeholder = withPosterRatio(poster);
    Widget image(
      File file, {
      required BoxFit fit,
      Alignment alignment = Alignment.center,
      String? semanticLabel,
    }) => LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : null;
        final adaptive = widget.adaptiveHeight && width != null;
        final cacheWidth = width == null
            ? null
            : (width * MediaQuery.devicePixelRatioOf(context)).ceil();
        if (widget.centerLandscapeInFrame &&
            !adaptive &&
            !widget.centerInFrame) {
          final sourceImage = FileImage(file);
          return _LandscapeAwareArtwork(
            sourceImage: sourceImage,
            image: ResizeImage.resizeIfNeeded(cacheWidth, null, sourceImage),
            fit: fit,
            alignment: alignment,
            semanticLabel: semanticLabel,
            placeholder: placeholder,
          );
        }
        final artwork = Image.file(
          file,
          width: adaptive ? width : null,
          fit: adaptive || widget.centerInFrame ? BoxFit.contain : fit,
          alignment: adaptive
              ? Alignment.topCenter
              : widget.centerInFrame
              ? Alignment.center
              : alignment,
          semanticLabel: semanticLabel,
          cacheWidth: cacheWidth,
          frameBuilder: adaptive
              ? (_, child, frame, _) => frame == null ? placeholder : child
              : null,
          errorBuilder: (_, _, _) => placeholder,
        );
        if (adaptive) {
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: width / CNLayout.posterAspectRatio,
            ),
            child: artwork,
          );
        }
        if (widget.centerInFrame) {
          return ColoredBox(
            color: CNPalette.of(context).sidebar,
            child: artwork,
          );
        }
        return artwork;
      },
    );
    if (widget.seriesCover?.scheme == 'file' &&
        File.fromUri(widget.seriesCover!).existsSync()) {
      // Preserve the entire chosen artwork, including square/free crops, when
      // displaying it in a portrait poster slot.
      return image(File.fromUri(widget.seriesCover!), fit: BoxFit.contain);
    }
    final waiting = widget.document.needsPreparation
        ? withPosterRatio(
            Stack(
              fit: StackFit.expand,
              children: [
                poster,
                Align(
                  alignment: Alignment.bottomCenter,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    color: Colors.black.withValues(alpha: .55),
                    child: Text(
                      widget.document.preparationError == null
                          ? '正在准备'
                          : '解析失败 · 点击重试',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              ],
            ),
          )
        : placeholder;
    return FutureBuilder<File?>(
      // A new request must not display the previous document's snapshot.
      key: ObjectKey(_image),
      future: _image,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) return waiting;
        return image(
          file,
          fit: BoxFit.contain,
          alignment: Alignment.bottomCenter,
          semanticLabel: '${widget.title}封面',
        );
      },
    );
  }
}

class _LandscapeAwareArtwork extends StatefulWidget {
  const _LandscapeAwareArtwork({
    required this.sourceImage,
    required this.image,
    required this.fit,
    required this.alignment,
    required this.semanticLabel,
    required this.placeholder,
  });

  final FileImage sourceImage;
  final ImageProvider image;
  final BoxFit fit;
  final Alignment alignment;
  final String? semanticLabel;
  final Widget placeholder;

  @override
  State<_LandscapeAwareArtwork> createState() => _LandscapeAwareArtworkState();
}

class _LandscapeAwareArtworkState extends State<_LandscapeAwareArtwork> {
  ImageStream? _stream;
  double? _aspectRatio;
  FileImage? _sampleSource;
  CoverEdgeColors? _edgeColors;
  late final ImageStreamListener _listener = ImageStreamListener(
    (frame, synchronous) {
      _stream?.removeListener(_listener);
      try {
        final image = frame.image;
        final aspect = image.width / image.height;
        if (aspect != _aspectRatio) {
          if (synchronous) {
            _aspectRatio = aspect;
          } else {
            setState(() => _aspectRatio = aspect);
          }
        }
        final source = widget.sourceImage;
        if (aspect > 1 && _sampleSource != source) {
          _sampleSource = source;
          LandscapeCoverMatte.sample(source, image).then((colors) {
            if (mounted && _sampleSource == source && colors != null) {
              setState(() => _edgeColors = colors);
            }
          });
        }
      } finally {
        frame.dispose();
      }
    },
    // Image below renders the placeholder for the same provider error.
    onError: (_, _) => _stream?.removeListener(_listener),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(_LandscapeAwareArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sourceImage != widget.sourceImage) {
      _aspectRatio = null;
      _sampleSource = null;
      _edgeColors = null;
    }
    if (oldWidget.image != widget.image) _resolveImage();
  }

  void _resolveImage() {
    // Share the resized image with Image instead of decoding the file again.
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _stream = stream;
    stream.addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final aspect = _aspectRatio;
    final landscape = aspect != null && aspect > 1;
    final palette = CNPalette.of(context);
    final base = Color.lerp(
      Theme.of(context).scaffoldBackgroundColor,
      palette.sidebar,
      .65,
    )!;
    final colors = _edgeColors;
    return ColoredBox(
      color: landscape ? base : Colors.transparent,
      child: CustomPaint(
        painter: landscape && colors != null
            ? LandscapeCoverMatte(colors, aspect, base, palette.dark)
            : null,
        child: Image(
          image: widget.image,
          fit: landscape ? BoxFit.contain : widget.fit,
          alignment: landscape ? Alignment.center : widget.alignment,
          semanticLabel: widget.semanticLabel,
          frameBuilder: (_, child, frame, _) =>
              frame == null ? widget.placeholder : child,
          errorBuilder: (_, _, _) => widget.placeholder,
        ),
      ),
    );
  }
}
