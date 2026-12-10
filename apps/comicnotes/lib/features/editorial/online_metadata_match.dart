import 'dart:math' as math;

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../library/edition_tags.dart'
    show buildEditionLabels, editionLabelsForEntry;

/// Catalogue evidence is not user-owned data and never saves automatically.
enum OnlineMetadataSource {
  ndl('日本国立国会图书馆', true),
  taiwanIsbn('台湾 ISBN 站', true),
  mangaBaka('MangaBaka', false),
  aniList('AniList', false),
  mangaDex('MangaDex', false);

  const OnlineMetadataSource(this._label, this.isVolumeCatalog);
  final String _label;
  String get label => tr(_label);
  final bool isVolumeCatalog;
}

enum OnlineEditionScope {
  japanese('日版出版参考'),
  current('当前文件版本');

  const OnlineEditionScope(this._label);
  final String _label;
  String get label => tr(_label);
}

({OnlineMetadataSource source, OnlineEditionScope scope})
recommendedOnlineMetadataLookup(LibraryEntry entry, {String? edition}) {
  final labels = onlineMetadataEditionLabels(entry, edition: edition);
  return !labels.contains('日版') && // l10n-ignore
          labels.any(const {'台版', '港版', '繁体版'}.contains) // l10n-ignore
      ? (
          source: OnlineMetadataSource.taiwanIsbn,
          scope: OnlineEditionScope.current,
        )
      : (source: OnlineMetadataSource.ndl, scope: OnlineEditionScope.japanese);
}

Set<String> onlineMetadataEditionLabels(
  LibraryEntry entry, {
  String? edition,
}) => {...editionLabelsForEntry(entry), ...buildEditionLabels(edition)};

class OnlineMetadataHints {
  const OnlineMetadataHints({
    required this.title,
    this.volume = '',
    this.isbn = '',
    this.searchedIsbn = '',
    this.language = '',
    this.publisher = '',
    this.edition = '',
  });
  final String title, volume, isbn, searchedIsbn, language, publisher, edition;
  String get query => normalizeOnlineIsbn(isbn) ?? title.trim();
}

class OnlineMetadataCandidate {
  const OnlineMetadataCandidate({
    required this.source,
    required this.id,
    required this.title,
    this.aliases = const [],
    this.url = '',
    this.originalTitle = '',
    this.author = '',
    this.artist = '',
    this.description = '',
    this.originalLanguage = '',
    this.volume = '',
    this.isbn = '',
    this.publisher = '',
    this.language = '',
    this.publicationDate = '',
    this.catalogEdition = '',
  });
  final OnlineMetadataSource source;
  final String id, title, url, originalTitle, author, artist, description;
  final String originalLanguage, volume, isbn, publisher, language;
  final String publicationDate, catalogEdition;
  final List<String> aliases;
  bool get isVolume => source.isVolumeCatalog;

