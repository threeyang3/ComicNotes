part of 'epub_document.dart';

/// Keys accepted by the OPF editor. Omitted keys are left untouched, null
/// clears an optional value. These match the public editorial field names.
const epubMetadataFields = <String>{
  'title',
  'writer',
  'penciller',
  'translator',
  'publisher',
  'language',
  'summary',
  'isbn',
  'releaseDate',
  'seriesTitle',
  'number',
};

const _dcNamespace = 'http://purl.org/dc/elements/1.1/';
const _opfNamespace = 'http://www.idpf.org/2007/opf';
const _credits = {'writer': 'aut', 'penciller': 'ill', 'translator': 'trl'};

String? _opfText(XmlElement? node) {
  final text = node?.innerText.trim();
  return text == null || text.isEmpty ? null : text;
}

DateTime? _opfDate(String? raw) {
  if (raw == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw)) return null;
  final parsed = DateTime.tryParse('${raw}T00:00:00Z');
  return parsed?.toIso8601String().split('T').first == raw ? parsed : null;
}

String? _opfIsbn(String? raw) => raw
    ?.replaceFirst(RegExp('^urn:isbn:', caseSensitive: false), '')
    .replaceAll(RegExp(r'[\s-]'), '')
    .toUpperCase();

/// The same selectors drive both the reader and the copy writer. This avoids
/// updating alternate titles, translators or unrelated collection metadata.
final class _OpfMetadata {
  _OpfMetadata(this.root);

  final XmlElement root;
  Iterable<XmlElement> dc(String tag) =>
      root.findElements(tag, namespace: _dcNamespace);
  Iterable<XmlElement> get meta =>
      root.findElements('meta', namespace: _opfNamespace);

  late final _roles = {
    for (final e in meta)
      if (e.getAttribute('property') == 'role')
        if (e.getAttribute('refines') case final String ref)
          ref: e.innerText.trim().toLowerCase(),
  };

  String? role(XmlElement node) {
    final id = node.getAttribute('id');
    return (id == null ? null : _roles['#$id']) ??
        node
            .getAttribute('role', namespace: _opfNamespace)
            ?.trim()
            .toLowerCase();
  }

  List<XmlElement> credits(String kind) {
    final assigned = dc('creator').followedBy(dc('contributor')).where((e) {
      final code = role(e);
      return code == kind || (kind == 'ill' && code == 'art');
    }).toList();
    if (kind != 'aut' || assigned.isNotEmpty) return assigned;
    return dc('creator').where((e) => role(e) == null).toList();
  }

  String? names(String kind) {
    final names = credits(kind).map(_opfText).nonNulls.toSet().join('、');
    return names.isEmpty ? null : names;
  }

  XmlElement? get mainTitle {
    final titles = dc('title');
    final main = {
      for (final e in meta)
        if (e.getAttribute('property') == 'title-type' && _opfText(e) == 'main')
          e.getAttribute('refines'),
    };
    return titles
            .where(
              (e) =>
                  e.getAttribute('id') != null &&
                  main.contains('#${e.getAttribute('id')}'),
            )
            .firstOrNull ??
        titles.where((e) => _opfText(e) != null).firstOrNull ??
        titles.firstOrNull;
  }

  Iterable<XmlElement> get dates => dc('date').where((e) {
    final event = e.getAttribute('event', namespace: _opfNamespace);
    return event == null || event == 'publication';
  });

  Iterable<XmlElement> get isbns {
    final identified = {
      for (final node in meta)
        if (node.getAttribute('property') == 'identifier-type' &&
            {'02', '15', 'isbn'}.contains(_opfText(node)?.toLowerCase()))
          node.getAttribute('refines'),
    };
    return dc('identifier').where((node) {
      final value = _opfText(node);
      return node
                  .getAttribute('scheme', namespace: _opfNamespace)
                  ?.toUpperCase() ==
              'ISBN' ||
          value?.toLowerCase().startsWith('urn:isbn:') == true ||
          (node.getAttribute('id') != null &&
              identified.contains('#${node.getAttribute('id')}'));
    });
  }
}

ComicInfo? _epubComicInfo(XmlDocument package, List<ComicChapter> chapters) {
  final element = package.rootElement.childElements
      .where((e) => e.name.local == 'metadata')
      .firstOrNull;
  if (element == null)
    return chapters.isEmpty ? null : ComicInfo(chapters: chapters);
  final metadata = _OpfMetadata(element);
  final series = _epubSeries(element);
  String? field(String key) =>
      metadata.dc(key).map(_opfText).nonNulls.firstOrNull;
  final title = _opfText(metadata.mainTitle);
  final writer = metadata.names('aut');
  final artist = metadata.names('ill');
  final translator = metadata.names('trl');
  final publisher = field('publisher');
  final language = field('language');
  final summary = field('description');
  final isbn = _opfIsbn(_opfText(metadata.isbns.firstOrNull));
  final date = _opfDate(_opfText(metadata.dates.firstOrNull));
  if (chapters.isEmpty &&
      [
        title,
        writer,
        artist,
        translator,
        publisher,
        language,
        summary,
        isbn,
        date,
        series,
      ].every((value) => value == null))
    return null;
  return ComicInfo(
    title: title,
    writer: writer,
    penciller: artist,
    translator: translator,
    publisher: publisher,
    languageIso: language,
    summary: summary,
    gtin: isbn,
    releaseDate: date,
    series: series?.title,
    number: series?.number,
    chapters: chapters,
  );
}

