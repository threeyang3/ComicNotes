// l10n-ignore-file
import 'package:comicnotes_documents/comicnotes_documents.dart';

import 'import_title.dart';

/// Bibliographic hints for an already identified reflowable EPUB. This does not
/// change filename parsing for comics or overwrite explicit source metadata.
ImportTitle? epubMetadataImportTitle(
  ComicInfo? info, {
  required ImportTitle fallback,
  bool Function(String)? isKnownSeries,
}) {
  final title = info?.title?.trim();
  if (title == null || title.isEmpty || title.toUpperCase() == 'EPUB') {
    return null;
  }
  final sourceSeries = info?.series?.trim();
  final explicitSeries = sourceSeries?.isNotEmpty == true ? sourceSeries : null;
  final sourceNumber = int.tryParse(info?.number?.trim() ?? '');
  final explicitNumber = sourceNumber != null && sourceNumber >= 0
      ? sourceNumber
      : null;
  final normalized = title.replaceFirst(_electronicBonusSuffix, '').trim();
  final parsed = ImportTitle.parse(normalized, isKnownSeries: isKnownSeries);
  String series = parsed.series;
  String? extraTitle;
  int? number;
  if (_inferredNumber(parsed.number) &&
      (explicitSeries != null || parsed.series != normalized)) {
    number = parsed.number;
  } else if (parsed.number != null) {
    // A bare "第十卷" has no work name, and an out-of-range suffix is not a
    // volume hint. Keep an ordinary filename hint when no metadata series exists.
    if (parsed.series == normalized && explicitSeries == null) return null;
    series = normalized;
  } else {
    final separated = _separatedNumber.firstMatch(parsed.series);
    final suffix = separated ?? _joinedNumber.firstMatch(parsed.series);
    if (suffix != null) {
      final candidate = suffix.group(1)!.trim();
      final digits = suffix.group(2)!;
      final value = _readDigits(digits);
      final known = isKnownSeries?.call(candidate) == true;
      final supported =
          separated != null ||
          (explicitSeries != null && _sameSeries(explicitSeries, candidate)) ||
          (isKnownSeries?.call(parsed.series) != true &&
              (known ||
                  (fallback.number == value &&
                      _sameSeries(fallback.series, candidate))));
      if (_inferredNumber(value) &&
          (!_numericTitle.hasMatch(candidate) || known) &&
          supported) {
        series = candidate;
        number = value;
      }
    }
    final extra = _extraSuffix.firstMatch(parsed.series);
    if (number == null &&
        explicitNumber == null &&
        extra != null &&
        isKnownSeries?.call(parsed.series) != true &&
        (isKnownSeries?.call(extra.group(1)!) == true ||
            (explicitSeries != null &&
                _sameSeries(explicitSeries, extra.group(1)!)))) {
      series = extra.group(1)!;
      extraTitle = extra.group(2)!;
    }
  }
  // A clean OPF title can omit a volume that the matching filename explicitly
  // identifies. Do not borrow a number from an unrelated filename or from 1984.
  if (number == null &&
      extraTitle == null &&
      !_numericTitle.hasMatch(series) &&
      _sameSeries(series, fallback.series) &&
      _inferredNumber(fallback.number)) {
    number = fallback.number;
  }
  series = explicitSeries ?? series;
  number = explicitNumber ?? number;
  return ImportTitle(
    series,
    number == null
        ? extraTitle ??
              (parsed.number == null ? parsed.publication : normalized)
        : ImportTitle.volumeLabel(number),
    number,
    parsed.edition ?? fallback.edition,
  );
}

// Match an observed script variant without changing the displayed series name.
// The importer additionally requires a unique text series and a matching author.
String epubSeriesMatchKey(String value) =>
    value.trim().toLowerCase().replaceAll('義', '义');

bool _sameSeries(String left, String right) =>
    epubSeriesMatchKey(left) == epubSeriesMatchKey(right);

int? _readDigits(String value) => int.tryParse(
  value.replaceAllMapped(
    _fullWidthDigits,
    (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xfee0),
  ),
);

bool _inferredNumber(int? number) =>
    number != null && number >= 1 && number <= 999;

final _separatedNumber = RegExp(r'^(.+?)[\s\u3000]+([0-9０-９]{1,3})$');
final _joinedNumber = RegExp(r'^(.*[^0-9０-９\s])([0-9０-９]{1,3})$');
final _extraSuffix = RegExp(r'^(.+?)[\s\u3000]+(短篇|番外(?:篇)?|外[传傳])$');
final _fullWidthDigits = RegExp('[０-９]');
final _numericTitle = RegExp(r'^[0-9０-９\s\u3000]+$');
final _electronicBonusSuffix = RegExp(
  r'\s*[【\[（(]\s*(?:電子特典(?:付き|付)?|电子特典)\s*[】\]）)]\s*$',
);
