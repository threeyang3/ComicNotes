import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart' show ComicInfo;

import '../discovery/metadata_identity.dart';
import '../discovery/series_metadata.dart';
import 'import_title.dart';

class LocalImportSeries {
  LocalImportSeries({this.seriesMetadata, this.lookupSeriesMetadata});

  final SeriesMetadata? Function(SeriesId)? seriesMetadata;
  final Future<List<SeriesMetadata>> Function(String)? lookupSeriesMetadata;
  final _names = <SeriesId, Set<String>>{};
  final _titles = <SeriesId, String>{};
  final _subjects = <SeriesId, MetadataIdentity>{};
  final _byName = <String, Set<SeriesId>>{};

  Iterable<String> namesFor(SeriesId id) => _names[id] ?? const {};

  bool isKnown(String title) => _byName.containsKey(_key(title));

  Set<SeriesId> namedPublicationMatches(String title, {required bool manual}) {
    final key = title.trim().toLowerCase();
    return {
      for (final id in _byName[_key(title)] ?? const <SeriesId>{})
        if (manual
            ? _titles[id] == key
            : _names[id]!.any((name) => name.trim().toLowerCase() == key))
          id,
    };
  }

  void remember(
    Series series, {
    SeriesMetadata? Function(SeriesId)? metadataFor,
  }) {
    final metadata = (metadataFor ?? seriesMetadata)?.call(series.id);
    final names = {
      series.title,
      ?series.originalTitle,
      if (metadata != null) ..._metadataNames(metadata),
    }.where((name) => _key(name).isNotEmpty).toSet();
    final oldNames = _names[series.id] ?? const <String>{};
    for (final old in oldNames.difference(names)) {
      final key = _key(old);
      _byName[key]?.remove(series.id);
      if (_byName[key]?.isEmpty == true) _byName.remove(key);
    }
    _titles[series.id] = series.title.trim().toLowerCase();
    _names[series.id] = names;
    if (metadataIdentity(metadata?.data) case final subject?) {
      _subjects[series.id] = subject;
    } else {
      _subjects.remove(series.id);
    }
    for (final name in names) {
      _byName.putIfAbsent(_key(name), () => {}).add(series.id);
    }
  }

  Future<Set<SeriesId>> match({
    required ComicInfo? info,
    required ImportTitle? embeddedTitle,
    required ImportTitle filename,
    required bool manual,
  }) async {
    if (manual) {
      final title = filename.series.trim().toLowerCase();
      return {
        for (final entry in _titles.entries)
          if (entry.value == title) entry.key,
      };
    }
    final embeddedNames = [
      ?info?.series,
      ?info?.originalTitle,
    ].map((name) => name.trim()).where((name) => _key(name).isNotEmpty);
    var matches = _matchingNames(embeddedNames);
    if (matches.isEmpty && embeddedTitle != null) {
      matches = _matchingNames([embeddedTitle.series]);
    }
    final filenameMatches =
        _byName[_key(filename.series)] ?? const <SeriesId>{};
    if (matches.length == 1) return matches;
    if (matches.length > 1) {
      final corroborated = matches.intersection(filenameMatches);
      if (corroborated.length == 1) return corroborated;
    } else if (filenameMatches.length == 1) {
      return filenameMatches;
    }
    final candidates = matches.isEmpty ? filenameMatches : matches;
    final lookup = lookupSeriesMetadata;
    if (lookup == null || _names.isEmpty) return candidates;
    final query =
        embeddedNames.firstOrNull ??
        (embeddedTitle?.number == null ? null : embeddedTitle?.series) ??
        filename.series;
    if (_key(query).isEmpty) return candidates;
    try {
      // Online metadata can bridge an untranslated series name to names
      // already in the library. Only an unambiguous subject can link records.
      final language = AppLocale.current;
      final found = await lookup(query).timeout(const Duration(seconds: 3));
      if (language != AppLocale.current || found is PartialMetadataResults) {
        return candidates;
      }
      final exact = {
        for (final metadata in found)
          if (metadataIdentity(metadata.data) != null &&
              metadata.matches(query))
            metadata.identity: metadata,
      };
      if (exact.length != 1) return candidates;
      final metadata = exact.values.single;
      final byIdentity = {
        for (final entry in _subjects.entries)
          if (entry.value == metadata.identity) entry.key,
      };
      if (byIdentity.isNotEmpty) return byIdentity;
      final byTitle = _matchingNames(_metadataNames(metadata))
        ..removeWhere(_subjects.containsKey);
      if (byTitle.isNotEmpty) return byTitle;
    } on Exception {
      // File metadata and filename hints remain usable offline.
    }
    return candidates;
  }

  Set<SeriesId> _matchingNames(Iterable<String> names) {
    final matches = names
        .map((name) => _byName[_key(name)])
        .whereType<Set<SeriesId>>()
        .toList();
    if (matches.isEmpty) return {};
    final common = matches.reduce((left, right) => left.intersection(right));
    return common.isNotEmpty
        ? {...common}
        : {for (final ids in matches) ...ids};
  }

  static Iterable<String> _metadataNames(SeriesMetadata metadata) => [
    metadata.title,
    metadata.originalTitle,
    if (metadata.data['aliases'] case final List aliases)
      ...aliases.whereType<String>(),
  ];

  static String _key(String name) => matchName(
    String.fromCharCodes(
      name.runes.map(
        (rune) => rune >= 0xff01 && rune <= 0xff5e ? rune - 0xfee0 : rune,
      ),
    ),
  );
}
