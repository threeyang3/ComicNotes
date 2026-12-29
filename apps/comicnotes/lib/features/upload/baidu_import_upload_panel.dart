import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../settings/remote_folder_picker.dart';
import '../sources/sources_controller.dart';
import 'baidu_import_upload.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

String get _title => tr('百度网盘上传');
String get _help => tr('选择存放漫画的百度网盘文件夹。导入本地漫画时，可以选择是否上传。');

String _jobStatus(
  BaiduImportUploadController model,
  BaiduImportUploadJob job,
) => switch (job.state) {
  BaiduImportUploadState.queued =>
    model.accountReady(job) ? tr('等待上传') : tr('等待连接原百度账号'),
  BaiduImportUploadState.uploading =>
    model.total <= 0
        ? tr('正在准备上传…')
        : trf('正在上传 {round}%', {
            'round': (model.sent / model.total * 100).round(),
          }),
  BaiduImportUploadState.failed => job.error ?? tr('上传失败'),
};

Future<void> showBaiduImportUploadPanel(
  BuildContext context,
  BaiduImportUploadController model, {
  required SourcesController sources,
  bool parentSettings = false,
}) async {
  while (context.mounted &&
      await _showOptions(context, model, parentSettings)) {
    if (!context.mounted) return;
    final destination = await chooseRemoteFolder(
      context,
      sources: sources,
      title: tr('选择上传目录'),
      provider: tr('百度网盘'),
      accepts: model.canChooseFolder,
      parentSettings: parentSettings,
    );
    if (destination == null || !context.mounted) continue;
    final confirmed = await cnConfirm(
      context,
      title: tr('使用此目录上传？'),
      message: trf('导入本地漫画时，可选择上传到「{displayPath}」。', {
        'displayPath': destination.displayPath,
      }),
      confirm: tr('设为上传目录'),
      parentSettings: parentSettings,
    );
    if (!confirmed || !context.mounted) continue;
    try {
      destination.binding.check();
      model.chooseFolder(
        destination.binding.source.id,
        destination.folder.locator.value,
      );
    } catch (_) {
      if (context.mounted) {
        cnShowNotice(
          context,
          CNNotice(title: tr('设置未完成，请检查百度网盘连接。'), kind: CNNoticeKind.warning),
          replaceCurrent: true,
        );
      }
    }
  }
}

Future<bool> _showOptions(
  BuildContext context,
  BaiduImportUploadController model,
  bool parentSettings,
) async {
  if (CNNativeForms.available) {
    List<Map<String, Object?>> content() {
      final target = model.target;
      return [
        {'label': _help},
        if (target != null) ...[
          {'type': 'heading', 'label': model.accountLabel(target.sourceId)},
          {'label': target.directory},
          {
            'type': 'toggle',
            'id': 'enabled',
            'label': tr('导入时询问是否上传'),
            'value': target.enabled,
          },
        ],
        {
          'type': 'button',
          'id': 'choose',
          'label': target == null ? tr('选择上传目录…') : tr('更改上传目录…'),
        },
        if (model.jobs.isNotEmpty) {'type': 'heading', 'label': tr('上传任务')},
        for (final job in model.jobs) ...[
          {'label': job.remotePath},
          {'label': _jobStatus(model, job)},
          if (job.state == BaiduImportUploadState.failed)
            {
              'type': 'button',
              'id': 'retry:${job.documentId.value}',
              'label': tr('重试'),
            },
          if (job.state != BaiduImportUploadState.uploading)
            {
              'type': 'button',
              'id': 'remove:${job.documentId.value}',
              'label': tr('移出队列'),
            },
        ],
      ];
    }

    late final CNNativePanel panel;
    panel = CNNativePanel(
      title: _title,
      items: content(),
      parentSettings: parentSettings,
      onAction: (id, value) async {
        if (id == 'choose') {
          await panel.close('choose');
        } else if (id == 'enabled' && value is bool) {
          model.setEnabled(value);
        } else if (id.startsWith('retry:')) {
          model.retry(DocumentId(id.substring(6)));
        } else if (id.startsWith('remove:')) {
          model.remove(DocumentId(id.substring(7)));
        }
      },
    );
    void refresh() => unawaited(panel.update(content()));
    model.addListener(refresh);
    try {
      return await panel.show() == 'choose';
    } finally {
      model.removeListener(refresh);
    }
  }

  final browse = await showDialog<bool>(
    context: context,
    builder: (context) => ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final target = model.target;
        return CNDialog(
          title: Text(_title),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_help),
                if (target != null) ...[
                  const SizedBox(height: 12),
                  CNSwitchListTile(
                    title: Text(tr('导入时询问是否上传')),
                    subtitle: Text(
                      '${model.accountLabel(target.sourceId)} · ${target.directory}',
                    ),
                    value: target.enabled,
                    onChanged: model.setEnabled,
                  ),
                ],
                if (model.jobs.isNotEmpty) const Divider(),
                for (final job in model.jobs)
                  ListTile(
                    title: Text(job.remotePath),
                    subtitle: Text(_jobStatus(model, job)),
                    trailing: job.state == BaiduImportUploadState.uploading
                        ? null
                        : Wrap(
                            children: [
                              if (job.state == BaiduImportUploadState.failed)
                                TextButton(
                                  onPressed: () => model.retry(job.documentId),
                                  child: Text(tr('重试')),
                                ),
                              TextButton(
                                onPressed: () => model.remove(job.documentId),
                                child: Text(tr('移出队列')),
                              ),
                            ],
                          ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tr('完成')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(target == null ? tr('选择上传目录…') : tr('更改上传目录…')),
            ),
          ],
        );
      },
    ),
  );
  return browse == true;
}

Future<bool?> chooseUploadForImport(
  BuildContext context, {
  required String name,
  required String account,
  required String directory,
}) => showDialog<bool>(
  context: context,
  builder: (context) => CNDialog(
    title: Text(tr('导入漫画')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name),
        const SizedBox(height: 12),
        Text(
          trf('上传目标：{account} · {directory}', {
            'account': account,
            'directory': directory,
          }),
        ),
        const SizedBox(height: 8),
        Text(tr('导入后会在后台上传副本。开启 iCloud 书库同步的其他 Mac 登录同一个百度账号后，即可在线阅读。')),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(tr('仅导入本机')),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(tr('导入并上传')),
      ),
    ],
  ),
);
