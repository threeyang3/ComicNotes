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
    this.seriesCover,
  });
  final Uri? seriesCover;
  final Document document;
  final String title;
  final CoverCache? cache;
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
        : widget.cache?.load(widget.document);
  }

  @override
  void didUpdateWidget(ComicCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.seriesCover != widget.seriesCover ||
        oldWidget.cache != widget.cache ||
        oldWidget.document.id != widget.document.id ||
        oldWidget.document.fingerprint != widget.document.fingerprint) {
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final placeholder = CNPosterPlaceholder(
      title: widget.title,
      seed: widget.document.id.value,
      showTitle: false,
    );
    Widget image(
      File file, {
      required BoxFit fit,
      Alignment alignment = Alignment.center,
      String? semanticLabel,
    }) => LayoutBuilder(
      builder: (context, constraints) => Image.file(
        file,
        fit: fit,
        alignment: alignment,
        semanticLabel: semanticLabel,
        cacheWidth:
            (constraints.maxWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil(),
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
    if (widget.seriesCover?.scheme == 'file' &&
        File.fromUri(widget.seriesCover!).existsSync()) {
      return image(File.fromUri(widget.seriesCover!), fit: BoxFit.cover);
    }
    if (widget.document.needsPreparation) {
      return Stack(
        fit: StackFit.expand,
        children: [
          placeholder,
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