  /// Never project a series-level date or publisher into a physical volume.
  /// NDL "new edition" is not the same as resource region (日版/台版).
  Map<EditorialField, String> proposals(OnlineEditionScope scope) {
    final values = <EditorialField, String>{};
    void put(EditorialField field, String value) {
      if (value.trim().isNotEmpty) values[field] = value.trim();
    }

    if (!isVolume) {
      put(EditorialField.originalTitle, originalTitle);
      put(EditorialField.writer, author);
      put(EditorialField.penciller, artist);
      put(EditorialField.seriesSummary, description);
      put(EditorialField.originalLanguage, originalLanguage);
      if (aliases.isNotEmpty) {
        put(
          EditorialField.aliases,
          aliases.where((v) => v.trim().isNotEmpty).toSet().join('\n'),
        );
      }
      return values;
    }
    if (source == OnlineMetadataSource.taiwanIsbn) {
      if (scope == OnlineEditionScope.current) {
        put(EditorialField.publisher, publisher);
        put(EditorialField.isbn, normalizeOnlineIsbn(isbn) ?? '');
        if (isCompleteOnlineDate(publicationDate)) {
          put(EditorialField.releaseDate, publicationDate);
        }
      }
      return values;
    }
    put(EditorialField.writer, author);
    final n = int.tryParse(volume);
    if (n != null && n >= 0) put(EditorialField.number, '$n');
    if (scope == OnlineEditionScope.japanese) {
      put(EditorialField.japanesePublisher, publisher);
      if (normalizeOnlineIsbn(isbn) != null) {
        put(EditorialField.japaneseIsbn, isbn);
      }
      if (isCompleteOnlineDate(publicationDate)) {
        put(EditorialField.japaneseReleaseDate, publicationDate);
      }
    } else {
      put(EditorialField.publisher, publisher);
      if (normalizeOnlineIsbn(isbn) != null) {
        put(EditorialField.isbn, isbn);
      }
      if (isCompleteOnlineDate(publicationDate)) {
        put(EditorialField.releaseDate, publicationDate);
      }
      if (language.isNotEmpty) {
        put(EditorialField.language, normalizeOnlineLanguage(language));
      }
    }
    return values;
  }
}

/// Facts from an ISBN-verified publisher page. The digital listing does not
/// inherit the paper ISBN or the paper release date.
class PublisherVolumeMetadata {
  const PublisherVolumeMetadata({
    required this.isbn,
    required this.title,
    required this.url,
    this.paperReleaseDate = '',
    this.ebookReleaseDate = '',
  });

  final String isbn, title, url, paperReleaseDate, ebookReleaseDate;

  Map<EditorialField, String> get fields => {
    if (title.isNotEmpty) EditorialField.title: title,
    if (isCompleteOnlineDate(paperReleaseDate))
      EditorialField.japaneseReleaseDate: paperReleaseDate,
    if (isCompleteOnlineDate(ebookReleaseDate))
      EditorialField.japaneseEbookReleaseDate: ebookReleaseDate,
  };
}

class OnlineMetadataMatch {
  const OnlineMetadataMatch({
    required this.candidate,
    required this.score,
    required this.evidence,
    required this.warnings,
    required this.blocked,
    this.exactIsbn = false,
    this.traditionalChineseVolume = false,
    this.publisherVolume,
  });
  final OnlineMetadataCandidate candidate;
  final bool exactIsbn, traditionalChineseVolume;
  final PublisherVolumeMetadata? publisherVolume;

  /// A sorting heuristic, not a calibrated probability or save permission.
  final double score;
  final List<String> evidence, warnings;
  final bool blocked;

  OnlineMetadataMatch withPublisherVolume(PublisherVolumeMetadata? book) {
    if (blocked ||
        !candidate.isVolume ||
        book == null ||
        normalizeOnlineIsbn(candidate.isbn) != book.isbn) {
      return this;
    }
    return OnlineMetadataMatch(
      candidate: candidate,
      score: score,
      evidence: [...evidence, tr('出版社书目 ISBN 一致')],
      warnings: [
        for (final warning in warnings)
          if (warning != _partialDateWarning ||
              !isCompleteOnlineDate(book.paperReleaseDate))
            warning,
      ],
      blocked: blocked,
      exactIsbn: exactIsbn,
      traditionalChineseVolume: traditionalChineseVolume,
      publisherVolume: book,
    );
  }

  Map<EditorialField, String> proposals(OnlineEditionScope scope) {
    final fields = candidate.proposals(scope);
    final book = publisherVolume;
    if (book != null) {
      // ISBN identifies the paper record. Neither of its dates establishes
      // which format the user's file represents.
      fields.remove(EditorialField.releaseDate);
      fields.addAll(book.fields);
    }
    if (traditionalChineseVolume && scope == OnlineEditionScope.japanese) {
      // Publication title, volume number and author are shared library
      // fields. Keep the reference confined to the Japanese edition.
      const referenceFields = {
        EditorialField.japanesePublisher,
        EditorialField.japaneseIsbn,
        EditorialField.japaneseReleaseDate,
        EditorialField.japaneseEbookReleaseDate,
      };
      fields.removeWhere((field, _) => !referenceFields.contains(field));
    }
    return fields;
  }
}

