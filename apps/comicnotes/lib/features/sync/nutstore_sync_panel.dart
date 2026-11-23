import 'dart:async';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import '../settings/remote_folder_picker.dart';
import '../sources/sources_controller.dart';
import 'notes_sync_data.dart';
import 'nutstore_sync.dart';
import 'personal_data_conflict_dialog.dart';
import 'reading_data_conflict_dialog.dart';

const _title = '坚果云同步';
const _scope =
    '同步笔记、截图、书库与阅读进度、个人评分和短评、阅读时长、词汇收藏及人工翻译校正，以及来源账号配置。'
    '在新设备上仍需连接网盘账号。';
const _help = '选择坚果云中的专用文件夹。要在多台设备间同步，请在每台设备选择同一个文件夹。';

enum _SyncAction {
  chooseDirectory,
  chooseIncrementalDirectory,
  migrateToIncremental,
  reviewNoteConflicts,
  reviewOrganizationConflicts,
  reviewReadingDataConflicts,
  reviewPersonalDataConflicts,
}

String _status(NutstoreSyncController model) {
  if (model.busy) return '正在同步…';
  if (model.target == null) return '尚未启用';
  final last = model.lastSyncedAt;
  if (last == null) return '已配置同步目录';
  String two(int value) => value.toString().padLeft(2, '0');
  return '最近同步 ${last.month} 月 ${last.day} 日 ${two(last.hour)}:${two(last.minute)}';
}

Future<void> showNutstoreSyncPanel(
  BuildContext context,
  NutstoreSyncController model, {
  required SourcesController sources,
  bool parentSettings = false,
}) async {
  while (true) {
    if (!context.mounted) return;
    final action = await _showOptions(
      context,
      model,
      parentSettings: parentSettings,
    );
    if (action == null || !context.mounted) return;
    if (action == _SyncAction.reviewPersonalDataConflicts) {
      final data = model.personalData;
      if (data != null) {
        await showPersonalDataConflicts(
          context,
          data,
          parentSettings: parentSettings,
          canResolve: () => !model.busy && identical(model.personalData, data),
        );
      }
      continue;
    }
    if (action == _SyncAction.reviewReadingDataConflicts) {
      final data = model.readingData;
      if (data != null) {
        await showReadingDataConflicts(
          context,
          data,
          parentSettings: parentSettings,
          canResolve: () => !model.busy,
        );
      }
      continue;
    }
    if (action == _SyncAction.reviewNoteConflicts) {
      await _reviewNoteConflicts(
        context,
        model,
        parentSettings: parentSettings,
      );
      continue;
    }
    if (action == _SyncAction.reviewOrganizationConflicts) {
      await _reviewOrganizationConflicts(
        context,
        model,
        parentSettings: parentSettings,
      );
      continue;
    }
    if (action == _SyncAction.migrateToIncremental) {
      final target = model.target;
      if (target == null || !model.canMigrateToIncremental) continue;
      final confirmed = await cnConfirm(
        context,
        title: '迁移到增量同步？',
        message:
            '漫笺会读取「${target.displayPath}」下的兼容同步资料，建立增量基准后再切换。'
            '原同步目录会保留。\n\n'
            '请先让其他设备上传完兼容模式里的本机改动，再逐台迁移。'
            '各设备切换到增量模式后，就能继续互相同步。',
        confirm: '开始迁移',
        parentSettings: parentSettings,
      );
      if (confirmed && context.mounted && identical(model.target, target)) {
        await model.migrateToIncremental();
      }
      continue;
    }
    final destination = await chooseRemoteFolder(
      context,
      sources: sources,
      title: '选择同步目录',
      provider: '坚果云',
      accepts: model.canChooseFolder,
      allowCreate: true,
      parentSettings: parentSettings,
    );
    if (destination == null || !context.mounted) continue;
    final incremental = action == _SyncAction.chooseIncrementalDirectory;
    final directoryName = incremental
        ? WebDavSyncStorage.incrementalDirectoryName
        : WebDavSyncStorage.compatibleDirectoryName;
    final confirmed = await cnConfirm(
      context,
      title: incremental ? '启用增量同步？' : '使用此目录同步？',
      message:
          '同步数据将写入「${destination.displayPath}」下的 $directoryName 文件夹。'
          '${incremental ? '\n\n其他设备需要使用同一个目录和增量模式。已有兼容同步的设备可使用「迁移到增量同步」。' : ''}',
      confirm: '启用同步',
      parentSettings: parentSettings,
    );
    if (!confirmed || !context.mounted) continue;
    try {
      destination.binding.check();
      await model.chooseFolder(
        destination.binding.source.id,
        destination.folder.locator,
        incremental: incremental,
      );
    } catch (_) {
      if (context.mounted) {
        await _syncPanelError(
          context,
          '设置未完成，请检查坚果云连接。',
          parentSettings: parentSettings,
        );
      }
    }
  }
}

