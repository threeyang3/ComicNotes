import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';

import '../library/edition_tags.dart';
import '../library/import_title.dart';
import '../library/series_artwork_title_variants.dart';
import 'editorial_session.dart' show editorialDate;
import 'online_metadata_client.dart';
import 'online_metadata_match.dart';

class BatchVolumeMetadataTarget {
  BatchVolumeMetadataTarget._(
    this.entry,
    this.scope,
    this.source, {
    this.revision,
    this.content,
    this.libraryFields = const {},
    this.unavailable,
  });

  final LibraryEntry entry;
  final OnlineEditionScope scope;
  final OnlineMetadataSource source;
  final String? revision, unavailable;
  final EditorialContent? content;
  final Map<EditorialField, String?> libraryFields;

  DocumentId get id => entry.document.id;
  int get number => entry.publication.number!;

  List<EditorialField> get fields => scope == OnlineEditionScope.current
      ? const [
          EditorialField.publisher,
          EditorialField.isbn,
          EditorialField.releaseDate,
        ]
      : const [
          EditorialField.japanesePublisher,
          EditorialField.japaneseIsbn,
          EditorialField.japaneseReleaseDate,
        ];

  String? value(EditorialField field) {
    final saved = content?.metadata;
    if (saved?.containsKey(field) == true) return saved![field];
    return switch (field) {
      EditorialField.publisher => entry.editionPublisher,
      EditorialField.releaseDate => editorialDate(
        entry.publication.releaseDate,
      ),
      _ => null,
    };
  }

  bool isCleared(EditorialField field) =>
      content?.metadata.containsKey(field) == true && value(field) == null;

  Set<EditorialField> get missing => {
    for (final field in fields)
      if (!isCleared(field) && (value(field)?.trim().isEmpty ?? true)) field,
  };

  bool get canSearch => unavailable == null && missing.isNotEmpty;
}

class BatchVolumeMetadataReview {
  const BatchVolumeMetadataReview._(
    this.target, {
    required this.message,
    this.match,
    this.additions = const {},
  });

  final BatchVolumeMetadataTarget target;
  final String message;
  final OnlineMetadataMatch? match;
  final Map<EditorialField, String> additions;
  bool get canSave => additions.isNotEmpty;
}

/// Matches and saves volume fields only. All inputs come from the catalog,
/// so reviewing a series does not open archives or fetch page images.
class BatchVolumeMetadata {
  const BatchVolumeMetadata(this.catalog, this.searcher, this.native);

  final SqliteLibraryCatalog catalog;
  final OnlineMetadataSearcher searcher;
  final NativeEditorial native;

  List<BatchVolumeMetadataTarget> plan(Iterable<LibraryEntry> editionEntries) {
    final numbered =
        {
          for (final entry in editionEntries)
            if (entry.publication.type == PublicationType.volume &&
                entry.publication.number != null)
              entry.document.id: entry,
        }.values.toList()..sort(
          (a, b) => a.publication.number!.compareTo(b.publication.number!),
        );
    return numbered.map(_inspect).toList(growable: false);
  }

  BatchVolumeMetadataTarget _inspect(LibraryEntry entry) {
    final recommended = recommendedOnlineMetadataLookup(entry);
    try {
      if (entry.document.format == DocumentFormat.remotePages) {
        throw StateError(tr('在线按页卷册没有可整理的实体文件版本。'));
      }
      final state = catalog.editorialState(entry.document.id);
      if (state.hasConflicts) throw StateError(tr('这卷有待处理的修订冲突。'));
      if (catalog.editorialDraft(entry.document.id) != null) {
        throw StateError(tr('这卷有未保存的人工草稿。'));
      }
      return BatchVolumeMetadataTarget._(
        entry,
        recommended.scope,
        recommended.source,
        revision: state.revision,
        content: state.heads.singleOrNull?.content ?? EditorialContent(),
        libraryFields: catalog.libraryEditorialFields(entry.document.id),
      );
    } on StateError catch (error) {
      return BatchVolumeMetadataTarget._(
        entry,
        recommended.scope,
        recommended.source,
        unavailable: error.message.toString(),
      );
    } on FormatException catch (error) {
      return BatchVolumeMetadataTarget._(
        entry,
        recommended.scope,
        recommended.source,
        unavailable: error.message,
      );
    }
  }

