import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';

/// The reader persists boxes in unrotated image coordinates. Vision reports
/// boxes in the displayed, rotated full page, even when it recognizes a crop.
NormalizedRect rotateTranslationRegion(NormalizedRect box, int quarterTurns) {
  return switch (quarterTurns % 4) {
    0 => box,
    1 => NormalizedRect(1 - box.bottom, box.left, 1 - box.top, box.right),
    2 => NormalizedRect(
      1 - box.right,
      1 - box.bottom,
      1 - box.left,
      1 - box.top,
    ),
    _ => NormalizedRect(box.top, 1 - box.right, box.bottom, 1 - box.left),
  };
}

List<double> translationVisionRegion(NormalizedRect source, int quarterTurns) {
  final displayed = rotateTranslationRegion(source, quarterTurns);
  return [
    displayed.left,
    displayed.top,
    displayed.right - displayed.left,
    displayed.bottom - displayed.top,
  ];
}

/// Basic spatial order only: right-hand columns first, top to bottom within a
/// column. This does not claim to detect speech bubbles or manga panel order.
List<TranslationBlock> translationBlocksFromOcr(OcrResult result) {
  final lines = result.lines
      .where((line) => line.text.trim().isNotEmpty)
      .toList();
  lines.sort((a, b) {
    final byRight = (b.box[0] + b.box[2]).compareTo(a.box[0] + a.box[2]);
    return byRight != 0 ? byRight : a.box[1].compareTo(b.box[1]);
  });
  final columns = <List<OcrLine>>[];
  for (final line in lines) {
    List<OcrLine>? column;
    for (final candidate in columns) {
      final first = candidate.first.box;
      final center = line.box[0] + line.box[2] / 2;
      final firstCenter = first[0] + first[2] / 2;
      final maxWidth = line.box[2] > first[2] ? line.box[2] : first[2];
      final tolerance = maxWidth * 0.5;
      if ((center - firstCenter).abs() <= tolerance) {
        column = candidate;
        break;
      }
    }
    if (column == null) {
      column = <OcrLine>[];
      columns.add(column);
    }
    column.add(line);
  }
  final blocks = <TranslationBlock>[];
  final ids = <String>{};
  var totalCharacters = 0;
  for (final column in columns) {
    column.sort((a, b) => a.box[1].compareTo(b.box[1]));
    for (final line in column) {
      final box = line.box;
      if (box.length < 4 || box.any((value) => !value.isFinite)) continue;
      final left = box[0].clamp(0.0, 1.0);
      final top = box[1].clamp(0.0, 1.0);
      final right = (box[0] + box[2]).clamp(0.0, 1.0);
      final bottom = (box[1] + box[3]).clamp(0.0, 1.0);
      if (right - left < 1e-6 || bottom - top < 1e-6) continue;
      final source = rotateTranslationRegion(
        NormalizedRect(left, top, right, bottom),
        (4 - result.quarterTurns) % 4,
      );
      final id = translationBlockId(source);
      // Vision occasionally repeats the same observation; one source rectangle
      // must have one editable entry, never two colliding correction records.
      if (!ids.add(id)) continue;
      final text = line.text.trim();
      if (blocks.length >= 256 ||
          text.length > 8000 ||
          totalCharacters + text.length > 64000) {
        throw TranslationFailure('ocr_too_large', tr('这一页的识别文字较多，请缩小框选区域后翻译。'));
      }
      blocks.add(
        TranslationBlock(
          id: id,
          text: text,
          region: source,
          confidence: line.confidence,
        ),
      );
      totalCharacters += text.length;
    }
  }
  return blocks;
}
