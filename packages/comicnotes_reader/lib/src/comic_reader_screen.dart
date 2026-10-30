import 'dart:typed_data';

import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:flutter/material.dart';

import 'annotation_canvas.dart';

class ComicReaderScreen extends StatefulWidget {
  const ComicReaderScreen({
    super.key,
    required this.document,
    this.initialPage = 0,
    this.onPageChanged,
    this.annotations = const [],
    this.onRegionCreated,
  });

  final ComicDocument document;
  final int initialPage;
  final ValueChanged<int>? onPageChanged;
  final List<Annotation> annotations;
  final Future<Annotation?> Function(int pageIndex, NormalizedRect region)?
  onRegionCreated;

  @override
  State<ComicReaderScreen> createState() => _ComicReaderScreenState();
}

class _ComicReaderScreenState extends State<ComicReaderScreen> {
  late int _page = widget.initialPage.clamp(
    0,
    widget.document.pages.length - 1,
  );
  late Future<Uint8List> _pageBytes = widget.document.readPage(_page);
  late final List<Annotation> _annotations = [...widget.annotations];
  bool _annotationMode = false;

  void _setPage(int page) {
    if (page < 0 || page >= widget.document.pages.length || page == _page)
      return;
    setState(() {
      _page = page;
      _pageBytes = widget.document.readPage(page);
    });
    widget.onPageChanged?.call(page);
  }

  @override
  void dispose() {
    widget.document.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.document.pages[_page];
    final pageRegions = _annotations
        .where(
          (annotation) =>
              annotation.pageIndex == _page && annotation.region != null,
        )
        .map((annotation) => annotation.region!)
        .toList();
    return Scaffold(
      backgroundColor: const Color(0xFF101314),
      appBar: AppBar(
        backgroundColor: const Color(0xFF171A1C),
        foregroundColor: const Color(0xFFE8ECE9),
        titleSpacing: 20,
        title: SizedBox(
          width: 220,
          child: Text(
            current.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Previous page',
            onPressed: _page == 0 ? null : () => _setPage(_page - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          Center(
            child: Text(
              '${_page + 1} / ${widget.document.pages.length}',
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          IconButton(
            tooltip: 'Next page',
            onPressed: _page == widget.document.pages.length - 1
                ? null
                : () => _setPage(_page + 1),
            icon: const Icon(Icons.chevron_right),
          ),
          IconButton(
            tooltip: _annotationMode
                ? 'Close note mode'
                : 'Select a region for a note',
            onPressed: () => setState(() => _annotationMode = !_annotationMode),
            color: _annotationMode ? const Color(0xFF63B69D) : null,
            icon: const Icon(Icons.edit_note_outlined),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: FutureBuilder<Uint8List>(
        future: _pageBytes,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Text(
                'Could not load this page\n${snapshot.error}',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFFE7A094)),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return Center(
            child: InteractiveViewer(
              minScale: .6,
              maxScale: 4,
              panEnabled: !_annotationMode,
              scaleEnabled: !_annotationMode,
              child: FittedBox(
                fit: BoxFit.contain,
                child: Stack(
                  children: [
                    Image.memory(
                      snapshot.data!,
                      cacheWidth: _cacheWidth(context),
                      filterQuality: FilterQuality.medium,
                    ),
                    Positioned.fill(
                      child: AnnotationCanvas(
                        enabled: _annotationMode,
                        regions: pageRegions,
                        onRegionCreated: (region) async {
                          final annotation = await widget.onRegionCreated?.call(
                            _page,
                            region,
                          );
                          if (annotation != null && mounted) {
                            setState(() {
                              _annotations.add(annotation);
                              _annotationMode = false;
                            });
                          } else if (mounted) {
                            setState(() => _annotationMode = false);
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  static int _cacheWidth(BuildContext context) =>
      (MediaQuery.sizeOf(context).width * 2).round().clamp(1024, 4096);
}