bool _matchesEpubMetadata(ComicInfo? info, Map<String, String?> metadata) {
  final values = {
    'title': info?.title,
    'writer': info?.writer,
    'penciller': info?.penciller,
    'translator': info?.translator,
    'publisher': info?.publisher,
    'language': info?.languageIso,
    'summary': info?.summary,
    'isbn': info?.gtin,
    'releaseDate': info?.releaseDate?.toIso8601String().split('T').first,
    'seriesTitle': info?.series,
    'number': info?.number,
  };
  for (final entry in metadata.entries) {
    if (!values.containsKey(entry.key)) return false;
    var value = entry.value?.trim().replaceAll(RegExp(r'\r\n?'), '\n');
    if (entry.key == 'isbn') value = _opfIsbn(value);
    if (entry.key == 'number') value = _epubVolumeNumber(value);
    if (_credits.containsKey(entry.key) && value != null) {
      value = _creditNames(value).join('、');
    }
    if (values[entry.key] != value) return false;
  }
  return true;
}

List<String> _creditNames(String value) => value
    .split(RegExp('[;；、]')) // l10n-ignore
    .map((name) => name.trim())
    .where((name) => name.isNotEmpty)
    .toSet()
    .toList();

void _editEpubMetadata(
  _EpubPackageNavigation package,
  Map<String, String?> fields,
) {
  final root = _one(
    package.document.rootElement.findElements(
      'metadata',
      namespace: _opfNamespace,
    ),
  );
  if (root == null) {
    if (fields.isEmpty) return;
    throw ComicDocumentException(tr('EPUB 缺少有效的 OPF 元数据节点。'));
  }
  final metadata = _OpfMetadata(root);
  final uniqueId = package.document.rootElement.getAttribute(
    'unique-identifier',
  );
  final ids = EpubComicDocument._elements(
    package.document,
    '*',
  ).map((e) => e.getAttribute('id')).nonNulls.toSet();

  Never invalid() =>
      throw ComicDocumentException(tr('EPUB 资料字段无效、有歧义或会改变书籍标识，请核对后再导出。'));

  String newId(String base) {
    var id = base;
    var n = 0;
    while (!ids.add(id)) {
      id = '$base-${++n}';
    }
    return id;
  }

  XmlElement add(
    String name, {
    bool dc = false,
    Map<String, String> attributes = const {},
  }) {
    final node = _epubElement(
      name,
      prefix: dc ? 'dc' : root.name.prefix,
      attributes: {if (dc) 'xmlns:dc': _dcNamespace, ...attributes},
    );
    root.children.add(node);
    return node;
  }

  // Removing a DC element must also remove metadata that refines it.
  void remove(XmlElement node) {
    final pending = [node];
    while (pending.isNotEmpty) {
      final item = pending.removeLast();
      final id = item.getAttribute('id');
      if (id != null && id == uniqueId) invalid();
      root.children.remove(item);
      if (id != null) {
        pending.addAll(
          metadata.meta.where((m) => m.getAttribute('refines') == '#$id'),
        );
      }
    }
  }

  void setText(XmlElement node, String text) {
    if (_opfText(node) == text) return;
    if (node.childElements.isNotEmpty) invalid();
    node.innerText = text;
  }

  void update(String name, Iterable<XmlElement> nodes, String? value) {
    if (value != null) {
      setText(nodes.firstOrNull ?? add(name, dc: true), value);
    } else {
      for (final node in nodes.toList()) {
        remove(node);
      }
    }
  }

  for (final entry in fields.entries) {
    final key = entry.key;
    final value = entry.value?.trim();
    if (!epubMetadataFields.contains(key) ||
        (value != null &&
            (value.isEmpty ||
                value.length > 16384 ||
                value.runes.any(
                  (r) => r < 32 && r != 9 && r != 10 && r != 13,
                ))) ||
        (value == null && {'title', 'language'}.contains(key)))
      invalid();
    switch (key) {
      case 'title':
        setText(metadata.mainTitle ?? add('title', dc: true), value!);
      case 'language':
        if (!RegExp(r'^[a-zA-Z]{2,3}(?:-[a-zA-Z0-9]{2,8})*$').hasMatch(value!))
          invalid();
        update('language', metadata.dc('language'), value);
      case 'summary':
        update('description', metadata.dc('description'), value);
      case 'publisher':
        update('publisher', metadata.dc('publisher'), value);
      case 'releaseDate':
        if (value != null && _opfDate(value) == null) invalid();
        update('date', metadata.dates, value);
      case 'isbn':
        final isbn = _opfIsbn(value);
        final existing = metadata.isbns.toList();
        if (isbn != null && !RegExp(r'^(?:\d{9}[0-9X]|\d{13})$').hasMatch(isbn))
          invalid();
        if (existing.length > 1) invalid();
        final old = existing.firstOrNull;
        if (old != null &&
            uniqueId != null &&
            old.getAttribute('id') == uniqueId) {
          if (_opfIsbn(_opfText(old)) != isbn) invalid();
        } else if (isbn == null) {
          if (old != null) remove(old);
        } else {
          final asUrn =
              package.epub3 ||
              _opfText(old)?.toLowerCase().startsWith('urn:isbn:') == true;
          final node =
              old ??
              add(
                'identifier',
                dc: true,
                attributes: asUrn
                    ? const {}
                    : const {'xmlns:opf': _opfNamespace, 'opf:scheme': 'ISBN'},
              );
          setText(node, asUrn ? 'urn:isbn:$isbn' : isbn);
        }
      case 'writer' || 'translator' || 'penciller':
        final role = _credits[key]!;
        final old = metadata.credits(role);
        final names = value == null ? const <String>[] : _creditNames(value);
        if (value != null && names.isEmpty) invalid();
        for (final e in old.skip(names.length)) {
          remove(e);
        }
        for (final (i, name) in names.indexed) {
          if (i < old.length) {
            setText(old[i], name);
            continue;
          }
          // Stay consistent with implicit creators. Adding only one explicit
          // author would hide all the previously unqualified authors.
          if (role == 'aut' &&
              old.isNotEmpty &&
              metadata.role(old.first) == null) {
            setText(add('creator', dc: true), name);
            continue;
          }
          final id = newId('manjian-$role');
          final node = add(
            role == 'aut' ? 'creator' : 'contributor',
            dc: true,
            attributes: package.epub3
                ? {'id': id}
                : {'xmlns:opf': _opfNamespace, 'opf:role': role},
          );
          setText(node, name);
          if (package.epub3) {
            setText(
              add(
                'meta',
                attributes: {
                  'property': 'role',
                  'refines': '#$id',
                  'scheme': 'marc:relators',
                },
              ),
              role,
            );
            metadata._roles['#$id'] = role;
          }
        }
    }
  }

  if (fields.containsKey('seriesTitle') || fields.containsKey('number')) {
    final old = _epubSeries(root);
    final title = fields.containsKey('seriesTitle')
        ? fields['seriesTitle']?.trim()
        : old?.title;
    final number = fields.containsKey('number')
        ? fields['number']?.trim()
        : old?.number;
    if (number != null &&
        (title == null || !RegExp(r'^\d+(?:\.\d+)?$').hasMatch(number)))
      invalid();

    final definitions = metadata.meta
        .where(
          (e) =>
              e.getAttribute('property') == 'collection-type' &&
              _opfText(e) == 'series',
        )
        .toList();
    if (definitions.length > 1 || (definitions.isNotEmpty && old == null))
      invalid();
    final target = definitions.firstOrNull?.getAttribute('refines');
    XmlElement? collection = target == null
        ? null
        : metadata.meta
              .where(
                (e) =>
                    e.getAttribute('property') == 'belongs-to-collection' &&
                    '#${e.getAttribute('id')}' == target,
              )
              .singleOrNull;
    if (target != null && collection == null) invalid();
    if (package.epub3 && title != null) {
      if (collection == null) {
        final id = newId('manjian-series');
        collection = add(
          'meta',
          attributes: {'property': 'belongs-to-collection', 'id': id},
        );
        setText(
          add(
            'meta',
            attributes: {'property': 'collection-type', 'refines': '#$id'},
          ),
          'series',
        );
      }
      setText(collection, title);
      final ref = '#${collection.getAttribute('id')}';
      final position = _one(
        metadata.meta.where(
          (e) =>
              e.getAttribute('property') == 'group-position' &&
              e.getAttribute('refines') == ref,
        ),
      );
      if (number != null) {
        setText(
          position ??
              add(
                'meta',
                attributes: {'property': 'group-position', 'refines': ref},
              ),
          number,
        );
      } else if (position != null) {
        remove(position);
      }
    } else if (collection != null && title == null) {
      remove(collection);
    }
    for (final entry in {
      'calibre:series': title,
      'calibre:series_index': number,
    }.entries) {
      final legacy = _one(
        metadata.meta.where((e) => e.getAttribute('name') == entry.key),
      );
      if (entry.value == null) {
        if (legacy != null) remove(legacy);
      } else if (!package.epub3 || legacy != null) {
        (legacy ?? add('meta', attributes: {'name': entry.key})).setAttribute(
          'content',
          entry.value!,
        );
      }
    }
  }

  if (package.epub3) {
    final modified = _one(
      metadata.meta.where(
        (e) =>
            e.getAttribute('property') == 'dcterms:modified' &&
            e.getAttribute('refines') == null,
      ),
    );
    setText(
      modified ?? add('meta', attributes: {'property': 'dcterms:modified'}),
      '${DateTime.now().toUtc().toIso8601String().split('.').first}Z',
    );
  }
  if (!_matchesEpubMetadata(_epubComicInfo(package.document, const []), fields))
    invalid();
}
