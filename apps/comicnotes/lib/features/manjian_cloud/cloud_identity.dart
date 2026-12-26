part of 'cloud_library.dart';

// The peer's existing IDs stay on the wire. Translate only typed identity
// fields, never a substring of user content, a path, or an unrelated ID.
final class _Namespace {
  final documents = <String, String>{};
  final publications = <String, String>{};
  final series = <String, String>{};
  final creation = <String, String>{};
  final docTimes = <String, (String, String)>{};
  final seriesUpdates = <String, String>{};

  void bind(LibraryEntry from, LibraryEntry to) {
    void put(Map<String, String> map, String key, String value) {
      if (map.putIfAbsent(key, () => value) != value) {
        throw const CloudApiException('libraryConflict');
      }
    }

    put(documents, from.document.id.value, to.document.id.value);
    put(publications, from.publication.id.value, to.publication.id.value);
    put(series, from.series.id.value, to.series.id.value);
    docTimes[to.document.id.value] = (
      to.document.createdAt.toUtc().toIso8601String(),
      to.document.updatedAt.toUtc().toIso8601String(),
    );
    seriesUpdates[to.series.id.value] = to.series.updatedAt
        .toUtc()
        .toIso8601String();
    creation[to.series.id.value] = to.series.createdAt
        .toUtc()
        .toIso8601String();
  }

  OrganizationSnapshot fields(OrganizationSnapshot snapshot) =>
      documents.isEmpty
      ? snapshot
      : snapshot.remapCatalogIdentities(
          series: series,
          publications: publications,
          documents: documents,
          seriesCreation: creation,
        );

  void translate(_Json raw, String Function(String, String, int?) page) {
    void anchors(dynamic map) {
      if (map is! Map) return;
      final doc = map['documentId'];
      void bindPage(dynamic entry) {
        if (doc is String && entry is Map && entry['pageId'] is String) {
          entry['pageId'] = page(
            doc,
            entry['pageId'],
            entry['pageIndex'] as int?,
          );
        }
      }

      bindPage(map);
      if (map['spread'] case final Map spread) {
        bindPage(spread['left']);
        bindPage(spread['right']);
      }
      for (final pair in [
        ('documentId', documents),
        ('publicationId', publications),
        ('seriesId', series),
      ]) {
        final next = pair.$2[map[pair.$1]];
        if (next != null) map[pair.$1] = next;
      }
    }

    for (final row in raw['personal']?['records'] ?? const []) {
      final value = row['value'];
      if (row['kind'] == 'personal-review') {
        final id = jsonDecode(row['id']);
        final next = (id[0] == 'series' ? series : publications)[id[1]];
        if (next != null) row['id'] = jsonEncode([id[0], next]);
      } else {
        if (row['kind'] == 'translation-correction') {
          final key = jsonDecode(row['id']) as List;
          key[1] = page(key[0], key[1], null);
          key[0] = documents[key[0]] ?? key[0];
          row['id'] = jsonEncode(key);
        }
        if (value is Map) {
          // PersonalDataVersion freezes the stored value, including nested
          // objects. Only the detached wire representation may be rewritten.
          row['value'] = Map<String, Object?>.from(value);
          anchors(row['value']);
        }
      }
    }
    if (documents.isNotEmpty) {
      for (final row in raw['reading']?['records'] ?? const []) {
        anchors(row['identity']);
        anchors(row['value']);
        anchors(row['value']?['anchor']);
      }
    }
    final notes = raw['notes'];
    if (notes == null) return;
    for (final row in notes['deleted']) {
      if (row is Map) anchors(row);
    }
    for (final collection in ['records', 'conflicts']) {
      for (final row in notes[collection] ?? const []) {
        anchors(row['note']);
        anchors(row['note']['source']);
      }
    }
  }
}

typedef _Binding = ({
  _Namespace local,
  _Namespace wire,
  Map<String, int> verified,
});

final class _Identities {
  _Identities(this.catalog, [_Binding? binding])
    : _local = binding?.local ?? _Namespace(),
      _wire = binding?.wire ?? _Namespace();
  final SqliteLibraryCatalog catalog;
  final _Namespace _local, _wire;

