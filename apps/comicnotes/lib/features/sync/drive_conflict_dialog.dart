import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'drive_sync_report.dart';
import 'notes_sync_data.dart';

Future<void> showSyncPanelError(
  BuildContext context,
  String message, {
  required bool parentSettings,
}) async {
  if (parentSettings && CNNativeForms.available) {
    await cnAlert<void>(
      context,
      title: tr('同步与迁移'),
      message: message,
      parentSettings: true,
      actions: [CNAlertAction(value: null, label: tr('好'), isDefault: true)],
    );
  } else {
    cnShowNotice(context, CNNotice(title: message), replaceCurrent: true);
  }
}

Future<void> reviewDriveOrganizationConflicts(
  BuildContext context,
  DriveConflictResolver model, {
  required bool parentSettings,
}) async {
  final native = parentSettings && CNNativeForms.available;
  while (true) {
    if (!context.mounted) return;
    final conflicts = model.organizationConflicts;
    if (conflicts.isEmpty) return;
    final OrganizationConflict? selected;
    if (native) {
      final index = await _chooseNativeReview(
        title: tr('书库整理冲突'),
        message: tr('各设备的修改均已保留。请选择要检查的字段。'),
        items: [
          for (final conflict in conflicts)
            (
              title: _organizationFieldLabel(conflict),
              detail: conflict.objectId,
            ),
        ],
      );
      selected = index == null ? null : conflicts[index];
    } else {
      selected = await showDialog<OrganizationConflict>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(tr('书库整理冲突')),
          content: SizedBox(
            width: 500,
            height: 340,
            child: ListView(
              children: [
                Text(tr('各设备的修改均已保留。请选择要检查的字段。')),
                for (final conflict in conflicts)
                  ListTile(
                    title: Text(_organizationFieldLabel(conflict)),
                    subtitle: Text(conflict.objectId),
                    onTap: () => Navigator.pop(context, conflict),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('完成')),
            ),
          ],
        ),
      );
    }
    final conflict = selected;
    if (conflict == null || !context.mounted) return;
    final choice = native
        ? await _chooseNativeReview(
            title: _organizationFieldLabel(conflict),
            items: [
              for (var i = 0; i < conflict.values.length; i++)
                (
                  title: trf('版本 {i}', {'i': i + 1}),
                  detail: _organizationValue(conflict.values[i]),
                ),
            ],
            action: tr('采纳此版本'),
          )
        : await showDialog<int>(
            context: context,
            builder: (context) => CNDialog(
              title: Text(_organizationFieldLabel(conflict)),
              content: SizedBox(
                width: 540,
                height: 340,
                child: ListView(
                  children: [
                    for (var i = 0; i < conflict.values.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: CNSurfaceCard(
                          padding: EdgeInsets.zero,
                          child: ListTile(
                            title: SelectableText(
                              _organizationValue(conflict.values[i]),
                            ),
                            trailing: TextButton(
                              onPressed: () => Navigator.pop(context, i),
                              child: Text(tr('采纳此版本')),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(tr('返回')),
                ),
              ],
            ),
          );
    if (choice == null || !context.mounted) continue;
    try {
      model.resolveOrganizationConflict(conflict, choice);
    } on StateError {
      await showSyncPanelError(
        context,
        tr('书库记录已变更，请重新检查冲突。'),
        parentSettings: parentSettings,
      );
    }
  }
}

Future<int?> _chooseNativeReview({
  required String title,
  String? message,
  required List<({String title, String detail})> items,
  String? action,
}) async {
  late final CNNativePanel panel;
  panel = CNNativePanel(
    title: title,
    parentSettings: true,
    items: [
      if (message != null) {'label': message},
      for (var i = 0; i < items.length; i++) ...[
        {'type': 'heading', 'label': items[i].title},
        {'label': items[i].detail},
        {'type': 'button', 'id': '$i', 'label': action},
      ],
    ],
    onAction: (id, _) => panel.close(id),
  );
  final result = await panel.show();
  final index = result == null ? null : int.tryParse(result);
  return index == null || index < 0 || index >= items.length ? null : index;
}

String _organizationFieldLabel(OrganizationConflict conflict) {
  final table =
      {
        'series': '作品',
        'publications': '卷册',
        'series_remarks': tr('系列备注'),
        'publication_remarks': tr('卷册备注'),
        'documents': '文件',
        'document_editions': tr('版别'),
        'shelves': tr('书架'),
        'shelf_series': tr('书架中的作品'),
        'shelf_documents': tr('书架中的单本'),
        'shelf_exclusions': tr('书架排除项'),
        'want_to_read_series': '欲读清单',
        'series_related_links': tr('系列网页书签'),
        'series_metadata': tr('Bangumi 资料'),
        'series_wikipedia_publication': '出版参考',
        'series_field_locks': tr('人工保护'),
        'series_aliases': tr('系列别名'),
        'document_publications': tr('文件归属'),
      }[conflict.table] ??
      conflict.table;
  final field =
      {
        'exists': tr('收录状态'),
        'title': tr('标题'),
        'author': '作者',
        'description': '简介',
        'body': tr('正文'),
        'sort_title': tr('排序名'),
        'original_title': '原名',
        'cover_uri': tr('封面选择'),
        'publication_status': '连载状态',
        'sort_order': '排序',
        'number': tr('卷号'),
        'series_id': tr('所属作品'),
        'type': tr('类型'),
        'release_date': '发行日期',
        'label': tr('名称或备注'),
        'manual': tr('手动标记'),
        'url': tr('网址'),
        'position': tr('顺序'),
        'data': tr('资料快照'),
        'links': tr('卷册关联'),
      }[conflict.field] ??
      conflict.field;
  return '$table · $field';
}

String _organizationValue(Object? value) => switch (value) {
  null => tr('明确清空'),
  '' => tr('明确清空'),
  true => tr('保留'),
  false => tr('移除或解除关联'),
  _ => value.toString(),
};

Future<void> reviewDriveNoteConflicts(
  BuildContext context,
  DriveConflictResolver model, {
  required bool parentSettings,
}) async {
  final native = parentSettings && CNNativeForms.available;
  while (true) {
    if (!context.mounted) return;
    final conflicts = model.noteConflicts;
    if (conflicts.isEmpty) return;
    final NotesSyncConflict? selected;
    if (native) {
      final index = await _chooseNativeReview(
        title: tr('笔记同步冲突'),
        message: tr('选择一则笔记，查看各设备保留的版本。'),
        items: [
          for (final conflict in conflicts)
            (
              title: _noteLabel(conflict.local ?? conflict.versions.first.note),
              detail: conflict.id.value,
            ),
        ],
      );
      selected = index == null ? null : conflicts[index];
    } else {
      selected = await showDialog<NotesSyncConflict>(
        context: context,
        builder: (context) => CNDialog(
          title: Text(tr('笔记同步冲突')),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('选择一则笔记，查看各设备保留的版本。')),
                for (final conflict in conflicts)
                  ListTile(
                    title: Text(
                      _noteLabel(
                        conflict.local ?? conflict.versions.first.note,
                      ),
                    ),
                    subtitle: Text(conflict.id.value),
                    onTap: () => Navigator.pop(context, conflict),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('完成')),
            ),
          ],
        ),
      );
    }
    if (selected == null || !context.mounted) return;
    if (native) {
      await _showNativeNoteVersions(model, selected);
    } else {
      await _showNoteVersions(context, model, selected);
    }
  }
}

Future<void> _showNativeNoteVersions(
  DriveConflictResolver model,
  NotesSyncConflict conflict,
) async {
  String? content, trash, error;
  var applying = false;
  final contentVersions = conflict.contentVersions;
  final trashVersions = conflict.trashVersions;
  bool canSave() =>
      !applying &&
      (!conflict.contentConflict || content != null) &&
      (!conflict.trashConflict || trash != null);

  List<Map<String, Object?>> items() => [
    if (conflict.anchorConflict) ...[
      {'label': tr('同一笔记编号出现了不同出处。已保留各版本供核对。')},
      for (final version in conflict.versions) ...[
        {
          'type': 'heading',
          'label':
              version.note.source?.publicationTitle ??
              version.note.documentId.value,
        },
        {'label': '${version.note.pageId.value}\n${version.note.body}'},
      ],
    ] else ...[
      if (conflict.contentConflict) ...[
        for (var i = 0; i < contentVersions.length; i++) ...[
          {
            'type': 'heading',
            'label': trf('版本 {i} · {note}', {
              'i': i + 1,
              'note': _noteLabel(contentVersions[i].note),
            }),
          },
          {'label': _noteVersionDetails(contentVersions[i].note)},
        ],
        {
          'type': 'choice',
          'id': 'content',
          'label': tr('保留正文与标签'),
          'value': content ?? '',
          'enabled': !applying,
          'options': [
            {'label': tr('请选择'), 'value': ''},
            for (var i = 0; i < contentVersions.length; i++)
              {
                'label': trf('版本 {i}', {'i': i + 1}),
                'value': contentVersions[i].key,
              },
          ],
        },
      ],
      if (conflict.trashConflict)
        {
          'type': 'choice',
          'id': 'trash',
          'label': tr('保留回收站状态'),
          'value': trash ?? '',
          'enabled': !applying,
          'options': [
            {'label': tr('请选择'), 'value': ''},
            for (final version in trashVersions)
              {'label': _noteTrashLabel(version.note), 'value': version.key},
          ],
        },
      if (error != null) {'label': error},
      if (applying) {'label': tr('正在保存选择…'), 'busy': true},
      {
        'type': 'button',
        'id': 'save',
        'label': tr('保存选择'),
        'enabled': canSave(),
      },
    ],
  ];

  late final CNNativePanel panel;
  panel = CNNativePanel(
    title: _noteLabel(conflict.local ?? conflict.versions.first.note),
    parentSettings: true,
    items: items(),
    onAction: (id, value) async {
      if (applying) return;
      switch (id) {
        case 'content':
          content = value is String && value.isNotEmpty ? value : null;
          await panel.update(items());
        case 'trash':
          trash = value is String && value.isNotEmpty ? value : null;
          await panel.update(items());
        case 'save':
          if (!canSave()) return;
          applying = true;
          error = null;
          await panel.update(items());
          try {
            await model.resolveNoteConflict(
              conflict.id,
              contentSelection: content,
              trashSelection: trash,
            );
          } catch (failure) {
            error = failure is StateError
                ? failure.message
                : tr('暂时无法保存选择，请稍后重试。');
          } finally {
            applying = false;
            await panel.update(items());
          }
          if (error == null) await panel.close('saved');
      }
    },
  );
  await panel.show();
}

Future<void> _showNoteVersions(
  BuildContext context,
  DriveConflictResolver model,
  NotesSyncConflict conflict,
) async {
  String? content, trash;
  String? error;
  var applying = false;
  await showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => CNDialog(
        title: Text(_noteLabel(conflict.local ?? conflict.versions.first.note)),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (conflict.anchorConflict) ...[
                  Text(tr('同一笔记编号出现了不同出处。已保留各版本供核对。')),
                  for (final version in conflict.versions)
                    ListTile(
                      title: Text(
                        version.note.source?.publicationTitle ??
                            version.note.documentId.value,
                      ),
                      subtitle: SelectableText(
                        '${version.note.pageId.value}\n${version.note.body}',
                      ),
                    ),
                ] else ...[
                  if (conflict.contentConflict) ...[
                    Text(tr('选择要保留的正文与标签版本')),
                    RadioGroup<String>(
                      groupValue: content,
                      onChanged: (value) => refresh(() => content = value),
                      child: Column(
                        children: [
                          for (final version in conflict.contentVersions)
                            CNRadioListTile<String>(
                              value: version.key,
                              title: Text(_noteLabel(version.note)),
                              subtitle: SelectableText(
                                _noteVersionDetails(version.note),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                  if (conflict.trashConflict) ...[
                    Text(tr('选择是否保留在回收站')),
                    RadioGroup<String>(
                      groupValue: trash,
                      onChanged: (value) => refresh(() => trash = value),
                      child: Column(
                        children: [
                          for (final version in conflict.trashVersions)
                            CNRadioListTile<String>(
                              value: version.key,
                              title: Text(_noteTrashLabel(version.note)),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
                if (error case final message?) Text(message),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: applying ? null : () => Navigator.pop(context),
            child: Text(tr('返回')),
          ),
          if (!conflict.anchorConflict)
            FilledButton(
              onPressed:
                  applying ||
                      (conflict.contentConflict && content == null) ||
                      (conflict.trashConflict && trash == null)
                  ? null
                  : () async {
                      refresh(() {
                        applying = true;
                        error = null;
                      });
                      try {
                        await model.resolveNoteConflict(
                          conflict.id,
                          contentSelection: content,
                          trashSelection: trash,
                        );
                        if (context.mounted) Navigator.pop(context);
                      } catch (failure) {
                        if (context.mounted) {
                          refresh(() {
                            applying = false;
                            error = failure is StateError
                                ? failure.message
                                : tr('暂时无法保存选择，请稍后重试。');
                          });
                        }
                      }
                    },
              child: Text(tr('保存选择')),
            ),
        ],
      ),
    ),
  );
}

String _noteLabel(Annotation note) => note.title.isNotEmpty
    ? note.title
    : note.source?.publicationTitle ?? tr('无标题笔记');

String _noteVersionDetails(Annotation note) => [
  note.body,
  trf('标签：{join}', {'join': note.tags.join('、')}),
  trf('整理状态：{organized}', {
    'organized': note.reviewStatus == AnnotationReviewStatus.organized
        ? '已整理'
        : '待整理',
  }),
  _versionTime(note.updatedAt),
].join('\n');

String _noteTrashLabel(Annotation note) => switch (note.deletedAt) {
  final time? => trf('在回收站 · {time}', {'time': _versionTime(time)}),
  null => tr('保留为正常笔记'),
};

String _versionTime(DateTime time) =>
    time.toLocal().toString().split('.').first;