String get _partialDateWarning => tr('出版日期精度不足，不能写入精确日期字段');

String? normalizeOnlineIsbn(String? input) {
  final text = (input ?? '')
      .replaceFirst(
        RegExp(r'^(?:URN:ISBN:|ISBN(?:-1[03])?\s*:?)', caseSensitive: false),
        '',
      )
      .replaceAll(RegExp(r'[\s-]'), '')
      .toUpperCase();
  if (!validEditorialIsbn(text)) return null;
  if (text.length == 13) return text;
  final stem = '978${text.substring(0, 9)}';
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    sum += int.parse(stem[i]) * (i.isEven ? 1 : 3);
  }
  return stem + ((10 - sum % 10) % 10).toString();
}

String normalizeOnlineLanguage(String value) {
  final language = value.trim().toLowerCase().replaceAll('_', '-');
  return const {
        'jpn': 'ja',
        'ja-jp': 'ja',
        'chi': 'zh',
        'zho': 'zh',
        'zh-tw': 'zh-Hant',
        'zh-hk': 'zh-Hant',
        'zh-cn': 'zh-Hans',
        'zh-sg': 'zh-Hans',
        'eng': 'en',
      }[language] ??
      language;
}

bool isCompleteOnlineDate(String value) {
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
  final date = DateTime.tryParse('${value}T00:00:00Z');
  return date != null && date.toIso8601String().substring(0, 10) == value;
}

String _key(String text) => text.toLowerCase().replaceAll(
  RegExp(r'[\s「」『』《》【】（）()\[\]・·:：._\-、，,]+'), // l10n-ignore
  '',
);

String _volumeKey(String text) {
  // l10n-ignore
  final raw = text.trim().toLowerCase().replaceAll('巻', '').replaceAll('卷', '');
  final found = RegExp(
    r'^(?:第|vol\.?\s*|v\.?\s*)?(\d+)$', // l10n-ignore
  ).firstMatch(raw); // l10n-ignore
  return found == null ? raw : int.parse(found[1]!).toString();
}

double _titleSimilarity(String needle, Iterable<String> titles) {
  final sought = _key(needle);
  if (sought.isEmpty) return 0;
  var best = 0.0;
  for (final title in titles) {
    final other = _key(title);
    if (other.isEmpty) continue;
    if (sought == other) return 1;
    if (other.contains(sought) || sought.contains(other)) {
      best = math.max(
        best,
        .12 +
            .82 *
                math.min(sought.length, other.length) /
                math.max(sought.length, other.length),
      );
      continue;
    }
    final a = sought.length > 128 ? sought.substring(0, 128) : sought;
    final b = other.length > 128 ? other.substring(0, 128) : other;
    if (a.length < 2 || b.length < 2) continue;
    final pairs = <String, int>{};
    for (var i = 0; i < a.length - 1; i++) {
      final key = a.substring(i, i + 2);
      pairs[key] = (pairs[key] ?? 0) + 1;
    }
    var common = 0;
    for (var i = 0; i < b.length - 1; i++) {
      final key = b.substring(i, i + 2);
      if ((pairs[key] ?? 0) > 0) {
        pairs[key] = pairs[key]! - 1;
        common++;
      }
    }
    best = math.max(best, 2 * common / (a.length + b.length - 2));
  }
  return math.max(0.0, math.min(1.0, best));
}

bool isShogakukanPublisher(String publisher) =>
    const {'小学館', '株式会社小学館', '小学馆'}.contains(publisher.trim()); // l10n-ignore

