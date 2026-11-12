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
  TaiwanIsbnFetch fetch,
) async {
  final formPage = html.parse(await fetch(taiwanIsbnHome));
  final token = formPage
      .querySelector('form#F1 input[name="csrftoken"]')
      ?.attributes['value'];
  if (token == null || token.isEmpty) {
    throw const FormatException('台湾 ISBN 站暂未提供书目查询表单。');
  }
  final isbn = normalizeOnlineIsbn(query);
  final fields = {
    'FO_SearchField0': isbn == null ? 'Title' : 'ISBN',
    'FO_SearchValue0': isbn ?? query,
    'FB_clicked': 'FB_開始查詢',
    'FB_pageSID': 'Simple',
    'FO_Match': '2',
    'FO_每頁筆數': '5',
    'FO_目前頁數': '1',
    'FO_資料排序': 'PubMonth_Pre DESC',
    'FB_ListOri': '',
    'csrftoken': token,
  };
  final search = taiwanIsbnHome.replace(
    path: _searchPath,
    queryParameters: {'Pact': 'DisplayAll4Simple'},
  );
  final page = html.parse(
    await fetch(search, form: Uri(queryParameters: fields).query),
  );
  final result = page.querySelector('#ResultBox');
  if (result == null) {
    final noResults = RegExp(r'找到\s*0\s*筆');
    if (page
        .querySelectorAll('.text-right-ISBN')
        .any((summary) => noResults.hasMatch(summary.text))) {
      return const [];
    }
    throw const FormatException('台湾 ISBN 站暂未返回书目结果。');
  }
  final paths = <Uri>{};
  for (final link in result.querySelectorAll(
    'table.table-searchbooks td[data-th="書名"] a[href]',
  )) {
    final uri = taiwanIsbnHome.resolve(link.attributes['href']!);
    if (isTaiwanIsbnSearchUri(uri) &&
        uri.path == _recordPath &&
        uri.queryParameters['Pact'] == 'init' &&
        (int.tryParse(uri.queryParameters['Pstart'] ?? '') ?? 0) > 0) {
      paths.add(uri);
    }
  }

  // The list omits ISBN and volume information. Read only the first page's
  // bounded set of detail records; each row on a detail page is one edition.
  final candidates = <String, OnlineMetadataCandidate>{};
  for (final uri in paths.take(5)) {
    for (final candidate in parseTaiwanIsbnRecord(await fetch(uri))) {
      if (isbn == null || candidate.isbn == isbn) {
        candidates.putIfAbsent(candidate.isbn, () => candidate);
      }
    }
    if (isbn != null && candidates.isNotEmpty) break;
  }
  return candidates.values.take(15).toList(growable: false);
}

List<OnlineMetadataCandidate> parseTaiwanIsbnRecord(String content) {
  final document = html.parse(content);
  String info(String label) =>
      document
          .querySelector('.table-bookinforight td[aria-label="$label"] + td')
          ?.text
          .trim() ??
      '';
  final title = info('書名');
  final publisher = info('出版機構');
  if (title.isEmpty || publisher.isEmpty) return const [];
  final result = <OnlineMetadataCandidate>[];
  for (final row in document.querySelectorAll('.table-bookinfo tr')) {
    String value(String label) =>
        row.querySelector('td[data-th="$label"]')?.text.trim() ?? '';
    final binding = value('ISBN(裝訂方式)');
    final rawIsbn = RegExp(
      r'^[\dXx-]{10,17}(?=\s|[（(]|$)',
    ).stringMatch(binding);
    final isbn = normalizeOnlineIsbn(rawIsbn);
    if (isbn == null) continue;
    final volume = RegExp(
      r'第\s*([0-9０-９]+)\s*[冊册卷巻]',
    ).firstMatch('$binding $title')?[1];
    result.add(
      OnlineMetadataCandidate(
        source: OnlineMetadataSource.taiwanIsbn,
        id: isbn,
        title: title,
        // The numbered detail URLs are only valid within the search session.
        url: taiwanIsbnHome.toString(),
        author: info('作者'),
        volume: volume == null
            ? ''
            : String.fromCharCodes(
                volume.runes.map(
                  (rune) =>
                      rune >= 0xff10 && rune <= 0xff19 ? rune - 0xfee0 : rune,
                ),
              ),
        isbn: isbn,
        publisher: publisher,
        publicationDate: _publicationDate(value('出版年月')),
        catalogEdition: [
          info('出版版次'),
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
