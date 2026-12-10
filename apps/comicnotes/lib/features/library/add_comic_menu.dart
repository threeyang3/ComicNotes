import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';

enum AddComicMethod { files, folder, cloud, manual }

Future<AddComicMethod?> showAddComicMenu(
  BuildContext context, {
  bool cloud = true,
  bool manual = true,
}) => showDialog<AddComicMethod>(
  context: context,
  builder: (context) => CNDialog(
    title: Text(tr('添加漫画')),
    maxWidth: 440,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (method, icon, title, subtitle) in [
          (
            AddComicMethod.files,
            CupertinoIcons.doc_on_doc,
            tr('导入本地文件…'),
            tr('选择一本或多本漫画'),
          ),
          (
            AddComicMethod.folder,
            CupertinoIcons.folder,
            tr('导入本地文件夹…'),
            tr('扫描、识别并批量添加，可包含子文件夹'),
          ),
          if (cloud)
            (
              AddComicMethod.cloud,
              CupertinoIcons.cloud,
              tr('从网盘添加…'),
              tr('浏览已连接的网盘，或添加网盘账号'),
            ),
          if (manual)
            (
              AddComicMethod.manual,
              CupertinoIcons.pencil,
              tr('手动创建条目…'),
              tr('先记录书目信息，稍后关联文件'),
            ),
        ])
          ListTile(
            leading: Icon(icon),
            title: Text(title),
            subtitle: Text(subtitle),
            trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
            onTap: () => Navigator.pop(context, method),
          ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
    ],
  ),
);
