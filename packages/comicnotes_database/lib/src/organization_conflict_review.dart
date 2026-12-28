part of 'sqlite_library_organization.dart';

typedef OrganizationSubject = ({String kind, String id});

extension OrganizationConflictIdentity on OrganizationConflict {
  /// Group registers without splitting user-entered aliases on " / ".
  OrganizationSubject get subject {
    final field = _field;
    final kind = switch (field.table.ids.first) {
      'series_id' => 'series',
      'publication_id' => 'publications',
      'document_id' => 'documents',
      'shelf_id' => 'shelves',
      _ => table,
    };
    return (kind: kind, id: field.ids.first);
  }

  String? get qualifier => _field.ids.length == 2 ? _field.ids.last : null;
}

typedef ReviewPublication = ({
  String seriesId,
  String title,
  int? number,
  String type,
  String? releaseDate,
});
typedef ReviewDocument = ({
  String? title,
  String? filename,
  String format,
  int pages,
  List<List<Object?>> links,
});

/// Read on demand only while reviewing a page of conflicts. A missing key
/// means the row is absent; a present null means the field was cleared.
final class OrganizationConflictContext {
  OrganizationConflictContext._(this.subject);
  final OrganizationSubject subject;
  String? shelfTitle;
  final series = <String, String>{};
  final authors = <String, String>{};
  final publications = <String, ReviewPublication>{};
  final documents = <String, ReviewDocument>{};
  final current = <OrganizationConflict, Object?>{};
  final bookmarkLabels = <String, String>{};

  bool inUse(OrganizationConflict conflict, int index) =>
      current.containsKey(conflict) &&
      _sameWireValue(current[conflict], conflict.values[index]);
}

extension OrganizationConflictLookup on SqliteLibraryOrganization {
  /// A register's first head is the proposed merge result, not evidence of
  /// what is actually displayed. Read the live row and all relevant parents.
  /// Withhold the entire group if even one alternative involves a locked work.
  OrganizationConflictContext? reviewSubject(
    List<OrganizationConflict> conflicts, {
    required Set<String> hiddenSeries,
    required OrganizationCoverEncoder encodeCover,
  }) {
    final subject = conflicts.first.subject;
    final info = OrganizationConflictContext._(subject);
    var blocked = false;
    void series(String id) {
      if (hiddenSeries.contains(id)) {
        blocked = true;
        return;
      }
      if (info.series.containsKey(id)) return;
      final row = _db.select('SELECT title,author FROM series WHERE id=?', [
        id,
      ]).firstOrNull;
      if (row == null) return;
      info.series[id] = row[0] as String;
      if (row[1] case final String author when author.trim().isNotEmpty) {
        info.authors[id] = author.trim();
      }
    }

    void publication(String id) {
      if (info.publications.containsKey(id)) return;
      final row = _db.select(
        'SELECT series_id,title,number,type,release_date FROM publications WHERE id=?',
        [id],
      ).firstOrNull;
      if (row == null) {
        if (hiddenSeries.isNotEmpty) blocked = true;
        return;
      }
      final owner = row[0] as String;
      series(owner);
      info.publications[id] = (
        seriesId: owner,
        title: row[1] as String,
        number: row[2] as int?,
        type: row[3] as String,
        releaseDate: row[4] as String?,
      );
    }

    void document(String id) {
      if (info.documents.containsKey(id)) return;
      final row = _db.select(
        'SELECT title,original_filename,format,page_count FROM documents WHERE id=?',
        [id],
      ).firstOrNull;
      if (row == null) return;
      final links = <List<Object?>>[];
      for (final link in _db.select(
        'SELECT publication_id,sort_order FROM publication_documents WHERE document_id=? ORDER BY publication_id',
        [id],
      )) {
        publication(link[0] as String);
        links.add([link[0], link[1]]);
      }
      info.documents[id] = (
        title: row[0] as String?,
        filename: row[1] as String?,
        format: row[2] as String,
        pages: row[3] as int,
        links: links,
      );
    }

    for (final conflict in conflicts) {
      if (conflict.subject != subject) {
        throw ArgumentError('Expected one conflict subject');
      }
      final field = conflict._field;
      final table = field.table;
      for (final (index, key) in table.ids.indexed) {
        final id = field.ids[index];
        switch (key == 'id' ? table.name : key) {
          case 'series_id' || 'series':
            series(id);
          case 'publication_id' || 'publications':
            publication(id);
          case 'document_id' || 'documents':
            document(id);
          case 'shelf_id' || 'shelves':
            info.shelfTitle =
                _db.select('SELECT title FROM shelves WHERE id=?', [
                      id,
                    ]).firstOrNull?[0]
                    as String?;
        }
      }
      if (table == _documentLinks) {
        for (final value in conflict.values.cast<List>()) {
          for (final pair in value) {
            publication(pair[0] as String);
          }
        }
        final doc = info.documents[subject.id];
        if (doc != null) info.current[conflict] = doc.links;
        continue;
      }
      if (field.name == 'series_id') {
        for (final id in conflict.values.cast<String>()) {
          series(id);
        }
      }
      if (field.name == 'cover_uri') {
        for (final raw in conflict.values.whereType<String>()) {
          final uri = Uri.tryParse(raw);
          if (uri?.scheme == 'comicnotes-document') document(uri!.path);
        }
      }
      if (blocked) return null;
      // Both table and column names come from the validated schema above.
      final where = table.ids.map((k) => '$k=?').join(' AND ');
      final row = _db
          .select('SELECT * FROM ${table.name} WHERE $where', field.ids)
          .firstOrNull;
      if (field.name == _exists) info.current[conflict] = row != null;
      if (row == null) continue;
      if (table.name == 'series_related_links') {
        info.bookmarkLabels[field.ids.last] =
            (row['label'] ?? row['url']) as String;
      }
      if (field.name == _exists) continue;
      Object? value = row[field.name];
      if (field.name == 'cover_uri' && value is String) {
        value = encodeCover(value);
        if (value == null) continue;
      }
      if (table.name == 'series_metadata' &&
          field.name == 'data' &&
          value is String) {
        value = _metadataJson(value, encodeCover: encodeCover);
      }
      info.current[conflict] = value;
    }
    return blocked ? null : info;
  }
}