  final _proofs = <(String, String), (int, String)>{};
  final _wirePages = <(String, String), String>{};
  final verifiedPages = <(String, String), String>{};
  final _counts = <String, int?>{};
  final _pages = <(String, Object), DocumentPage?>{};

  Map<String, String> get documents => _local.documents;
  Map<String, String> get series => _local.series;
  OrganizationSnapshot mapFields(OrganizationSnapshot snapshot) =>
      _local.fields(snapshot);

  static bool _strong(Document d) =>
      d.fingerprint != null &&
      canSyncReadingProgress((
        format: d.format.name,
        fingerprint: d.fingerprint!,
        pageCount: d.pageCount,
      ));

  // Include only referenced pages. A locator digest proves the ordered slot
  // without sending archive entry names, URLs, or a whole page table.
  String _signature(DocumentPage p) => sha256
      .convert(utf8.encode(jsonEncode([p.pageIndex, p.locator.matchBaseKey])))
      .toString();

  int? _count(String doc) =>
      _counts.putIfAbsent(doc, () => catalog.syncPageCount(DocumentId(doc)));

  DocumentPage? _load(String doc, String id, [int? index]) =>
      _pages.putIfAbsent((
        doc,
        index ?? id,
      ), () => catalog.syncPage(DocumentId(doc), PageId(id), index: index));

  _Binding bindPeer(_Scope local, List<LibraryEntry> incoming) {
    final index = <(String, String?, int), List<LibraryEntry>>{};
    final localDocs = <String, Document>{};
    for (final book in local.books) {
      final d = book.document;
      localDocs[d.id.value] = d;
      (index[(d.format.name, d.fingerprint, d.pageCount)] ??= []).add(book);
    }
    for (final book in incoming) {
      final d = book.document;

      if (local.documents.contains(d.id.value) || !_strong(d)) continue;
      final hits = index[(d.format.name, d.fingerprint, d.pageCount)];
      if (hits == null || hits.length != 1) continue;
      _local.bind(book, hits.single);
      _wire.bind(hits.single, book);
    }
    return (
      local: _local,
      wire: _wire,
      verified: {
        for (final book in incoming)
          if (_strong(book.document))
            if (localDocs[documents[book.document.id.value] ??
                    book.document.id.value]
                case final Document here
                when here.fingerprint == book.document.fingerprint &&
                    here.format == book.document.format &&
                    here.pageCount == book.document.pageCount)
              here.id.value: here.pageCount,
      },
    );
  }

  void translateIncoming(_Json raw, Map<String, int> verifiedCounts) {
    _proofs.clear();
    _wirePages.clear();
    verifiedPages.clear();
    for (final row in raw['extras']?['pages'] ?? const []) {
      if (row case [
        final String doc,
        final String id,
        final int slot,
        final String digest,
      ] when slot >= 0 && RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
        if (_proofs.containsKey((doc, id))) {
          throw const FormatException('Duplicate page proof');
        }
        _proofs[(doc, id)] = (slot, digest);
      } else {
        throw const FormatException('Invalid page proof');
      }
    }
    _translatePages(raw, verifiedCounts);
  }

  void translateCached(_Json raw, Map<String, int> verifiedCounts) {
    // A local replay must preserve page aliases belonging to other sections.
    _proofs.addAll({
      for (final row in raw['extras']?['pages'] ?? const [])
        (row[0] as String, row[1] as String): (row[2] as int, row[3] as String),
    });
    _translatePages(raw, verifiedCounts);
  }

  void _translatePages(_Json raw, Map<String, int> verifiedCounts) {
    _local.translate(raw, (doc, id, index) {
      final target = documents[doc] ?? doc;
      final expected = verifiedCounts[target];
      if (expected == null) return id;
      final proof = _proofs[(doc, id)];
      // Older snapshots have no page proofs. A unique full-edition match
      // and the stored index can still locate a note, never a sampled PDF.
      final slot = proof?.$1 ?? index;
      if (slot == null || (proof == null && !documents.containsKey(doc))) {
        return id;
      }
      final count = _count(target);
      if (count == 0) return id;
      final page = _load(target, id, slot);
      if (page == null ||
          count != expected ||
          (index != null && index != slot) ||
          (proof != null && proof.$2 != _signature(page))) {
        throw const CloudApiException('libraryConflict');
      }
      final localId = page.id.value;
      if (_wirePages.putIfAbsent((target, localId), () => id) != id) {
        throw const CloudApiException('libraryConflict');
      }
      if (id != localId && proof != null && _load(target, id) == null) {
        verifiedPages[(target, id)] = localId;
      }
      return localId;
    });
  }

