part of 'cloud_library.dart';

// A separately imported copy can have different local IDs. Resolve only
// unique, full-fingerprint matches. Never substitute identifiers in user text.
final class _Identities {
  final documents = <String, String>{},
      publications = <String, String>{},
      series = <String, String>{};

  _Identities(_Scope local, List<LibraryEntry> incoming) {
    final index = <(String, String?, int), List<LibraryEntry>>{};
    for (final book in local.books) {
      final d = book.document;
      (index[(d.format.name, d.fingerprint, d.pageCount)] ??= []).add(book);
    }
    void bind(Map<String, String> map, String from, String to) {
      if (map.putIfAbsent(from, () => to) != to) {
        throw const CloudApiException('libraryConflict');
      }
    }

    for (final book in incoming) {
      final d = book.document;
      if (local.documents.contains(d.id.value) ||
          d.fingerprint == null ||
          !canSyncReadingProgress((
            format: d.format.name,
            fingerprint: d.fingerprint!,
            pageCount: d.pageCount,
          ))) {
        continue;
      }
      final hits = index[(d.format.name, d.fingerprint, d.pageCount)];
      if (hits == null || hits.length != 1) continue;
      final hit = hits.single;
      bind(documents, d.id.value, hit.document.id.value);
      bind(publications, book.publication.id.value, hit.publication.id.value);
      bind(series, book.series.id.value, hit.series.id.value);
    }
  }

  void translate(_Json raw) {
    if (documents.isEmpty) return;
    void anchors(dynamic map) {
      if (map is! Map) return;
      for (final pair in [
        ('documentId', documents),
        ('publicationId', publications),
        ('seriesId', series),
      ]) {
        final next = pair.$2[map[pair.$1]];
        if (next != null) map[pair.$1] = next;
      }
    }

    for (final row in raw['personal']['records']) {
      final value = row['value'];
      if (row['kind'] == 'personal-review') {
        final id = jsonDecode(row['id']);
        final next = (id[0] == 'series' ? series : publications)[id[1]];
        if (next != null) row['id'] = jsonEncode([id[0], next]);
      } else {
        if (row['kind'] == 'translation-correction') {
          final key = jsonDecode(row['id']) as List;
          key[0] = documents[key[0]] ?? key[0];
          row['id'] = jsonEncode(key);
        }
        anchors(value);
      }
    }
    for (final row in raw['reading']['records']) {
      anchors(row['identity']);
      anchors(row['value']);
      anchors(row['value']?['anchor']);
    }
    for (final collection in ['records', 'conflicts']) {
      for (final row in raw['notes'][collection]) {
        anchors(row['note']);
        anchors(row['note']['source']);
      }
    }
  }

  OrganizationSnapshot mapFields(OrganizationSnapshot snapshot) => snapshot
      .remapCatalogIdentities(series: series, publications: publications);
}
