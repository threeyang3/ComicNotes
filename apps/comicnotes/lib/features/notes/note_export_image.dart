import 'dart:isolate';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as img;

/// These names are also stored in Manjian snapshot and backup metadata.
enum AnnotationImageQuality { original, displayCache }

typedef ResolveAnnotationImage =
    Future<ResolvedAnnotationImage> Function(Annotation annotation);

/// A saved selection or a source page from the document resolver.
class ResolvedAnnotationImage {
  final Uint8List bytes;
  final bool alreadyCropped;
  final AnnotationImageQuality quality;
  final Map<String, Object?>? provenance;
  final String? warning;

  const ResolvedAnnotationImage({
    required this.quality,
    required this.bytes,
    this.alreadyCropped = false,
    this.provenance,
    this.warning,
  });

  int? get sourcePageIndex => switch (provenance?['pageIndex']) {
    int index => index,
    _ => null,
  };
}

/// Render and hash each on-disk asset in one worker. A published work note
/// must preserve the exact bytes (and digest) of a valid saved attachment.
Future<({ResolvedAnnotationImage source, Uint8List png, String digest})>
prepareNoteAsset(
  Annotation note,
  ResolveAnnotationImage resolve,
  void Function() check, {
  bool reuseSavedPng = false,
}) async {
  final source = await resolve(note);
  check();
  final job = _PngSelection(note, source, reuseSavedPng: reuseSavedPng);
  final (:png, :digest) = await _runWorker(job.renderAsset);
  check();
  return (source: source, png: png, digest: digest);
}

// Bound allocation before decoding. Division also handles untrusted
// dimensions whose product would overflow the native integer range.
bool _fitsPage(img.DecodeInfo info) =>
    info.width > 0 &&
    info.height > 0 &&
    info.width <= 40_000_000 ~/ info.height;

/// Resolve the selection on the caller's isolate. Only pixel input and
/// coordinates cross the isolate boundary, even for a cached attachment.
Future<Uint8List> cropAnnotationImage(
  Annotation note,
  ResolvedAnnotationImage source,
) async {
  return _runWorker(_PngSelection(note, source).render);
}

Future<T> _runWorker<T>(T Function() render) async {
  try {
    return await Isolate.run(render, debugName: 'Manjian note PNG');
  } on _ImageProblem catch (problem) {
    throw FormatException(switch (problem) {
      _ImageProblem.animation => tr('暂不支持动态图页面的批注截图导出'),
      _ImageProblem.invalid => tr('图片无法解码或超过四千万像素的导出上限'),
    });
  }
}

enum _ImageProblem implements Exception { invalid, animation }

final class _PngSelection {
  _PngSelection(
    Annotation note,
    ResolvedAnnotationImage source, {
    bool reuseSavedPng = false,
  }) : input = source.bytes,
       selection = source.alreadyCropped ? null : note.region,
       preservePng = reuseSavedPng && source.alreadyCropped {
    if (input.lengthInBytes > (256 << 20)) {
      throw FormatException(tr('图片超过 256 MiB 的导出读取上限'));
    }
    if (!source.alreadyCropped && note.spread != null) {
      throw FormatException(tr('双页笔记需要完整的双页截图'));
    }
  }

  final Uint8List input;
  final NormalizedRect? selection;
  final bool preservePng;

  img.Image _readPage() {
    try {
      final codec = preservePng
          ? img.PngDecoder()
          : img.findDecoderForData(input);
      if (codec == null) throw _ImageProblem.invalid;
      final header = codec.startDecode(input);
      if (header == null || !_fitsPage(header)) throw _ImageProblem.invalid;
      if (header.numFrames > 1) throw _ImageProblem.animation;
      if (preservePng && header.numFrames != 1) throw _ImageProblem.invalid;
      // PNG data checksums are verified only when the frame is decoded.
      return codec.decodeFrame(0) ?? (throw _ImageProblem.invalid);
    } on img.ImageException {
      throw _ImageProblem.invalid;
    }
  }

  // NormalizedRect enforces 0 <= start < end <= 1. Keep every pixel the
  // selection touches, including a fraction of the last row or column.
  static (int, int) _span(int size, double start, double end) {
    final offset = (size * start).floor().clamp(0, size - 1);
    final limit = (size * end).ceil().clamp(offset + 1, size);
    return (offset, limit - offset);
  }

  Uint8List render() {
    final decoded = _readPage();
    if (preservePng) return input;
    final page = switch (decoded.exif.imageIfd.orientation) {
      null || 1 => decoded,
      _ => img.bakeOrientation(decoded),
    };
    final box = selection;
    if (box == null) return img.encodePng(page);
    final (left, width) = _span(page.width, box.left, box.right);
    final (top, height) = _span(page.height, box.top, box.bottom);
    final excerpt = img.copyCrop(
      page,
      x: left,
      y: top,
      width: width,
      height: height,
    );
    return img.encodePng(excerpt);
  }

  ({Uint8List png, String digest}) renderAsset() {
    final png = render();
    return (png: png, digest: sha256.convert(png).toString());
  }
}