  BatchVolumeMetadataTarget _checkCurrent(BatchVolumeMetadataTarget reviewed) {
    final entry = catalog.summaryForDocument(reviewed.id);
    final original = reviewed.entry;
    if (entry == null ||
        entry.series.id != original.series.id ||
        entry.publication.id != original.publication.id ||
        entry.publication.number != original.publication.number ||
        entry.publication.type != original.publication.type ||
        entry.document.fingerprint != original.document.fingerprint ||
        entry.document.pageCount != original.document.pageCount ||
        !setEquals(
          editionLabelsForEntry(original).toSet(),
          editionLabelsForEntry(entry).toSet(),
        )) {
      throw StateError(tr('文件、卷号或版别已变化，请重新打开并核对。'));
    }
    final live = _inspect(entry);
    if (live.unavailable case final message?) throw StateError(message);
    if (live.revision != reviewed.revision ||
        !mapEquals(live.libraryFields, reviewed.libraryFields) ||
        live.fields.any(
          (field) => live.value(field) != reviewed.value(field),
        )) {
      throw StateError(tr('卷册资料已发生变化，请重新打开并核对。'));
    }
    return live;
  }

  Future<BatchVolumeMetadataReview> lookup(
    BatchVolumeMetadataTarget target, {
    bool Function()? cancelled,
  }) async {
    if (!target.canSearch) {
      return BatchVolumeMetadataReview._(
        target,
        message: target.unavailable ?? tr('已有资料或已明确清空'),
      );
    }
    _checkCurrent(target);
    final originalTitle = target.entry.series.originalTitle?.trim();
    final title =
        target.source == OnlineMetadataSource.ndl &&
            originalTitle?.isNotEmpty == true
        ? originalTitle!
        : target.entry.series.title;
    final isbn = target.value(target.fields[1]) ?? '';
    final normalizedIsbn = normalizeOnlineIsbn(isbn);
    final isTaiwan = target.source == OnlineMetadataSource.taiwanIsbn;
    final titleVariants = isTaiwan && normalizedIsbn == null
        ? await seriesArtworkTitleVariants(title)
        : const <String>[];
    if (cancelled?.call() == true) {
      throw StateError(tr('已取消检索。'));
    }
    final lookupTitle = titleVariants.firstOrNull ?? title;
    final hints = OnlineMetadataHints(
      title: lookupTitle,
      volume: target.number.toString(),
      isbn: isbn,
      language: target.content?.metadata[EditorialField.language] ?? '',
      publisher: target.value(target.fields.first) ?? '',
      edition: editionLabelsForEntry(target.entry).join(' · '),
    );
    final volumeQuery = target.source == OnlineMetadataSource.ndl
        ? '$title ${target.number}'
        : lookupTitle;
    var found = await searcher.search(
      target.source,
      normalizedIsbn ?? volumeQuery,
      volume: target.number,
    );
    if (cancelled?.call() != true &&
        found.isEmpty &&
        normalizedIsbn == null &&
        volumeQuery != title) {
      found = await searcher.search(
        target.source,
        title,
        volume: target.number,
      );
    }
    final ranked = rankOnlineMetadata(
      found.where((candidate) => candidate.source == target.source),
      hints,
      scope: target.scope,
    );
    final viable = ranked
        .where(
          (match) => _canAdopt(match, target, hints, [title, ...titleVariants]),
        )
        .toList(growable: false);
    final best = viable.firstOrNull;
    if (best == null) {
      return BatchVolumeMetadataReview._(
        target,
        match: ranked.firstOrNull,
        message: ranked.isEmpty ? tr('未找到书目') : tr('卷号、书名或出版版本待核对'),
      );
    }
    if (viable.skip(1).any((other) {
      final a = best.proposals(target.scope);
      final b = other.proposals(target.scope);
      return target.fields.any((field) => a[field] != b[field]);
    })) {
      return BatchVolumeMetadataReview._(
        target,
        match: best,
        message: tr('找到资料不同的多个候选，请在单卷匹配中核对。'),
      );
    }
    OnlineMetadataMatch top = best;
    final reader = searcher;
    final publisher = reader is OnlinePublisherLookup
        ? reader as OnlinePublisherLookup
        : null;
    if (target.missing.contains(EditorialField.japaneseReleaseDate) &&
        !isCompleteOnlineDate(top.candidate.publicationDate) &&
        cancelled?.call() != true &&
        publisher?.supportsPublisher(top.candidate) == true) {
      try {
        top = top.withPublisherVolume(
          await publisher!.supplementPublisher(top.candidate),
        );
      } on Exception {
        // Keep the existing catalogue fields if the publisher is unavailable.
      } on StateError {
        // Cancellation and temporary rate limits can leave the date unknown.
      }
    }
    final proposals = top.proposals(target.scope);
    final additions = {
      for (final field in target.missing) field: ?proposals[field],
    };
    return BatchVolumeMetadataReview._(
      target,
      match: top,
      additions: Map.unmodifiable(additions),
      message: additions.isEmpty
          ? tr('候选没有可填入的缺项')
          : top.exactIsbn
          ? tr('ISBN 校验一致')
          : tr('书名与卷号匹配'),
    );
  }

