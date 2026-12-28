import 'dart:io';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'cover_cache.dart';
import 'cover_image.dart';
import 'landscape_cover_matte.dart';
import 'folder_cover_artwork.dart';
import '../folders/folder_settings.dart';
import '../folders/folder_settings_scope.dart';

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
    this.applyFolderCover = true,
    this.showPlaceholder = true,
    this.fit = BoxFit.contain,
    this.alignment,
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
  final bool applyFolderCover;

  /// Decorative uses can stay transparent until real artwork is available.
  /// The normal cover keeps its placeholder and preparation/error labels.
  final bool showPlaceholder;

  /// Visual placement only; source loading and bounded decoding are unchanged.
  final BoxFit fit;
  final Alignment? alignment;
  @override
  State<ComicCover> createState() => _ComicCoverState();
}

class _ComicCoverState extends State<ComicCover> {
  Future<({File file, bool preferred})?>? _image;
  CoverRequest? _request;
  int _generation = 0;
  int? _failedPreferred;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final generation = ++_generation;
    final previous = _request;
    final cover = widget.seriesCover;
    _request = null;
    _image = cover?.scheme == 'file'
        ? _loadPreferred(cover!, generation)
        : _loadSource();
    // Register the new interest first: changing only priority must not cancel
    // the same in-flight cover that the replacement widget still needs.
    previous?.dispose();
  }

  Future<({File file, bool preferred})?> _loadPreferred(
    Uri uri,
    int generation,
  ) async {
    File? preferred;
    try {
      final file = File.fromUri(uri);
      if (await file.exists()) preferred = file;
    } on UnsupportedError {
      // A saved URI may not represent a local path on this platform.
    } on ArgumentError {
      // A saved path can be invalid on this platform.
    } on FileSystemException {
      // A missing or unavailable cover falls back to the book thumbnail.
    }
    if (!mounted || generation != _generation) return null;
    if (preferred != null) return (file: preferred, preferred: true);
    return _loadSource();
  }

  Future<({File file, bool preferred})?>? _loadSource() {
    final previous = _request;
    _request = widget.cache?.request(
      widget.document,
      cachedOnly: widget.cachedOnly,
      priority: widget.priority,
    );
    previous?.dispose();
    return _request?.future.then(
      (file) => file == null ? null : (file: file, preferred: false),
    );
  }

  void _preferredFailed(int generation) {
    if (_failedPreferred == generation) return;
    _failedPreferred = generation;
    // The file may disappear after the async existence check or fail decoding.
    // Retry the book thumbnail once, outside the image's build callback.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _generation) {
        setState(() {
          _image = _loadSource();
        });
      }
    });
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
    final folderCover = widget.applyFolderCover && widget.seriesCover == null
        ? FolderSettingsScope.maybeOf(context)?.coverFor(widget.document.id) ??
              FolderCoverPolicy.original
        : FolderCoverPolicy.original;
    final poster = widget.showPlaceholder
        ? CNPosterPlaceholder(
            title: widget.title,
            seed: widget.document.id.value,
            showTitle: false,
          )
        : const SizedBox.expand();
    Widget withPosterRatio(Widget child) => widget.adaptiveHeight
        ? AspectRatio(aspectRatio: CNLayout.posterAspectRatio, child: child)
        : child;
    final placeholder = withPosterRatio(poster);
    Widget image(
      File file, {
      required BoxFit fit,
      Alignment alignment = Alignment.center,
      String? semanticLabel,
      bool preferred = false,
    }) => LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : null;
        final adaptive = widget.adaptiveHeight && width != null;
        final pixelRatio = MediaQuery.devicePixelRatioOf(context);
        final cacheWidth = width == null ? null : (width * pixelRatio).ceil();
        final height = constraints.hasBoundedHeight && constraints.maxHeight > 0
            ? constraints.maxHeight
            : width == null
            ? null
            : width / CNLayout.posterAspectRatio;
        final sourceImage = FileImage(file);
        final provider = coverImageProvider(
          file,
          width: cacheWidth,
          height: height == null ? null : (height * pixelRatio).ceil(),
        );
        final generation = _generation;
        Widget onError(BuildContext _, Object _, StackTrace? _) {
          if (preferred) _preferredFailed(generation);
          return placeholder;
        }

        if (!preferred && folderCover != FolderCoverPolicy.original) {
          final artwork = FolderCoverArtwork(
            image: provider,
            policy: folderCover,
            placeholder: placeholder,
            onError: onError,
            semanticLabel: semanticLabel,
          );
          return adaptive
              ? ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: width / CNLayout.posterAspectRatio,
                  ),
                  child: artwork,
                )
              : artwork;
        }
        if (widget.centerLandscapeInFrame &&
            !adaptive &&
            !widget.centerInFrame) {
          return _LandscapeAwareArtwork(
            sourceImage: sourceImage,
            image: provider,
            fit: fit,
            alignment: alignment,
            semanticLabel: semanticLabel,
            placeholder: placeholder,
            onError: onError,
          );
        }
        final artwork = Image(
          image: provider,
          width: adaptive ? width : null,
          fit: adaptive || widget.centerInFrame ? BoxFit.contain : fit,
          alignment: adaptive
              ? Alignment.topCenter
              : widget.centerInFrame
              ? Alignment.center
              : alignment,
          semanticLabel: semanticLabel,
          frameBuilder: adaptive
              ? (_, child, frame, _) => frame == null ? placeholder : child
              : null,
          errorBuilder: onError,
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
    final waiting =
        widget.showPlaceholder &&
            widget.document.needsPreparation &&
            !widget.document.id.value.startsWith('opds-')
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
                          ? tr('正在准备')
                          : tr('解析失败 · 点击重试'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white, fontSize: 11),
                    ),
                  ),
                ),
              ],
            ),
          )
        : placeholder;
    return FutureBuilder<({File file, bool preferred})?>(
      // A new request must not display the previous document's snapshot.
      key: ObjectKey(_image),
      future: _image,
      builder: (context, snapshot) {
        final artwork = snapshot.data;
        if (artwork == null) return waiting;
        return image(
          artwork.file,
          fit: widget.fit,
          alignment:
              widget.alignment ??
              (artwork.preferred ? Alignment.center : Alignment.bottomCenter),
          semanticLabel: trf('{title}封面', {'title': widget.title}),
          preferred: artwork.preferred,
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
    required this.onError,
  });

  final FileImage sourceImage;
  final ImageProvider image;
  final BoxFit fit;
  final Alignment alignment;
  final String? semanticLabel;
  final Widget placeholder;
  final ImageErrorWidgetBuilder onError;

  @override
  State<_LandscapeAwareArtwork> createState() => _LandscapeAwareArtworkState();
}

class _LandscapeAwareArtworkState extends State<_LandscapeAwareArtwork> {
  ImageStream? _stream;
  bool _listening = false;
  double? _aspectRatio;
  FileImage? _sampleSource;
  CoverEdgeColors? _edgeColors;
  late final ImageStreamListener _listener = ImageStreamListener(
    (frame, synchronous) {
      _stopListening();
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
    onError: (_, _) => _stopListening(),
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
    _stopListening();
    _stream = stream;
    _listening = true;
    stream.addListener(_listener);
  }

  void _stopListening() {
    if (!_listening) return;
    _listening = false;
    _stream!.removeListener(_listener);
  }

  @override
  void dispose() {
    _stopListening();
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
          errorBuilder: widget.onError,
        ),
      ),
    );
  }
}
