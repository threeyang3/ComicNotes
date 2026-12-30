import 'package:comicnotes_l10n/comicnotes_l10n.dart';

enum LibraryListColumn {
  title('书名', '漫笺漫画'),
  author('作者', '示例作者'),
  publicationStatus('连载状态', '连载中'),
  volumes('库内卷数', '12'),
  recentPosition('最近读到', '第 5 卷 · 10%'),
  progress(
    '进度',
    '60%',
    {'百分比': '60'}, // l10n-ignore
  ),
  localFiles(
    '本机文件',
    '3 / 12',
    {'本机数': '3', '总数': '12'}, // l10n-ignore
  ),
  tags('题材', '冒险、奇幻'),
  edition('版本', '日文版'),
  format('格式', 'CBZ'),
  file('文件', '已下载'),
  relatedLinks('相关链接', '');

  const LibraryListColumn(
    this._label,
    this._sampleValue, [
    this.sampleFields = const {},
  ]);
  final String _label;
  final String _sampleValue;
  final Map<String, String> sampleFields;

  String get label => tr(_label);
  String get sampleValue => tr(_sampleValue);

  String get seriesLabel => this == progress ? tr('系列进度') : label;

  bool get showAutomatically => this != format;

  List<String> get tokens => [
    '{值}', // l10n-ignore
    for (final field in sampleFields.keys) '{$field}',
  ];

  // These are persisted template tokens. Translate their explanation only.
  String get tokenHelp => !AppLocale.isJapanese
      ? tokens.join('、')
      : [
          for (final token in tokens)
            switch (token) {
              '{值}' => '$token（${tr('栏目值')}）', // l10n-ignore
              '{百分比}' => '$token（${tr('进度百分比')}）', // l10n-ignore
              '{本机数}' => '$token（${tr('本机数量')}）', // l10n-ignore
              '{总数}' => '$token（${tr('总数量')}）', // l10n-ignore
              _ => token,
            },
        ].join('、');

  String formatValue(
    String value,
    String? template, {
    Map<String, String> fields = const {},
  }) {
    if (template == null || template.trim().isEmpty) return value;
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed == '—') return value;
    return template.replaceAllMapped(_fieldToken, (match) {
      final field = match[1];
      if (field == '值') return value; // l10n-ignore
      return sampleFields.containsKey(field)
          ? fields[field] ?? match[0]!
          : match[0]!;
    });
  }

  static final _fieldToken = RegExp(r'\{([^{}]+)\}');

  static const series = [
    publicationStatus,
    relatedLinks,
    author,
    volumes,
    recentPosition,
    progress,
    localFiles,
    tags,
  ];
  static const singleBook = [
    publicationStatus,
    relatedLinks,
    author,
    edition,
    format,
    progress,
    file,
  ];

  static List<LibraryListColumn> ordered(
    Iterable<LibraryListColumn> defaults,
    List<String> order,
  ) {
    final remaining = {for (final column in defaults) column.name: column};
    return [for (final id in order) ?remaining.remove(id), ...remaining.values];
  }
}