  bool _canAdopt(
    OnlineMetadataMatch match,
    BatchVolumeMetadataTarget target,
    OnlineMetadataHints hints,
    List<String> workTitles,
  ) {
    final candidate = match.candidate;
    if (match.blocked ||
        (normalizeOnlineIsbn(hints.isbn) != null && !match.exactIsbn)) {
      return false;
    }
    if (hints.publisher.isNotEmpty &&
        candidate.publisher.isNotEmpty &&
        _titleKey(hints.publisher) != _titleKey(candidate.publisher)) {
      return false;
    }
    if (match.exactIsbn) return true;
    return int.tryParse(candidate.volume) == target.number &&
        _compatibleCatalogueEdition(hints.edition, candidate) &&
        [candidate.title, candidate.originalTitle, ...candidate.aliases].any(
          (title) => workTitles.any(
            (work) => _sameWorkTitle(title, work, target.number),
          ),
        );
  }

  Future<void> save(BatchVolumeMetadataReview review) async {
    final match = review.match;
    if (!review.canSave || match == null) throw StateError(tr('没有可保存的缺项。'));
    final actor = await native.installationId();
    final target = _checkCurrent(review.target);
    if (!target.missing.containsAll(review.additions.keys)) {
      throw StateError(tr('待补全字段已变化，请重新打开并核对。'));
    }
    final original = target.content!;
    final history = EditorialHistory(
      original.copyWith(
        metadata: {
          ...original.metadata,
          for (final field in original.metadata.keys)
            if (field.hasLibraryField) field: target.libraryFields[field],
        },
      ),
    );
    stageOnlineFields(
      history,
      match,
      target.scope,
      review.additions.keys.toSet(),
    );
    // No await after the draft, edition, fingerprint and revision checks:
    // this catalog transaction consumes those exact reviewed inputs.
    catalog.saveEditorial(
      target.id,
      history.current,
      actor: actor,
      expectedRevision: target.revision!,
    );
  }
}

String _titleKey(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[\s「」『』《》【】（）()\[\]・·:：._\-、，,]+'), // l10n-ignore
  '',
);

bool _sameWorkTitle(String candidate, String title, int number) {
  if (_titleKey(candidate) == _titleKey(title)) return true;
  if (ImportTitle.explicitSeriesVolume(candidate, title) == number) return true;
  // l10n-ignore
  final suffix = RegExp(
    r'[\s.·・:：\-]+0*'
    '$number'
    r'\s*[巻卷冊册]?$', // l10n-ignore
  );
  final stripped = candidate.replaceFirst(suffix, '');
  return _titleKey(stripped) == _titleKey(title);
}

bool _compatibleCatalogueEdition(
  String local,
  OnlineMetadataCandidate candidate,
) {
  // A title match alone cannot distinguish re-numbered deluxe/reprint editions.
  final words = RegExp(
    r'新[装裝]版|完全版|[愛爱][藏蔵]版|文庫版|[電电]子[版書书]|[紀纪]念版|[複复]刻版|合[訂订]本|豪[華华]版', // l10n-ignore
  );
  Set<String> editions(String label) => words
      .allMatches(label)
      .map((match) => canonicalEditionQualifier(match[0]!))
      .toSet();
  return setEquals(
    editions(local),
    editions('${candidate.catalogEdition} ${candidate.title}'),
  );
}
