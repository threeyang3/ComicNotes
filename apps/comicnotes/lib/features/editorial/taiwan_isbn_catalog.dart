import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:html/parser.dart' as html;

import 'online_metadata_match.dart';

final taiwanIsbnHome = Uri.https('isbn.ncl.edu.tw', '/NEW_ISBNNet/');
const _searchPath = '/NEW_ISBNNet/H30_SearchBooks.php';
const _resultsPath = '/NEW_ISBNNet/main_DisplayResults.php';
const _recordPath = '/NEW_ISBNNet/main_DisplayRecord.php';

/// The official public book search uses a transient session and form token.
/// Only the three book-search routes and their landing page belong to it.
bool isTaiwanIsbnSearchUri(Uri uri) =>
    uri.scheme == 'https' &&
    uri.host == taiwanIsbnHome.host &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    const {
      '/NEW_ISBNNet/',
      _searchPath,
      _resultsPath,
      _recordPath,
    }.contains(uri.path);

typedef TaiwanIsbnFetch = Future<String> Function(Uri uri, {String? form});

Future<List<OnlineMetadataCandidate>> searchTaiwanIsbn(
  String query,
  TaiwanIsbnFetch fetch, {
  int? volume,
}) async {
  final formPage = html.parse(await fetch(taiwanIsbnHome));
  final token = formPage
      .querySelector('form#F1 input[name="csrftoken"]')
      ?.attributes['value'];
  if (token == null || token.isEmpty) {
    throw FormatException(tr('台湾 ISBN 站暂未提供书目查询表单。'));
  }
  final isbn = normalizeOnlineIsbn(query);
  final fields = {
    'FO_SearchField0': isbn == null ? 'Title' : 'ISBN',
    'FO_SearchValue0': isbn ?? query,
    'FB_clicked': 'FB_開始查詢', // l10n-ignore
    'FB_pageSID': 'Simple',
    'FO_Match': '2',
    'FO_每頁筆數': '10', // l10n-ignore
    'FO_目前頁數': '1', // l10n-ignore
    'FO_資料排序': 'PubMonth_Pre DESC', // l10n-ignore
    'FB_ListOri': '',
    'csrftoken': token,
  };
  final search = taiwanIsbnHome.replace(
    path: _searchPath,
    queryParameters: {'Pact': 'DisplayAll4Simple'},
  );
  final target = isbn == null && volume != null && volume > 0 ? volume : null;
  final candidates = <String, OnlineMetadataCandidate>{};
  final titleKey = _titleKey(query);
  bool hasTarget() => candidates.values.any(
    (record) =>
        int.tryParse(record.volume) == target &&
        _titleKey(record.title) == titleKey,
  );

  Future<void> readDetails(
    List<({Uri uri, String title})> rows, {
    int limit = 5,
  }) async {
    // The list omits ISBN and often the volume. Prioritize the requested
    // series, then verify the volume on each detail record.
    if (target != null) {
      int priority(String title) {
        final explicit = _titleVolume.firstMatch(title);
        if (explicit != null &&
            _titleKey(title.substring(0, explicit.start)) == titleKey &&
            int.tryParse(_asciiDigits(explicit[1]!)) == target) {
          return 0;
        }
        return _titleKey(title) == titleKey ? 1 : 2;
      }

      rows = [
        for (final rank in [0, 1, 2])
          ...rows.where((row) => priority(row.title) == rank),
      ];
    }
    for (final row in rows.take(limit)) {
      for (final candidate in parseTaiwanIsbnRecord(await fetch(row.uri))) {
        if (isbn == null || candidate.isbn == isbn) {
          candidates.putIfAbsent(candidate.isbn, () => candidate);
        }
      }
      if ((isbn != null && candidates.isNotEmpty) ||
          (target != null && hasTarget())) {
        break;
      }
    }
  }

  Future<List<({Uri uri, String title})>> findRows(
    Uri uri,
    Map<String, String> form,
  ) async {
    final page = await fetch(uri, form: Uri(queryParameters: form).query);
    return _resultRows(page);
  }

  var rows = await findRows(search, fields);
  if (target != null && target <= 10 && rows.isNotEmpty) {
    // Sorting is a separate action on the results form. Sending ASC with
    // the initial search still returns newest first.
    final results = taiwanIsbnHome.replace(
      path: _resultsPath,
      queryParameters: {'Pact': 'DisplayAll4Simple'},
    );
    final oldest = await findRows(results, {
      ...fields,
      'FB_clicked': 'FB_資料排序', // l10n-ignore
      'FO_資料排序': 'PubMonth_Pre ASC', // l10n-ignore
    });
    // Detail links are relative to the current result set.
    await readDetails(oldest, limit: 10);
    if (!hasTarget()) rows = await findRows(search, fields);
  }
  if (target == null || !hasTarget()) await readDetails(rows);
  if (target != null && target > 10 && !hasTarget()) {
    final numbered = await findRows(search, {
      ...fields,
      'FO_SearchValue0': '$query $target',
    });
    await readDetails(numbered);
  }
  final values = candidates.values;
  return [
    if (target != null)
      ...values.where((record) => int.tryParse(record.volume) == target),
    ...values.where(
      (record) => target == null || int.tryParse(record.volume) != target,
    ),
  ].take(15).toList(growable: false);
}