Future<_SyncAction?> _showOptions(
  BuildContext context,
  NutstoreSyncController model, {
  required bool parentSettings,
}) async {
  if (CNNativeForms.available) {
    List<Map<String, Object?>> content() => [
      {'label': _scope},
      if (model.personalData?.unavailableReason case final reason?)
        {'label': reason},
      if ((model.personalData?.untrackedCorrections ?? 0) > 0)
        {'label': personalDataUntrackedCorrectionsNotice},
      if (model.target case final target?)
        {
          'type': 'heading',
          'label': '${target.displayPath} · ${target.syncDirectoryName}',
        }
      else
        {'label': _help},
      {'label': _status(model)},
      if (model.message case final message?) {'label': message},
      if (model.personalData?.conflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'reviewPersonalDataConflicts',
          'label': '检查个人资料冲突…',
          'enabled': !model.busy,
        },
      if (model.readingData?.conflicts.isNotEmpty == true)
        {
          'type': 'button',
          'id': 'reviewReadingDataConflicts',
          'label': '检查 EPUB 书签与文字笔记冲突…',
          'enabled': !model.busy,
        },
      if (model.notes.conflicts.isNotEmpty)
        {
          'type': 'button',
          'id': 'reviewNoteConflicts',
          'label': '检查笔记冲突…',
          'enabled': !model.busy,
        },
      if (model.organizationConflicts.isNotEmpty)
        {
          'type': 'button',
          'id': 'reviewOrganizationConflicts',
          'label': '检查书库整理冲突…',
          'enabled': !model.busy && model.target != null,
        },
      if (model.target != null)
        {
          'type': 'button',
          'id': 'sync',
          'label': '立即同步',
          'enabled': !model.busy,
        },
      {
        'type': 'button',
        'id': 'choose',
        'label': '选择兼容同步目录…',
        'enabled': !model.busy,
      },
      {
        'type': 'button',
        'id': model.canMigrateToIncremental ? 'migrate' : 'chooseIncremental',
        'label': model.canMigrateToIncremental ? '迁移到增量同步…' : '选择增量同步目录…',
        'enabled': !model.busy,
      },
      if (model.target != null)
        {
          'type': 'button',
          'id': 'disable',
          'label': '停用坚果云同步',
          'enabled': !model.busy,
        },
    ];
    late final CNNativePanel panel;
    panel = CNNativePanel(
      title: _title,
      items: content(),
      parentSettings: parentSettings,
      onAction: (id, _) async {
        switch (id) {
          case 'sync':
            await model.syncNow();
          case 'choose':
            await panel.close(_SyncAction.chooseDirectory.name);
          case 'chooseIncremental':
            await panel.close(_SyncAction.chooseIncrementalDirectory.name);
          case 'migrate':
            await panel.close(_SyncAction.migrateToIncremental.name);
          case 'reviewReadingDataConflicts':
            await panel.close(_SyncAction.reviewReadingDataConflicts.name);
          case 'reviewPersonalDataConflicts':
            await panel.close(_SyncAction.reviewPersonalDataConflicts.name);
          case 'reviewNoteConflicts':
            await panel.close(_SyncAction.reviewNoteConflicts.name);
          case 'reviewOrganizationConflicts':
            await panel.close(_SyncAction.reviewOrganizationConflicts.name);
          case 'disable':
            await model.disable();
        }
      },
    );
    void refresh() => unawaited(panel.update(content()));
    model.addListener(refresh);
    try {
      final result = await panel.show();
      return _SyncAction.values
          .where((action) => action.name == result)
          .firstOrNull;
    } finally {
      model.removeListener(refresh);
    }
  }

  return showDialog<_SyncAction>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) => CNDialog(
        title: const Text(_title),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(_scope),
              if (model.personalData?.unavailableReason case final reason?)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(reason),
                ),
              if ((model.personalData?.untrackedCorrections ?? 0) > 0)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(personalDataUntrackedCorrectionsNotice),
                ),
              const SizedBox(height: 12),
              if (model.target case final target?)
                SelectableText(
                  '${target.displayPath} · ${target.syncDirectoryName}',
                )
              else
                const Text(_help),
              if (model.target?.incremental == true)
                const Text('增量同步 · 仅与使用同一目录和模式的新版设备互通'),
              const SizedBox(height: 8),
              Semantics(liveRegion: true, child: Text(_status(model))),
              if (model.message case final message?) Text(message),
              if (model.personalData?.conflicts.isNotEmpty == true)
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewPersonalDataConflicts,
                        ),
                  child: const Text('检查个人资料冲突…'),
                ),
              if (model.readingData?.conflicts.isNotEmpty == true)
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewReadingDataConflicts,
                        ),
                  child: const Text('检查 EPUB 书签与文字笔记冲突…'),
                ),
              if (model.notes.conflicts.isNotEmpty)
                TextButton(
                  onPressed: model.busy
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewNoteConflicts,
                        ),
                  child: const Text('检查笔记冲突…'),
                ),
              if (model.organizationConflicts.isNotEmpty)
                TextButton(
                  onPressed: model.busy || model.target == null
                      ? null
                      : () => Navigator.pop(
                          context,
                          _SyncAction.reviewOrganizationConflicts,
                        ),
                  child: const Text('检查书库整理冲突…'),
                ),
              if (model.target != null)
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton(
                      onPressed: model.busy ? null : model.syncNow,
                      child: const Text('立即同步'),
                    ),
                    TextButton(
                      onPressed: model.busy ? null : model.disable,
                      child: const Text('停用坚果云同步'),
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
          TextButton(
            onPressed: model.busy
                ? null
                : () => Navigator.pop(context, _SyncAction.chooseDirectory),
            child: const Text('兼容同步…'),
          ),
          TextButton(
            onPressed: model.busy
                ? null
                : () => Navigator.pop(
                    context,
                    model.canMigrateToIncremental
                        ? _SyncAction.migrateToIncremental
                        : _SyncAction.chooseIncrementalDirectory,
                  ),
            child: Text(model.canMigrateToIncremental ? '迁移到增量同步…' : '增量同步…'),
          ),
        ],
      ),
    ),
  );
}