  // Only touch sections being published. Retain the other sections'
  // verified page references alongside their compressed bytes.
  List<List<Object>> translateOutgoing(_Json raw, _Scope scope) {
    final proofs = <(String, String), List<Object>>{};
    _wire.translate(raw, (doc, id, index) {
      final expected = scope.verifiedCounts[doc];
      if (expected == null) return id;
      final target = _wire.documents[doc] ?? doc;
      final out = _wirePages[(doc, id)] ?? id;
      final page = _load(doc, id, index);
      if (page != null && page.id.value == id && _count(doc) == expected) {
        proofs[(target, out)] = [target, out, page.pageIndex, _signature(page)];
      } else if (_proofs[(target, out)] case final proof?) {
        // A cloud-only mirror must carry the evidence on to a third device.
        proofs[(target, out)] = [target, out, proof.$1, proof.$2];
      }
      return out;
    });
    if (raw['history'] case final List rows) {
      for (final row in rows) {
        row[0] = _wire.documents[row[0]] ?? row[0];
      }
      rows.sort((a, b) => (a[0] as String).compareTo(b[0]));
    }
    if (raw['settings']?['overrides'] case final Map overrides) {
      final mapped = {
        for (final e in overrides.entries)
          _wire.series[e.key] ?? e.key: e.value,
      };
      raw['settings']['overrides'] = {
        for (final key in mapped.keys.cast<String>().toList()..sort())
          key: mapped[key],
      };
    }
    for (final key in ['personal', 'reading']) {
      if (raw[key]?['records'] case final List rows) _sortByWireKey(rows);
    }
    return proofs.values.toList();
  }

  void clearLookups() {
    _pages.clear();
    _counts.clear();
  }

  void translateExtras(_Json extra) {
    void mapId(dynamic row, int slot) {
      row[slot] = _wire.documents[row[slot]] ?? row[slot];
    }

    for (final row in extra['references']) {
      mapId(row, 0);
    }
    for (final row in extra['moves']) {
      mapId(row[1], 1);
    }
    for (final row in extra['chapters']) {
      mapId(row is Map ? row['directory'] : row, 0);
    }
    for (final key in ['references', 'moves', 'chapters']) {
      _sortByWireKey(extra[key]);
    }
  }

  static void _sortByWireKey(List rows) {
    if (rows.length < 2) return;
    final keys = {for (final row in rows) row: jsonEncode(row)};
    rows.sort((a, b) => keys[a]!.compareTo(keys[b]!));
  }
}

Map<String, Object?> _encodeBook(LibraryEntry entry, _Namespace wire) {
  final row = encodeLibraryEntry(entry);
  if (wire.documents.isEmpty) return row;
  final doc = row['document'] as Map,
      series = row['series'] as Map,
      pub = row['publication'] as Map;
  final wireDoc = wire.documents[doc['id']];
  if (wireDoc != null) {
    final times = wire.docTimes[wireDoc]!;
    doc['id'] = wireDoc;
    doc['createdAt'] = times.$1;
    doc['updatedAt'] = times.$2;
  }
  final wireSeries = wire.series[series['id']];
  if (wireSeries != null) {
    series['id'] = wireSeries;
    series['createdAt'] = wire.creation[wireSeries]!;
    series['updatedAt'] = wire.seriesUpdates[wireSeries]!;
  }
  pub['id'] = wire.publications[pub['id']] ?? pub['id'];
  return row;
}

int _compare(Object a, Object b, Object x, Object y) {
  final order = (a as String).compareTo(x as String);
  return order == 0 ? (b as String).compareTo(y as String) : order;
}