List<({Uri uri, String title})> _resultRows(String content) {
  final page = html.parse(content);
  final result = page.querySelector('#ResultBox');
  if (result == null) {
    final noResults = RegExp(r'找到\s*0\s*筆'); // l10n-ignore
    if (page
        .querySelectorAll('.text-right-ISBN')
        .any((summary) => noResults.hasMatch(summary.text))) {
      return [];
    }
    throw FormatException(tr('台湾 ISBN 站暂未返回书目结果。'));
  }
  final rows = <Uri, String>{};
  for (final link in result.querySelectorAll(
    'table.table-searchbooks td[data-th="書名"] a[href]', // l10n-ignore
  )) {
    final uri = taiwanIsbnHome.resolve(link.attributes['href']!);
    if (isTaiwanIsbnSearchUri(uri) &&
        uri.path == _recordPath &&
        uri.queryParameters['Pact'] == 'init' &&
        (int.tryParse(uri.queryParameters['Pstart'] ?? '') ?? 0) > 0) {
      rows.putIfAbsent(uri, () => link.text.trim());
    }
  }
  return [for (final row in rows.entries) (uri: row.key, title: row.value)];
}

final _markedVolume = RegExp(r'第\s*([0-9０-９]+)\s*[冊册卷巻]'); // l10n-ignore
final _titleVolume = RegExp(r'(?:[.．]\s*|\s+)([0-9０-９]+)$');

String _asciiDigits(String text) => String.fromCharCodes(
  text.runes.map(
    (rune) => rune >= 0xff10 && rune <= 0xff19 ? rune - 0xfee0 : rune,
  ),
);

String _titleKey(String text) {
  final suffix = _titleVolume.firstMatch(text);
  final title = suffix == null ? text : text.substring(0, suffix.start);
  return title.replaceAll(RegExp(r'[\s《》「」]'), '').toLowerCase();
}

List<OnlineMetadataCandidate> parseTaiwanIsbnRecord(String content) {
  final document = html.parse(content);
  String info(String label) =>
      document
          .querySelector('.table-bookinforight td[aria-label="$label"] + td')
          ?.text
          .trim() ??
      '';
  final title = info('書名'); // l10n-ignore
  final publisher = info('出版機構'); // l10n-ignore
  if (title.isEmpty || publisher.isEmpty) return const [];
  final result = <OnlineMetadataCandidate>[];
  for (final row in document.querySelectorAll('.table-bookinfo tr')) {
    String value(String label) =>
        row.querySelector('td[data-th="$label"]')?.text.trim() ?? '';
    final binding = value('ISBN(裝訂方式)'); // l10n-ignore
    final rawIsbn = RegExp(
      r'^[\dXx-]{10,17}(?=\s|[（(]|$)',
    ).stringMatch(binding);
    final isbn = normalizeOnlineIsbn(rawIsbn);
    if (isbn == null) continue;
    final volume =
        _markedVolume.firstMatch('$binding $title')?[1] ??
        _titleVolume.firstMatch(title)?[1];
    result.add(
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.taiwanIsbn,
        id: isbn,
        title: title,
        // The numbered detail URLs are only valid within the search session.
        url: taiwanIsbnHome.toString(),
        author: info('作者'), // l10n-ignore
        volume: volume == null ? '' : _asciiDigits(volume),
        isbn: isbn,
        publisher: publisher,
        publicationDate: _publicationDate(value('出版年月')), // l10n-ignore
        catalogEdition: [
          info('出版版次'), // l10n-ignore
          if (RegExp(r'[（(]([^()（）]+)[）)]').firstMatch(binding)
              case final match?)
            match[1]!,
        ].where((part) => part.isNotEmpty).join(' · '),
      ),
    );
  }
  return result;
}

String _publicationDate(String text) {
  final date = RegExp(
    r'^(\d{1,4})[/.\-](\d{1,2})(?:[/.\-](\d{1,2}))?$',
  ).firstMatch(text.trim());
  if (date == null) return '';
  var year = int.parse(date[1]!);
  if (date[1]!.length < 4) year += 1911;
  final month = int.parse(date[2]!);
  final day = int.tryParse(date[3] ?? '');
  if (year < 1 || month < 1 || month > 12) return '';
  final prefix =
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';
  if (day == null || day == 0) return prefix;
  final complete = '$prefix-${day.toString().padLeft(2, '0')}';
  return isCompleteOnlineDate(complete) ? complete : '';
}
