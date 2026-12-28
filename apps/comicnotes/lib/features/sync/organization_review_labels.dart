part of 'drive_conflict_dialog.dart';

String? _reviewHint(OrganizationConflict conflict) =>
    switch ((conflict.table, conflict.field)) {
      ('document_publications', 'links') => tr(
        '按文件内容核对作品和卷号。选择后，文件会归入所列卷册，原文件会保留。',
      ),
      ('document_editions', 'manual') => tr(
        '选「手动指定版别」可防止自动识别覆盖你的标注。选「自动识别版别」允许以后自动更新。',
      ),
      ('document_editions', 'label') => tr('选择要显示的版别名称或备注。版别识别方式可以单独选择。'),
      ('documents', 'title') => tr('选择书库中显示的文件标题。磁盘上的文件名不会改变。'),
      _ => null,
    };

String _organizationFieldLabel(OrganizationConflict conflict) {
  final table =
      {
        'series': tr('作品'),
        'publications': tr('卷册'),
        'series_remarks': tr('系列备注'),
        'publication_remarks': tr('卷册备注'),
        'documents': tr('文件'),
        'document_editions': tr('版别'),
        'shelves': tr('书架'),
        'shelf_series': tr('书架中的作品'),
        'shelf_documents': tr('书架中的单本'),
        'shelf_exclusions': tr('书架排除项'),
        'want_to_read_series': tr('欲读清单'),
        'series_related_links': tr('系列网页书签'),
        'series_metadata': tr('Bangumi 资料'),
        'series_wikipedia_publication': tr('出版参考'),
        'series_field_locks': tr('人工保护'),
        'series_aliases': tr('系列别名'),
        'document_publications': tr('文件归属'),
      }[conflict.table] ??
      conflict.table;
  final field =
      {
        'exists': tr('收录状态'),
        'title': tr('标题'),
        'author': tr('作者'),
        'description': tr('简介'),
        'body': tr('正文'),
        'sort_title': tr('排序名'),
        'original_title': tr('原名'),
        'cover_uri': tr('封面选择'),
        'publication_status': tr('连载状态'),
        'sort_order': tr('排序'),
        'number': tr('卷号'),
        'series_id': tr('所属作品'),
        'type': tr('类型'),
        'release_date': tr('发行日期'),
        'label': tr('名称或备注'),
        'manual': tr('版别识别方式'),
        'created_at': tr('创建时间'),
        'updated_at': tr('更新时间'),
        'url': tr('网址'),
        'position': tr('顺序'),
        'data': tr('资料快照'),
        'links': tr('卷册关联'),
      }[conflict.field] ??
      conflict.field;
  return switch (conflict.field) {
    'links' => tr('文件归属 · 关联卷册'),
    'manual' => field,
    _ => '$table · $field',
  };
}

String _shortReview(String value, [int limit = 85]) {
  final line = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.characters.length > limit
      ? '${line.characters.take(limit)}…'
      : line;
}

String _publicationType(String value) => switch (value) {
  'volume' => tr('卷册'),
  'chapter' => tr('章节'),
  'special' => tr('特别篇'),
  'fanbook' => tr('公式书'),
  'artbook' => tr('画集'),
  _ => tr('其他'),
};

String _reviewDate(String text) {
  final parsed = DateTime.tryParse(text);
  if (parsed == null || text.length <= 10) return text;
  return parsed.toLocal().toString().replaceFirst(RegExp(r'\.000$'), '');
}

String _metadataSummary(String value) {
  final data = jsonDecode(value) as Map<String, dynamic>;
  final lines = <String>{};
  for (final name in [
    'userLabel',
    'title',
    'name_cn',
    'name',
    'author',
    'publisher',
    'releaseDate',
    'url',
    'revision',
    'fetchedAt',
    'summary',
  ]) {
    final item = data[name];
    if (item == null || item == '' || item is Map || item is List) continue;
    lines.add(switch (name) {
      'revision' => trf('修订号 {number}', {'number': item}),
      'fetchedAt' => trf('获取时间 {time}', {'time': _reviewDate('$item')}),
      _ => '$item',
    });
  }
  return lines.isEmpty ? tr('暂无可比较的书目信息') : lines.join('\n');
}

extension _ReviewLabels on OrganizationConflictContext {
  String _book(String id) =>
      [series[id] ?? tr('未找到对应作品'), ?authors[id]].join(' · ');