bool _differentLanguage(String left, String right) {
  final a = normalizeOnlineLanguage(left);
  final b = normalizeOnlineLanguage(right);
  if (a.isEmpty || b.isEmpty || a.toLowerCase() == b.toLowerCase()) {
    return false;
  }
  if ((a == 'zh' && b.startsWith('zh-')) ||
      (b == 'zh' && a.startsWith('zh-'))) {
    return false; // Chinese without region is not a precise edition label.
  }
  return true;
}

/// Explicit mismatches block the candidate; missing evidence only warns.
/// No source is permitted to auto-apply based on a numerical match score.
List<OnlineMetadataMatch> rankOnlineMetadata(
  Iterable<OnlineMetadataCandidate> candidates,
  OnlineMetadataHints hints, {
  required OnlineEditionScope scope,
}) {
  // A typed ISBN is evidence even on a freshly imported file. If the
  // book already has an ISBN, that identity still takes precedence.
  final expectedIsbn =
      normalizeOnlineIsbn(hints.isbn) ??
      normalizeOnlineIsbn(hints.searchedIsbn);
  final expectedLanguage =
      scope == OnlineEditionScope.japanese ||
          (hints.language.isEmpty &&
              hints.edition.contains('日版')) // l10n-ignore
      ? 'ja'
      : hints.language;
  final editionLabels = buildEditionLabels(hints.edition);
  final hongKongEdition = editionLabels.contains('港版'); // l10n-ignore
  final traditionalChineseEdition =
      hongKongEdition ||
      editionLabels.any(const {'台版', '繁体版'}.contains); // l10n-ignore
  final results = <OnlineMetadataMatch>[];
  final seen = <String>{};
  for (final candidate in candidates) {
    if (!seen.add('${candidate.source.name}:${candidate.id}')) continue;
    final warnings = <String>[], evidence = <String>[];
    var blocked = false;
    final nativeIsbn = normalizeOnlineIsbn(candidate.isbn);
    final isbnMatches = expectedIsbn != null && nativeIsbn == expectedIsbn;
    if (hints.isbn.trim().isNotEmpty && expectedIsbn == null) {
      warnings.add(tr('本地 ISBN 校验失败'));
      blocked = true;
    } else if (expectedIsbn != null) {
      if (nativeIsbn == null) {
        warnings.add(tr('来源没有可校验的 ISBN'));
      } else if (!isbnMatches) {
        warnings.add(tr('ISBN 与本卷不一致'));
        blocked = true;
      } else {
        evidence.add(tr('ISBN 校验一致'));
      }
    }
    if (candidate.isVolume) {
      if (candidate.source == OnlineMetadataSource.taiwanIsbn &&
          (scope == OnlineEditionScope.japanese ||
              hints.edition.contains('日版') || // l10n-ignore
              normalizeOnlineLanguage(hints.language) == 'ja')) {
        warnings.add(tr('台湾 ISBN 书目不能写入日版资料'));
        blocked = true;
      }
      if (candidate.source == OnlineMetadataSource.taiwanIsbn &&
          hongKongEdition &&
          (normalizeOnlineIsbn(hints.isbn) == null || !isbnMatches)) {
        warnings.add(tr('缺少与当前港版相符的 ISBN，不能采用此书目'));
        blocked = true;
      }
      final language =
          candidate.language.isEmpty &&
              candidate.source == OnlineMetadataSource.ndl &&
              isShogakukanPublisher(candidate.publisher)
          ? 'ja'
          : candidate.language;
      if (hints.volume.trim().isNotEmpty) {
        if (candidate.volume.isEmpty) {
          warnings.add(tr('来源缺少卷号'));
        } else if (_volumeKey(hints.volume) != _volumeKey(candidate.volume)) {
          warnings.add(tr('卷号不一致'));
          blocked = true;
        } else {
          evidence.add(tr('卷号一致'));
        }
      }
      if (expectedLanguage.isNotEmpty) {
        if (language.isEmpty) {
          warnings.add(tr('来源没有语言信息，请确认版别'));
        } else if (_differentLanguage(expectedLanguage, language)) {
          warnings.add(tr('出版语言不一致'));
          blocked = true;
        } else {
          evidence.add(tr('出版语言一致'));
        }
      }
      if (scope == OnlineEditionScope.current &&
          traditionalChineseEdition &&
          normalizeOnlineLanguage(language) == 'ja') {
        warnings.add(tr('日文书目不属于当前繁体中文版本'));
        blocked = true;
      }
      if (hints.publisher.trim().isNotEmpty) {
        if (candidate.publisher.isEmpty) {
          warnings.add(tr('来源缺少出版社'));
        } else if (_key(hints.publisher) != _key(candidate.publisher)) {
          warnings.add(tr('出版社与本地记录不同，需逐字段核对'));
        } else {
          evidence.add(tr('出版社一致'));
        }
      }
      if (candidate.catalogEdition.isNotEmpty) {
        evidence.add(
          trf('书目版次：{edition}', {'edition': candidate.catalogEdition}),
        );
      }
      if (candidate.publicationDate.isNotEmpty &&
          !isCompleteOnlineDate(candidate.publicationDate)) {
        warnings.add(_partialDateWarning);
      }
    } else {
      evidence.add(tr('系列级资料（没有逐卷 ISBN／发行日）'));
    }
    final titleScore = _titleSimilarity(hints.title, [
      candidate.title,
      candidate.originalTitle,
      ...candidate.aliases,
    ]);
    var score = isbnMatches ? 1.0 : titleScore;
    if (candidate.isVolume &&
        hints.volume.isNotEmpty &&
        candidate.volume.isNotEmpty &&
        _volumeKey(hints.volume) == _volumeKey(candidate.volume)) {
      score = math.min(1.0, score + .08);
    }
    if (blocked) score *= .4;
    if (warnings.isNotEmpty && (!isbnMatches || blocked)) score *= .9;
    results.add(
      OnlineMetadataMatch(
        candidate: candidate,
        score: double.parse(score.toStringAsFixed(3)),
        evidence: List.unmodifiable(evidence),
        warnings: List.unmodifiable(warnings),
        blocked: blocked,
        exactIsbn: isbnMatches,
        traditionalChineseVolume:
            traditionalChineseEdition && candidate.isVolume,
      ),
    );
  }
  results.sort((a, b) {
    if (a.blocked != b.blocked) return a.blocked ? 1 : -1;
    if (a.exactIsbn != b.exactIsbn) return a.exactIsbn ? -1 : 1;
    return b.score.compareTo(a.score);
  });
  return results;
}

