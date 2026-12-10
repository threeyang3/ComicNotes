import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'companion_codec.dart';

/// Evidence collected from the file, never inferred from a sidecar's claims.
/// A sampled match is intentionally weaker than whole-file equality.
final class CompanionIdentity {
  CompanionIdentity({
    required this.format,
    required this.fingerprint,
    required this.pageCount,
    required this.pageMapDigest,
    this.fileSha256,
    this.pageContentDigest,
    this.fileSize,
    List<String> firstPageDigests = const [],
  }) : firstPageDigests = List.unmodifiable(firstPageDigests) {
    final sampled = fileSize != null || firstPageDigests.isNotEmpty;
    if (!const {'cbz', 'epub', 'pdf', 'mobi'}.contains(format) ||
        fingerprint.isEmpty ||
        fingerprint.length > 512 ||
        fingerprint.contains('\u0000') ||
        pageCount < 1 ||
        pageCount > 1000000 ||
        !companionShaPattern.hasMatch(pageMapDigest) ||
        (fileSha256 != null && !companionShaPattern.hasMatch(fileSha256!)) ||
        (pageContentDigest != null &&
            !companionShaPattern.hasMatch(pageContentDigest!)) ||
        (!sampled && fileSha256 == null) ||
        (sampled &&
            (fileSha256 != null ||
                pageContentDigest != null ||
                fileSize == null ||
                fileSize! <= 0 ||
                firstPageDigests.length != (pageCount < 2 ? pageCount : 2) ||
                firstPageDigests.any(
                  (hash) => !companionShaPattern.hasMatch(hash),
                )))) {
      throw FormatException(tr('漫画内容身份证据不完整。'));
    }
  }

  final String format, fingerprint, pageMapDigest;
  final int pageCount;
  final String? fileSha256, pageContentDigest;
  final int? fileSize;
  final List<String> firstPageDigests;

  bool get isSampled => firstPageDigests.isNotEmpty;
  String get verificationKind => isSampled ? 'sampled-v1' : 'full-v1';
  String get evidenceDigest => companionDigest(toJson());

  bool sameManifest(CompanionIdentity other) =>
      format == other.format &&
      fingerprint == other.fingerprint &&
      pageCount == other.pageCount &&
      pageMapDigest == other.pageMapDigest;

  /// Kept as a compatibility API name. With sampled-v1 this means matching
  /// size, archive manifest and first two page bytes, NOT full-file equality.
  bool sameContent(CompanionIdentity other) {
    if (!sameManifest(other)) return false;
    if (fileSha256 != null && fileSha256 == other.fileSha256) return true;
    if (isSampled && other.isSampled) {
      return fileSize == other.fileSize &&
          firstPageDigests.length == other.firstPageDigests.length &&
          firstPageDigests.asMap().entries.every(
            (entry) => entry.value == other.firstPageDigests[entry.key],
          );
    }
    return !isSampled &&
        !other.isSampled &&
        format == 'cbz' &&
        pageContentDigest != null &&
        pageContentDigest == other.pageContentDigest;
  }

  Map<String, Object?> toJson() => {
    'format': format,
    'fingerprint': fingerprint,
    'pageCount': pageCount,
    'pageMapDigest': pageMapDigest,
    if (fileSha256 != null) 'fileSha256': fileSha256,
    if (pageContentDigest != null) 'pageContentDigest': pageContentDigest,
    if (isSampled) ...{
      'verification': 'sampled-v1',
      'fileSize': fileSize,
      'firstPageDigests': firstPageDigests,
    },
  };

  factory CompanionIdentity.fromJson(Object? value) {
    final raw = companionObject(value, {
      'format',
      'fingerprint',
      'pageCount',
      'pageMapDigest',
      'fileSha256',
      'pageContentDigest',
      'verification',
      'fileSize',
      'firstPageDigests',
    });
    final sampled = raw['verification'] == 'sampled-v1';
    if (raw['pageCount'] is! int ||
        (raw.containsKey('verification') && !sampled) ||
        (sampled &&
            (raw['fileSize'] is! int ||
                raw['firstPageDigests'] is! List ||
                (raw['firstPageDigests'] as List).length > 2)) ||
        (!sampled &&
            (raw.containsKey('fileSize') ||
                raw.containsKey('firstPageDigests')))) {
      throw FormatException(tr('外挂资料的核验方式或页数无效。'));
    }
    return CompanionIdentity(
      format: companionText(raw['format']),
      fingerprint: companionText(raw['fingerprint']),
      pageCount: raw['pageCount'] as int,
      pageMapDigest: companionHash(raw['pageMapDigest']),
      fileSha256: raw['fileSha256'] == null
          ? null
          : companionHash(raw['fileSha256']),
      pageContentDigest: raw['pageContentDigest'] == null
          ? null
          : companionHash(raw['pageContentDigest']),
      fileSize: sampled ? raw['fileSize'] as int : null,
      firstPageDigests: sampled
          ? (raw['firstPageDigests'] as List).map(companionHash).toList()
          : const [],
    );
  }
}
