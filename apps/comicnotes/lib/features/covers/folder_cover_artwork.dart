import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../folders/folder_settings.dart';

/// Crops the already bounded thumbnail on the canvas. No source file read,
/// second decode, generated asset or off-screen saveLayer is needed.
class FolderCoverArtwork extends StatefulWidget {
  const FolderCoverArtwork({
    super.key,
    required this.image,
    required this.policy,
    required this.placeholder,
    required this.onError,
    this.semanticLabel,
  });
  final ImageProvider image;
  final FolderCoverPolicy policy;
  final Widget placeholder;
  final ImageErrorWidgetBuilder onError;
  final String? semanticLabel;

  @override
  State<FolderCoverArtwork> createState() => _FolderCoverArtworkState();
}

class _FolderCoverArtworkState extends State<FolderCoverArtwork> {
  ImageStream? _stream;
  ImageInfo? _frame;
  Object? _error;
  StackTrace? _stack;
  late final _listener = ImageStreamListener(
    (frame, synchronous) {
      final previous = _frame;
      void accept() {
        _frame = frame;
        _error = null;
      }

      if (synchronous) {
        accept();
      } else if (mounted) {
        setState(accept);
      } else {
        frame.dispose();
        return;
      }
      previous?.dispose();
    },
    onError: (Object error, StackTrace? stack) {
      if (!mounted) return;
      setState(() {
        _error = error;
        _stack = stack;
      });
    },
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(FolderCoverArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) _resolve();
  }

  void _resolve() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (_stream?.key == stream.key) return;
    _stream?.removeListener(_listener);
    _frame?.dispose();
    _frame = null;
    _error = null;
    _stream = stream;
    stream.addListener(_listener);
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _frame?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error case final error?) return widget.onError(context, error, _stack);
    final image = _frame?.image;
    if (image == null) return widget.placeholder;
    final width = image.width / 2;
    return Semantics(
      label: widget.semanticLabel,
      image: true,
      child: AspectRatio(
        aspectRatio: width / image.height,
        child: CustomPaint(painter: _HalfCoverPainter(image, widget.policy)),
      ),
    );
  }
}

class _HalfCoverPainter extends CustomPainter {
  const _HalfCoverPainter(this.image, this.policy);
  final ui.Image image;
  final FolderCoverPolicy policy;

  @override
  void paint(Canvas canvas, Size size) {
    final half = image.width / 2;
    final source = Rect.fromLTWH(
      policy == FolderCoverPolicy.rightHalf ? half : 0,
      0,
      half,
      image.height.toDouble(),
    );
    final fitted = applyBoxFit(BoxFit.contain, source.size, size);
    final target = Alignment.center.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    canvas.drawImageRect(
      image,
      source,
      target,
      Paint()..filterQuality = FilterQuality.low,
    );
  }

  @override
  bool shouldRepaint(_HalfCoverPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.policy != policy;
}
