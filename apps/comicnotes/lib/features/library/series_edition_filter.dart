import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart' show setEquals;

typedef SeriesEditionScope = ({String seriesId, String? media});

enum _EditionMode { all, untagged, tags, exact }

/// The labels shown on a file are also its searchable version attributes.
class SeriesEditionFilter {
  const SeriesEditionFilter.all() : this._(_EditionMode.all, const {});
  const SeriesEditionFilter.untagged()
    : this._(_EditionMode.untagged, const {});
  factory SeriesEditionFilter.byTags(Iterable<String> labels) {
    final tags = labels.toSet().toList()..sort();
    return tags.isEmpty
        ? const SeriesEditionFilter.all()
        : SeriesEditionFilter._(_EditionMode.tags, Set.unmodifiable(tags));
  }
  factory SeriesEditionFilter.exact(Iterable<String> labels) =>
      SeriesEditionFilter._(_EditionMode.exact, Set.unmodifiable(labels));
  const SeriesEditionFilter._(this._mode, this.tags, {this.isInverted = false});

  final _EditionMode _mode;
  final Set<String> tags;
  final bool isInverted;
  bool get isExact => _mode == _EditionMode.exact;
  bool get selectsEdition => isExact && !isInverted;
  bool get isUntagged =>
      _mode == _EditionMode.untagged || (isExact && tags.isEmpty);
  bool get isAll => _mode == _EditionMode.all;
  String get label {
    if (isAll) return tr('全部版本');
    final condition = isUntagged ? tr('未标注') : tags.join(' · ');
    return isInverted
        ? trf('排除 {condition}', {'condition': condition})
        : condition;
  }

  SeriesEditionFilter inverted() => isAll
      ? this
      : SeriesEditionFilter._(_mode, tags, isInverted: !isInverted);

  Map<String, Object> toJson() => {
    'mode': _mode.name,
    if (tags.isNotEmpty) 'tags': tags.toList(),
    if (isInverted) 'inverted': true,
  };

  static SeriesEditionFilter? fromJson(Object? value) {
    if (value is! Map) return null;
    final tags = value['tags'] ?? const [];
    final inverted = value['inverted'] ?? false;
    if (inverted is! bool ||
        tags is! List ||
        !tags.every((tag) => tag is String && tag.trim().isNotEmpty)) {
      return null;
    }
    final labels = tags.cast<String>();
    final filter = switch (value['mode']) {
      'all' when labels.isEmpty && !inverted => const SeriesEditionFilter.all(),
      'untagged' when labels.isEmpty => const SeriesEditionFilter.untagged(),
      'tags' when labels.isNotEmpty => SeriesEditionFilter.byTags(labels),
      'exact' => SeriesEditionFilter.exact(labels),
      _ => null,
    };
    return inverted ? filter?.inverted() : filter;
  }

  bool matchesLabels(Iterable<String> labels) {
    if (isAll) return true;
    final matchesCondition = isUntagged
        ? labels.isEmpty
        : (!isExact || labels.length == tags.length) &&
              tags.every(labels.contains);
    return matchesCondition != isInverted;
  }

  @override
  bool operator ==(Object other) =>
      other is SeriesEditionFilter &&
      other._mode == _mode &&
      other.isInverted == isInverted &&
      setEquals(other.tags, tags);

  @override
  int get hashCode =>
      Object.hash(_mode, isInverted, Object.hashAllUnordered(tags));
}
