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
  });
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

  void _load() => _image = widget.cache?.load(widget.document);
  @override
  void didUpdateWidget(ComicCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.cache != widget.cache ||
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
    return FutureBuilder<File?>(
      future: _image,
      builder: (context, snapshot) {
        final file = snapshot.data;
        if (file == null) return placeholder;
        return Image.file(
          file,
          fit: BoxFit.contain,
          alignment: Alignment.bottomCenter,
          semanticLabel: '${widget.title}封面',
          errorBuilder: (context, error, stack) => placeholder,
        );
      },
    );
  }
}