Future<void> _syncPanelError(
  BuildContext context,
  String message, {
  required bool parentSettings,
}) async {
  if (parentSettings && CNNativeForms.available) {
    await cnAlert<void>(
      context,
      title: _title,
      message: message,
      parentSettings: true,
      actions: const [CNAlertAction(value: null, label: '好', isDefault: true)],
    );
  } else {
    cnShowNotice(context, CNNotice(title: message), replaceCurrent: true);
  }
}

Future<void> _reviewOrganizationConflicts(
  BuildContext context,
  NutstoreSyncController model, {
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
        title: '书库整理冲突',
        message: '各设备的修改均已保留。请选择要检查的字段。',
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
          title: const Text('书库整理冲突'),
          content: SizedBox(
            width: 500,
            height: 340,
            child: ListView(
              children: [
                const Text('各设备的修改均已保留。请选择要检查的字段。'),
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
              child: const Text('完成'),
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
                  title: '版本 ${i + 1}',
                  detail: _organizationValue(conflict.values[i]),
                ),
            ],
            action: '采纳此版本',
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
                              child: const Text('采纳此版本'),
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
                  child: const Text('返回'),
                ),
              ],
            ),
          );
    if (choice == null || !context.mounted) continue;
    try {
      model.resolveOrganizationConflict(conflict, choice);
    } on StateError {
      await _syncPanelError(
        context,
        '书库记录已变更，请重新检查冲突。',
        parentSettings: parentSettings,
      );
    }
  }
}

