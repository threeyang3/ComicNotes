enum LibraryListColumn {
  title('书名', '漫笺漫画'),
  author('作者', '示例作者'),
  publicationStatus('连载状态', '连载中'),
  volumes('库内卷数', '12'),
  recentPosition('最近读到', '第 5 卷 · 10%'),
  progress('进度', '60%', {'百分比': '60'}),
  localFiles('本机文件', '3 / 12', {'本机数': '3', '总数': '12'}),
  tags('题材', '冒险、奇幻'),
  edition('版本', '日文版'),
  format('格式', 'CBZ'),
  file('文件', '已下载'),
  relatedLinks('相关链接', '');

  const LibraryListColumn(
    this.label,
    this.sampleValue, [
    this.sampleFields = const {},
  ]);
  final String label;
  final String sampleValue;
  final Map<String, String> sampleFields;

  String get seriesLabel => this == progress ? '系列进度' : label;

  bool get showAutomatically => this != format;

  List<String> get tokens => [
    '{值}',
    for (final field in sampleFields.keys) '{$field}',
  ];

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
      if (field == '值') return value;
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