/// Each selected field is staged in one undoable edit. An explicit clear is
/// never silently filled: the UI must opt in to changing that field.
void stageOnlineFields(
  EditorialHistory history,
  OnlineMetadataMatch match,
  OnlineEditionScope scope,
  Set<EditorialField> selected,
) => history.push(onlineFieldsContent(history.current, match, scope, selected));

EditorialContent onlineFieldsContent(
  EditorialContent current,
  OnlineMetadataMatch match,
  OnlineEditionScope scope,
  Set<EditorialField> selected,
) {
  if (match.blocked) {
    throw StateError(tr('当前候选与本卷身份存在冲突，不能采用。'));
  }
  final possible = match.proposals(scope);
  if (selected.any((field) => !possible.containsKey(field))) {
    throw StateError(tr('候选字段已变化，请重新选择。'));
  }
  if (selected.isEmpty) return current;
  final metadata = {...current.metadata};
  final provenance = {...current.provenance};
  for (final field in selected) {
    metadata[field] = normalizeEditorialValue(field, possible[field]);
    final book = match.publisherVolume;
    provenance[field] = book != null && book.fields.containsKey(field)
        ? 'online:publisher · ${book.url} · 人工逐字段确认' // l10n-ignore
        : 'online:${match.candidate.source.name} · ${match.candidate.url} · 人工逐字段确认'; // l10n-ignore
  }
  return current.copyWith(metadata: metadata, provenance: provenance);
}
