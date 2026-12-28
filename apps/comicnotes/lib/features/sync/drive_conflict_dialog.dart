import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

import 'drive_sync_report.dart';
import 'notes_sync_data.dart';

part 'organization_review_labels.dart';
part 'organization_review_dialog.dart';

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

Future<int?> _chooseNativeReview({
  required String title,
  String? message,
  required List<({String title, String detail})> items,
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
        {'type': 'button', 'id': '$i', 'label': tr('查看版本…')},
      ],
    ],
    onAction: (id, _) => panel.close(id),
  );
  final result = await panel.show();
  final index = result == null ? null : int.tryParse(result);
  return index == null || index < 0 || index >= items.length ? null : index;
}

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
              detail: _noteSummary(conflict),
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
                    subtitle: Text(_noteSummary(conflict)),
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

String _noteSummary(NotesSyncConflict conflict) {
  final note = conflict.local ?? conflict.versions.first.note;
  return [
    if (note.source?.seriesTitle case final String title when title.isNotEmpty)
      title,
    if (note.source?.publicationTitle case final String title
        when title.isNotEmpty && title != _noteLabel(note))
      title,
    if (note.pageIndex case final int page)
      trf('第 {page} 页', {'page': page + 1}),
    trf('{count} 个版本', {'count': conflict.versions.length}),
  ].join(' · ');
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