  String _volume(String id) {
    final pub = publications[id];
    if (pub == null) return tr('未找到对应卷册');
    final number = pub.number;
    final title = pub.title.trim();
    final ordinal = switch (pub.type) {
      'volume' when number != null => trf('第 {number} 卷', {'number': number}),
      'chapter' when number != null => trf('第 {number} 话', {'number': number}),
      _ => _publicationType(pub.type),
    };
    final showOrdinal =
        number != null &&
        !title.replaceAll(' ', '').contains(ordinal.replaceAll(' ', ''));
    return [
      _book(pub.seriesId),
      if (title.isEmpty || showOrdinal) ordinal,
      if (title.isNotEmpty) title,
      if (pub.releaseDate case final date?) _reviewDate(date).split(' ').first,
    ].join(' · ');
  }

  String _docTitle(String id) {
    final doc = documents[id];
    if (doc == null) return tr('未找到对应文件');
    return {
      for (final pair in doc.links) _volume(pair[0] as String),
      if (doc.links.isEmpty) doc.title ?? _filename(doc) ?? tr('未关联卷册的文件'),
    }.join('、');
  }

  String? _filename(ReviewDocument doc) =>
      doc.filename?.split(RegExp(r'[/\\]')).last;

  String get heading => switch (subject.kind) {
    'series' => _book(subject.id),
    'publications' => _volume(subject.id),
    'documents' => _docTitle(subject.id),
    _ => shelfTitle ?? tr('未找到对应书架'),
  };

  String get caption {
    final doc = documents[subject.id];
    if (doc == null || subject.kind != 'documents') return '';
    return [
      if ((_filename(doc) ?? doc.title) case final String file
          when file.isNotEmpty && file != heading)
        file,
      doc.format.toUpperCase(),
      if (doc.pages > 0) trf('{count} 页', {'count': doc.pages}),
    ].join(' · ');
  }

  String labelFor(OrganizationConflict conflict) {
    final label = _organizationFieldLabel(conflict);
    final id = conflict.qualifier;
    if (id == null) return label;
    final suffix = switch (conflict.table) {
      'shelf_series' => _book(id),
      'shelf_documents' || 'shelf_exclusions' => _docTitle(id),
      'series_related_links' => bookmarkLabels[id],
      'series_aliases' => id,
      'series_field_locks' => {
        'title': tr('标题'),
        'author': tr('作者'),
        'cover_uri': tr('封面选择'),
        'description': tr('简介'),
        'original_title': tr('原名'),
        'publication_status': tr('连载状态'),
        'sort_title': tr('排序名'),
      }[id],
      _ => null,
    };
    return suffix == null ? label : '$label · $suffix';
  }

  String describe(OrganizationConflict conflict, Object? value) {
    if (value == null || value is String && value.trim().isEmpty) {
      return tr('清空此项');
    }
    switch (conflict.field) {
      case 'links':
        final list = value as List;
        if (list.isEmpty) return tr('解除全部卷册关联，保留原文件');
        return [
          for (final pair in list)
            trf('{name}（排序值 {order}）', {
              'name': _volume(pair[0] as String),
              'order': pair[1],
            }),
        ].join('\n');
      case 'series_id':
        return _book(value as String);
      case 'manual':
        return value == 1 ? tr('手动指定版别') : tr('自动识别版别');
      case 'type':
        return _publicationType(value as String);
      case 'number':
        if (publications[subject.id]?.type == 'chapter') {
          return trf('第 {number} 话', {'number': value});
        }
        return trf('第 {number} 卷', {'number': value});
      case 'exists':
        if (conflict.table == 'series_field_locks') {
          return value == true ? tr('保护手动修改') : tr('允许自动更新');
        }
        return value == true ? tr('保留') : tr('移除或解除关联');
      case 'publication_status':
        return switch (value) {
          'completed' => tr('已完结'),
          'ongoing' => tr('连载中'),
          _ => tr('未知'),
        };
      case 'created_at' || 'updated_at' || 'release_date':
        return _reviewDate(value as String);
      case 'data':
        return _metadataSummary(value as String);
      case 'cover_uri':
        if (organizationCoverDigest(value) != null) return tr('自定义封面');
        return trf('使用「{title}」的封面', {
          'title': _docTitle(Uri.parse(value as String).path),
        });
      default:
        return '$value';
    }
  }

  String versionLabel(OrganizationConflict conflict, int index) {
    if (inUse(conflict, index)) return tr('当前使用');
    if (conflict.values.length == 2 && inUse(conflict, 1 - index)) {
      return tr('另一版本');
    }
    return trf('候选 {index}', {'index': index + 1});
  }

  String summary(OrganizationConflict conflict) {
    final lines = <String>[];
    if (current.containsKey(conflict)) {
      final label = tr('当前使用');
      lines.add(
        '$label　${_shortReview(describe(conflict, current[conflict]))}',
      );
    }
    for (var i = 0; i < conflict.values.length; i++) {
      if (inUse(conflict, i)) continue;
      lines.add(
        '${versionLabel(conflict, i)}　${_shortReview(describe(conflict, conflict.values[i]))}',
      );
    }
    return lines.join('\n');
  }
}
