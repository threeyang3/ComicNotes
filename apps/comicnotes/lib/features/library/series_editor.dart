import 'series_cover.dart';
import 'publication_status.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

Future<bool> editSeries(
  BuildContext context,
  LibraryCatalog catalog,
  Series series, {
  Uri? onlineCover,
  bool? showPublicationStatus,
}) async {
  final summary = catalog.seriesSummaries.firstWhere(
    (summary) => summary.series.id == series.id,
  );
  final canEditStatus = showPublicationStatus ?? summary.hasPublicationStatus;
  final currentCover = seriesCoverDocumentId(series.coverUri);
  final entries = [
    ...summary.publications,
    if (!summary.publications.any(
      (entry) => entry.document.id.value == currentCover,
    ))
      ...summary.documents.where(
        (entry) => entry.document.id.value == currentCover,
      ),
  ];
  if (onlineCover?.scheme != 'file') onlineCover = null;
  final customCover =
      series.coverUri?.scheme == 'file' && series.coverUri != onlineCover
      ? series.coverUri
      : null;
  var selectedCover = entries.any((e) => e.document.id.value == currentCover)
      ? currentCover!
      : customCover != null
      ? 'custom'
      : series.coverUri?.scheme == 'file'
      ? 'online'
      : '';
  var publicationStatus = series.publicationStatus;
  PublicationStatus editedStatus() =>
      publicationStatus == series.publicationStatus
      ? catalog.findSeries(series.id)?.publicationStatus ?? publicationStatus
      : publicationStatus;
  Uri? coverUri() => selectedCover.isEmpty
      ? null
      : selectedCover == 'online'
      ? onlineCover
      : selectedCover == 'custom'
      ? customCover
      : seriesCoverUri(selectedCover);
  String? editedDescription(String? input) {
    final text = input?.trim() ?? '';
    if (text == (series.description?.trim() ?? '')) {
      return catalog.findSeries(series.id)?.description;
    }
    return text.isEmpty ? null : text;
  }

  String? editedOriginalTitle(String? input) {
    final text = input?.trim() ?? '';
    if (text == (series.originalTitle?.trim() ?? '')) {
      return catalog.findSeries(series.id)?.originalTitle;
    }
    return text.isEmpty ? null : text;
  }

  if (CNNativeForms.available) {
    final values = await CNNativeForms.show(
      title: '编辑系列',
      fields: [
        {
          'id': 'name',
          'label': '系列名称',
          'value': series.title,
          'required': true,
        },
        {
          'id': 'originalTitle',
          'label': '原文名',
          'value': series.originalTitle ?? '',
        },
        {'id': 'author', 'label': '作者', 'value': series.author ?? ''},
        if (canEditStatus)
          {
            'id': 'publicationStatus',
            'label': '连载状态',
            'value': publicationStatus.name,
            'options': [
              for (final status in PublicationStatus.values)
                {'value': status.name, 'label': status.label},
            ],
          },
        {
          'id': 'description',
          'label': '简介',
          'value': series.description ?? '',
          'multiline': true,
        },
        {
          'id': 'cover',
          'label': '系列封面',
          'value': selectedCover,
          'options': [
            {'value': '', 'label': '自动（按卷册顺序）'},
            if (onlineCover != null) {'value': 'online', 'label': '当前在线资料封面'},
            if (customCover != null) {'value': 'custom', 'label': '当前自定义封面'},
            for (final entry in entries)
              {
                'value': entry.document.id.value,
                'label': entry.publication.title,
              },
          ],
        },
      ],
    );
    if (values == null || !context.mounted) return false;
    selectedCover = values['cover'] as String? ?? selectedCover;
    if (canEditStatus) {
      publicationStatus = PublicationStatus.fromName(
        values['publicationStatus'] ?? publicationStatus.name,
      );
    }
    catalog.saveSeries(
      Series(
        id: series.id,
        title: values['name'] as String,
        author: values['author'] as String?,
        description: editedDescription(values['description'] as String?),
        sortTitle: series.sortTitle,
        originalTitle: editedOriginalTitle(values['originalTitle'] as String?),
        coverUri: coverUri(),
        publicationStatus: editedStatus(),
        createdAt: series.createdAt,
      ),
    );
    return true;
  }
  final name = TextEditingController(text: series.title);
  final originalTitle = TextEditingController(text: series.originalTitle);
  final author = TextEditingController(text: series.author);
  final description = TextEditingController(text: series.description);
  final form = GlobalKey<FormState>();
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => CNDialog(
      title: const Text('编辑系列'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '系列名称'),
                  validator: (v) =>
                      v == null || v.trim().isEmpty ? '请输入系列名称' : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: originalTitle,
                  decoration: const InputDecoration(labelText: '原文名（可选）'),
                ),
                const SizedBox(height: 14),
                CNDropdownButtonFormField<String>(
                  initialValue: selectedCover,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '系列封面'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('自动（按卷册顺序）')),
                    if (onlineCover != null)
                      const DropdownMenuItem(
                        value: 'online',
                        child: Text('当前在线资料封面'),
                      ),
                    if (customCover != null)
                      const DropdownMenuItem(
                        value: 'custom',
                        child: Text('当前自定义封面'),
                      ),
                    for (final entry in entries)
                      DropdownMenuItem(
                        value: entry.document.id.value,
                        child: Text(
                          entry.publication.title,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) => selectedCover = value ?? '',
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: author,
                  decoration: const InputDecoration(labelText: '作者（可选）'),
                ),
                if (canEditStatus) ...[
                  const SizedBox(height: 14),
                  CNDropdownButtonFormField<PublicationStatus>(
                    key: const ValueKey('series-publication-status'),
                    initialValue: publicationStatus,
                    decoration: const InputDecoration(labelText: '连载状态'),
                    items: [
                      for (final status in PublicationStatus.values)
                        DropdownMenuItem(
                          value: status,
                          child: Text(status.label),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) publicationStatus = value;
                    },
                  ),
                ],
                const SizedBox(height: 14),
                TextFormField(
                  controller: description,
                  minLines: 3,
                  maxLines: 5,
                  decoration: const InputDecoration(labelText: '简介（可选）'),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () {
            if (!form.currentState!.validate()) return;
            catalog.saveSeries(
              Series(
                id: series.id,
                title: name.text.trim(),
                author: author.text.trim().isEmpty ? null : author.text.trim(),
                description: editedDescription(description.text),
                sortTitle: series.sortTitle,
                originalTitle: editedOriginalTitle(originalTitle.text),
                coverUri: coverUri(),
                publicationStatus: editedStatus(),
                createdAt: series.createdAt,
              ),
            );
            Navigator.pop(context, true);
          },
          child: const Text('保存'),
        ),
      ],
    ),
  );
  // Wait for the dialog's reverse animation before disposing field controllers.
  await Future<void>.delayed(const Duration(milliseconds: 250));
  name.dispose();
  originalTitle.dispose();
  author.dispose();
  description.dispose();
  return saved ?? false;
}

