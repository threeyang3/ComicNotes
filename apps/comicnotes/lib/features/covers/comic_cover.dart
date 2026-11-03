import 'dart:io';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'cover_cache.dart';

class ComicCover extends StatefulWidget {
  const ComicCover({
    super.key,
    required this.document,
    required this.title,
    this.cache,
    this.cachedOnly = false,
    this.seriesCover,
    this.adaptiveHeight = false,
    this.centerInFrame = false,
  });
  final Uri? seriesCover;
  final Document document;
  final String title;
  final CoverCache? cache;
  final bool cachedOnly;
  final bool adaptiveHeight;
  final bool centerInFrame;
  @override
  State<ComicCover> createState() => _ComicCoverState();
}

class _ComicCoverState extends State<ComicCover> {
  Future<File?>? _image;
  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final cover = widget.seriesCover;
    _image = cover?.scheme == 'file' && File.fromUri(cover!).existsSync()
        ? null
        : widget.cache?.load(widget.document, cachedOnly: widget.cachedOnly);
  }

  @override
  void didUpdateWidget(ComicCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seriesCover != widget.seriesCover ||
        oldWidget.cache != widget.cache ||
        oldWidget.cachedOnly != widget.cachedOnly ||
        oldWidget.document.id != widget.document.id ||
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
          cacheWidth: width == null
              ? null
              : (width * MediaQuery.devicePixelRatioOf(context)).ceil(),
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
      return image(File.fromUri(widget.seriesCover!), fit: BoxFit.cover);
    }
    if (widget.document.needsPreparation) {
      return withPosterRatio(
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
      );
    }
    return FutureBuilder<File?>(
      future: _image,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) return placeholder;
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