Future<int?> _chooseNativeReview({
  required String title,
  String? message,
  required List<({String title, String detail})> items,
  String action = '查看',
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
      const {
        'series': '作品',
        'publications': '卷册',
        'series_remarks': '系列备注',
        'publication_remarks': '卷册备注',
        'documents': '文件',
        'document_editions': '版别',
        'shelves': '书架',
        'shelf_series': '书架中的作品',
        'shelf_documents': '书架中的单本',
        'shelf_exclusions': '书架排除项',
        'want_to_read_series': '欲读清单',
        'series_related_links': '系列网页书签',
        'series_metadata': 'Bangumi 资料',
        'series_wikipedia_publication': '出版参考',
        'series_field_locks': '人工保护',
        'series_aliases': '系列别名',
        'document_publications': '文件归属',
      }[conflict.table] ??
      conflict.table;
  final field =
      const {
        'exists': '收录状态',
        'title': '标题',
        'author': '作者',
        'description': '简介',
        'body': '正文',
        'sort_title': '排序名',
        'original_title': '原名',
        'cover_uri': '封面选择',
        'publication_status': '连载状态',
        'sort_order': '排序',
        'number': '卷号',
        'series_id': '所属作品',
        'type': '类型',
        'release_date': '发行日期',
        'label': '名称或备注',
        'manual': '手动标记',
        'url': '网址',
        'position': '顺序',
        'data': '资料快照',
        'links': '卷册关联',
      }[conflict.field] ??
      conflict.field;
  return '$table · $field';
}

String _organizationValue(Object? value) => switch (value) {
  null => '明确清空',
  '' => '明确清空',
  true => '保留',
  false => '移除或解除关联',
  _ => value.toString(),
};

Future<void> _reviewNoteConflicts(
  BuildContext context,
  NutstoreSyncController model, {
  required bool parentSettings,
}) async {
  final native = parentSettings && CNNativeForms.available;
  while (true) {
    if (!context.mounted) return;
    final conflicts = model.notes.conflicts;
    if (conflicts.isEmpty) return;
    final NotesSyncConflict? selected;
    if (native) {
      final index = await _chooseNativeReview(
        title: '笔记同步冲突',
        message: '选择一则笔记，查看各设备保留的版本。',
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
          title: const Text('笔记同步冲突'),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('选择一则笔记，查看各设备保留的版本。'),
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
              child: const Text('完成'),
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
  NutstoreSyncController model,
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
      {'label': '同一笔记编号出现了不同出处。已保留各版本供核对。'},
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
            'label': '版本 ${i + 1} · ${_noteLabel(contentVersions[i].note)}',
          },
          {'label': _noteVersionDetails(contentVersions[i].note)},
        ],
        {
          'type': 'choice',
          'id': 'content',
          'label': '保留正文与标签',
          'value': content ?? '',
          'enabled': !applying,
          'options': [
            {'label': '请选择', 'value': ''},
            for (var i = 0; i < contentVersions.length; i++)
              {'label': '版本 ${i + 1}', 'value': contentVersions[i].key},
          ],
        },
      ],
      if (conflict.trashConflict)
        {
          'type': 'choice',
          'id': 'trash',
          'label': '保留回收站状态',
          'value': trash ?? '',
          'enabled': !applying,
          'options': [
            {'label': '请选择', 'value': ''},
            for (final version in trashVersions)
              {'label': _noteTrashLabel(version.note), 'value': version.key},
          ],
        },
      if (error != null) {'label': error},
      if (applying) {'label': '正在保存选择…', 'busy': true},
      {'type': 'button', 'id': 'save', 'label': '保存选择', 'enabled': canSave()},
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
            error = failure is StateError ? failure.message : '暂时无法保存选择，请稍后重试。';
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
  NutstoreSyncController model,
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
                  const Text('同一笔记编号出现了不同出处。已保留各版本供核对。'),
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
                    const Text('选择要保留的正文与标签版本'),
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
                    const Text('选择是否保留在回收站'),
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
            child: const Text('返回'),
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
                                : '暂时无法保存选择，请稍后重试。';
                          });
                        }
                      }
                    },
              child: const Text('保存选择'),
            ),
        ],
      ),
    ),
  );
}

String _noteLabel(Annotation note) => note.title.isNotEmpty
    ? note.title
    : note.source?.publicationTitle ?? '无标题笔记';

String _noteVersionDetails(Annotation note) => [
  note.body,
  '标签：${note.tags.join('、')}',
  '整理状态：${note.reviewStatus == AnnotationReviewStatus.organized ? '已整理' : '待整理'}',
  _versionTime(note.updatedAt),
].join('\n');

String _noteTrashLabel(Annotation note) => switch (note.deletedAt) {
  final time? => '在回收站 · ${_versionTime(time)}',
  null => '保留为正常笔记',
};

String _versionTime(DateTime time) =>
    time.toLocal().toString().split('.').first;