Map<SeriesId, String> seriesTargetLabels(List<Series> choices) {
  final counts = <String, int>{};
  for (final series in choices) {
    counts.update(series.title, (count) => count + 1, ifAbsent: () => 1);
  }
  final labels = <SeriesId, String>{};
  final used = <String>{...counts.keys, '新建系列…'};
  for (final series in choices) {
    if (counts[series.title] == 1) {
      labels[series.id] = series.title;
      continue;
    }
    final author = series.author?.trim();
    final base =
        '${series.title} · ${author == null || author.isEmpty ? '作者未填写' : author}';
    var label = base;
    var suffix = 2;
    while (!used.add(label)) {
      label = '$base ($suffix)';
      suffix++;
    }
    labels[series.id] = label;
  }
  return labels;
}

Future<bool> moveToSeries(
  BuildContext context,
  LibraryCatalog catalog,
  LibraryEntry entry, {
  bool Function(SeriesId)? isSeriesVisible,
}) async {
  if (isSeriesVisible?.call(entry.series.id) == false) return false;
  final choices = catalog.seriesSummaries
      .map((s) => s.series)
      .where((series) => isSeriesVisible?.call(series.id) ?? true)
      .toList();
  final labels = seriesTargetLabels(choices);
  if (CNNativeForms.available) {
    final values = await const MethodChannel('comicnotes/series-editor')
        .invokeMapMethod<String, dynamic>('move', {
          'current': entry.series.id.value,
          'title': entry.publication.title,
          'series': [
            for (final series in choices)
              {'id': series.id.value, 'title': labels[series.id]!},
          ],
        });
    if (values == null || !context.mounted) return false;
    final id = values['id'] as String;
    final target = id.isEmpty
        ? Series(
            id: SeriesId(generateUuidV4()),
            title: values['name'] as String,
          )
        : choices.firstWhere((s) => s.id.value == id);
    if (isSeriesVisible?.call(entry.series.id) == false ||
        (id.isNotEmpty && isSeriesVisible?.call(target.id) == false)) {
      return false;
    }
    catalog.movePublication(entry.publication.id, target);
    return true;
  }
  var selected = entry.series.id.value;
  final name = TextEditingController();
  final form = GlobalKey<FormState>();
  final saved = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => CNDialog(
        title: const Text('更改所属系列'),
        content: SizedBox(
          width: 420,
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(entry.publication.title),
                const SizedBox(height: 16),
                CNDropdownButtonFormField<String>(
                  initialValue: selected,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: '系列'),
                  items: [
                    for (final s in choices)
                      DropdownMenuItem(
                        value: s.id.value,
                        child: Text(
                          labels[s.id]!,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    const DropdownMenuItem(value: '', child: Text('新建系列…')),
                  ],
                  onChanged: (value) => setState(() => selected = value!),
                ),
                if (selected.isEmpty) ...[
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: name,
                    decoration: const InputDecoration(labelText: '新系列名称'),
                    validator: (v) =>
                        v == null || v.trim().isEmpty ? '请输入系列名称' : null,
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              final target = selected.isEmpty
                  ? Series(
                      id: SeriesId(generateUuidV4()),
                      title: name.text.trim(),
                    )
                  : choices.firstWhere((s) => s.id.value == selected);
              if (isSeriesVisible?.call(entry.series.id) == false ||
                  (selected.isNotEmpty &&
                      isSeriesVisible?.call(target.id) == false)) {
                Navigator.pop(context, false);
                return;
              }
              catalog.movePublication(entry.publication.id, target);
              Navigator.pop(context, true);
            },
            child: const Text('移动'),
          ),
        ],
      ),
    ),
  );
  await Future<void>.delayed(const Duration(milliseconds: 250));
  name.dispose();
  return saved ?? false;
}
