import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

enum NoteViewScope { all, series, volume, page }

/// The identity is typed so a legacy document fallback cannot become a series
/// or volume just because the IDs have the same spelling.
typedef NoteViewRange = ({
  NoteViewScope scope,
  ValueId? identity,
  PageId? page,
});

class NoteViewFilter {
  NoteViewFilter({
    required this.range,
    required this.kind,
    required this.reviewStatus,
    required this.tagMatch,
    required this.sort,
    required Iterable<String> tags,
    required String text,
  }) : tags = Set.unmodifiable(tags),
       text = text.trim();

  final NoteViewRange range;
  final AnnotationKind? kind;
  final AnnotationReviewStatus? reviewStatus;
  final AnnotationTagMatch tagMatch;
  final AnnotationSort sort;
  final Set<String> tags;
  final String text;

  bool sameAs(NoteViewFilter other) =>
      range == other.range &&
      kind == other.kind &&
      reviewStatus == other.reviewStatus &&
      tagMatch == other.tagMatch &&
      sort == other.sort &&
      text == other.text &&
      tags.length == other.tags.length &&
      tags.containsAll(other.tags);

  factory NoteViewFilter.fromJson(Map<String, dynamic> json) {
    final scope = NoteViewScope.values.byName(json['scope'] as String);
    final value = json['sourceId'] as String?;
    final page = json['pageId'] as String?;
    if (value == '' || page == '') {
      throw const FormatException('Empty source ID');
    }
    final identity = switch ((scope, json['sourceType'], value)) {
      (NoteViewScope.all, null, null) => null,
      (NoteViewScope.series, 'series', final String id) => SeriesId(id),
      (NoteViewScope.volume, 'volume', final String id) => PublicationId(id),
      (_, 'document', final String id) => DocumentId(id),
      _ => throw const FormatException('Invalid saved source'),
    };
    if ((scope == NoteViewScope.page) != (page != null) ||
        (scope == NoteViewScope.page && identity is! DocumentId) ||
        (scope == NoteViewScope.all && identity != null)) {
      throw const FormatException('Invalid saved range');
    }
    return NoteViewFilter(
      range: (
        scope: scope,
        identity: identity,
        page: page == null ? null : PageId(page),
      ),
      kind: json['kind'] == null
          ? null
          : AnnotationKind.values.byName(json['kind'] as String),
      reviewStatus: json['reviewStatus'] == null
          ? null
          : AnnotationReviewStatus.values.byName(
              json['reviewStatus'] as String,
            ),
      tagMatch: AnnotationTagMatch.values.byName(json['tagMatch'] as String),
      sort: AnnotationSort.values.byName(json['sort'] as String),
      tags: (json['tags'] as List).cast<String>(),
      text: json['text'] as String,
    );
  }

  Map<String, Object?> toJson() => {
    'scope': range.scope.name,
    'sourceType': switch (range.identity) {
      SeriesId() => 'series',
      PublicationId() => 'volume',
      DocumentId() => 'document',
      _ => null,
    },
    'sourceId': range.identity?.value,
    'pageId': range.page?.value,
    'kind': kind?.name,
    'reviewStatus': reviewStatus?.name,
    'tagMatch': tagMatch.name,
    'sort': sort.name,
    'tags': tags.toList()..sort(),
    'text': text,
  };
}

class SavedNoteView {
  const SavedNoteView({
    required this.id,
    required this.name,
    required this.filter,
  });
  final String id;
  final String name;
  final NoteViewFilter filter;

  factory SavedNoteView.fromJson(Map<String, dynamic> json) => SavedNoteView(
    id: json['id'] as String,
    name: json['name'] as String,
    filter: NoteViewFilter.fromJson(json['filter'] as Map<String, dynamic>),
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'filter': filter.toJson(),
  };
}

/// A complete library backup includes this file. Its contents are only saved
/// filter definitions, with no annotation, selection, or browse state.
class SavedNoteViews {
  SavedNoteViews({this.file}) {
    if (file == null) return;
    try {
      if (!file!.existsSync()) return;
      final json = jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
      if (json['version'] != 1) {
        throw const FormatException('Unsupported version');
      }
      final loaded = [
        for (final view in json['views'] as List)
          SavedNoteView.fromJson(view as Map<String, dynamic>),
      ];
      if (loaded.map((view) => view.id).toSet().length != loaded.length ||
          loaded.any((view) => view.id.isEmpty || view.name.trim().isEmpty)) {
        throw const FormatException('Invalid saved view');
      }
      _views = List.unmodifiable(loaded);
    } on Object {
      // Do not overwrite a file the current build could not read.
      _loadFailed = true;
    }
  }

  static const fileName = 'saved-note-views.json';
  final File? file;
  List<SavedNoteView> _views = const [];
  bool _loadFailed = false;
  List<SavedNoteView> get views => _views;
  bool get loadFailed => _loadFailed;

  SavedNoteView create(String name, NoteViewFilter filter) {
    final view = SavedNoteView(
      id: generateUuidV4(),
      name: _name(name),
      filter: filter,
    );
    _write([..._views, view]);
    return view;
  }

  void update(SavedNoteView view, {String? name, NoteViewFilter? filter}) {
    _write([
      for (final item in _views)
        if (item.id == view.id)
          SavedNoteView(
            id: item.id,
            name: name == null ? item.name : _name(name),
            filter: filter ?? item.filter,
          )
        else
          item,
    ]);
  }

  void delete(SavedNoteView view) =>
      _write(_views.where((item) => item.id != view.id).toList());

  String _name(String raw) {
    final value = raw.trim();
    if (value.isEmpty || value.length > 80) {
      throw ArgumentError('View name must contain 1–80 characters');
    }
    return value;
  }

  void _write(List<SavedNoteView> next) {
    if (_loadFailed) throw StateError('Saved views could not be read');
    if (file case final target?) {
      target.parent.createSync(recursive: true);
      final temporary = File('${target.path}.tmp');
      try {
        temporary.writeAsStringSync(
          jsonEncode({
            'version': 1,
            'views': next.map((v) => v.toJson()).toList(),
          }),
          flush: true,
        );
        temporary.renameSync(target.path);
      } finally {
        if (temporary.existsSync()) temporary.deleteSync();
      }
    }
    _views = List.unmodifiable(next);
  }
}
