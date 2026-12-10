import 'dart:io';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter/material.dart';

import '../reader/reader_preferences_store.dart';
import 'folder_settings.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<bool> editFolderSettings(
  BuildContext context,
  ReaderPreferencesStore store,
  FolderLocation location,
) async {
  final previous = store.settingsForFolder(location);
  var reading = previous.reading == null
      ? 'inherit'
      : ReaderPreset.values
                .where((preset) => preset.matches(previous.reading!))
                .firstOrNull
                ?.name ??
            'custom';
  var cover = previous.cover?.name ?? 'inherit';
  final readingOptions = <String, String>{
    'inherit': tr('继承上级／全局设置'),
    for (final preset in ReaderPreset.values) preset.name: preset.label,
    if (reading == 'custom') 'custom': tr('保留当前阅读设置'),
  };
  final coverOptions = <String, String>{
    'inherit': tr('继承上级设置'),
    for (final policy in FolderCoverPolicy.values) policy.name: policy.label,
  };
  final help = tr(
    '应用于此文件夹及子文件夹。系列阅读设置、手工选择或裁剪的封面优先。'
    '设置保存在本机，不修改漫画原文件。',
  );
  bool saved;
  if (CNNativeForms.available) {
    final result = await CNNativeForms.show(
      title: tr('文件夹设置'),
      message: '${location.displayPath}\n\n$help',
      fields: [
        {
          'id': 'reading',
          'label': tr('阅读预设'),
          'value': reading,
          'options': [
            for (final item in readingOptions.entries)
              {'value': item.key, 'label': item.value},
          ],
        },
        {
          'id': 'cover',
          'label': tr('默认封面'),
          'value': cover,
          'options': [
            for (final item in coverOptions.entries)
              {'value': item.key, 'label': item.value},
          ],
        },
      ],
    );
    if (result == null || !context.mounted) return false;
    reading = result['reading'] as String? ?? reading;
    cover = result['cover'] as String? ?? cover;
    saved = true;
  } else {
    saved =
        await showDialog<bool>(
          context: context,
          builder: (context) => CNDialog(
            title: Text(tr('文件夹设置')),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(location.displayPath),
                    const SizedBox(height: 12),
                    Text(help),
                    const SizedBox(height: 20),
                    CNDropdownButtonFormField<String>(
                      key: const ValueKey('folder-reading-preset'),
                      initialValue: reading,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('阅读预设')),
                      items: [
                        for (final item in readingOptions.entries)
                          DropdownMenuItem(
                            value: item.key,
                            child: Text(item.value),
                          ),
                      ],
                      onChanged: (value) => reading = value ?? reading,
                    ),
                    const SizedBox(height: 16),
                    CNDropdownButtonFormField<String>(
                      key: const ValueKey('folder-cover-policy'),
                      initialValue: cover,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('默认封面')),
                      items: [
                        for (final item in coverOptions.entries)
                          DropdownMenuItem(
                            value: item.key,
                            child: Text(item.value),
                          ),
                      ],
                      onChanged: (value) => cover = value ?? cover,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(tr('取消')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(tr('保存')),
              ),
            ],
          ),
        ) ??
        false;
  }
  if (!saved || !context.mounted) return false;
  final preset = ReaderPreset.values
      .where((value) => value.name == reading)
      .firstOrNull;
  try {
    store.saveFolder(
      location,
      FolderSettings(
        reading: reading == 'inherit'
            ? null
            : reading == 'custom'
            ? previous.reading
            : preset?.apply(
                store.inheritedFolderSettings(location).reading ??
                    store.defaults,
              ),
        cover: FolderCoverPolicy.values
            .where((value) => value.name == cover)
            .firstOrNull,
      ),
    );
    await store.flush();
    return true;
  } on FileSystemException {
    if (context.mounted) {
      cnShowNotice(
        context,
        CNNotice(
          title: tr('文件夹设置未能保存，请检查本机可用空间后重试。'),
          kind: CNNoticeKind.error,
        ),
        replaceCurrent: true,
      );
    }
    return false;
  }
}
