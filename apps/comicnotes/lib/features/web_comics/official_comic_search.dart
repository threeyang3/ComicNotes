part of 'official_comic_reader.dart';

// Use the same anonymous JSON endpoint and page size as the site's search form.
Future<_HomeContents> _copySearchPage(
  WebComicHttp http,
  Uri page, {
  required OfficialComicSite site,
}) async {
  final query = page.queryParameters['q'] ?? '';
  final type = page.queryParameters['q_type'] ?? '';
  final number = (int.tryParse(page.queryParameters['page'] ?? '1') ?? 1).clamp(
    1,
    10000,
  );
  const size = 12;
  final offset = (number - 1) * size;
  final response = await http.read(
    page
        .replace(
          path: '/api/kb/web/searchcl/comics',
          queryParameters: {
            'q': query,
            'q_type': type,
            'platform': '2',
            'limit': '$size',
            'offset': '$offset',
          },
        )
        .toString(),
    limit: 512 * 1024,
  );
  if (response.status != 200) {
    throw ComicDocumentException(
      trf('网站搜索返回 HTTP {status}，请稍后重试。', {'status': response.status}),
    );
  }
  final json = jsonDecode(utf8.decode(response.bytes));
  if (json case {
    'code': 200,
    'results': {
      'list': final List items,
      'total': final int total,
      'offset': final int returned,
    },
  } when returned == offset && total >= 0) {
    final books = <_HomeBook>[];
    for (final item in items) {
      if (item case {'path_word': final String id, 'name': final String title}
          when id.isNotEmpty &&
              !id.contains('/') &&
              id != '.' &&
              id != '..' &&
              title.isNotEmpty) {
        final cover = Uri.tryParse(item['cover'] as String? ?? '');
        final authors = [
          for (final author in item['author'] as List? ?? const [])
            if (author case {'name': final String name}) name,
        ];
        final credit = authors.join('、');
        books.add((
          title: title,
          url: site.work(id),
          author: credit,
          subtitle: credit,
          cover: cover != null && site.acceptsCover(cover) ? cover : null,
        ));
      }
    }
    if (books.isEmpty && total > offset) throw const FormatException();
    final search = page.replace(queryParameters: {'q': query, 'q_type': type});
    final pages = (total + size - 1) ~/ size;
    final numbers = {
      1,
      for (var i = number - 2; i <= number + 2; i++)
        if (i > 0 && i <= pages) i,
      pages,
    }.toList()..sort();
    return _HomeContents(
      page,
      [
        (
          title: trf('“{query}” 的搜索结果（{total}）', {
            'query': query,
            'total': total,
          }),
          more: null,
          books: books,
        ),
      ],
      [
        for (final filter in {
          '': '全部',
          'name': '名称',
          'author': '作者',
          'local': tr('汉化组'),
        }.entries)
          (
            label: filter.value,
            url: search.replace(
              queryParameters: {'q': query, 'q_type': filter.key},
            ),
          ),
      ],
      search,
      'q',
      tr('搜索作品'),
      [
        if (pages > 1)
          for (final i in numbers)
            (id: '$i', active: i == number, disabled: false),
      ],
      const {},
    );
  }
  throw FormatException(tr('网站搜索响应无效。'));
}
