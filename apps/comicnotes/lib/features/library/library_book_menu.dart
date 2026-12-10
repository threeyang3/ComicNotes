import 'package:comicnotes_design/comicnotes_design.dart' show CupertinoIcons;
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'library_context_menu.dart';
import 'library_resource_link_menu.dart';

enum LibraryBookAction {
  read('打开阅读', CupertinoIcons.book),
  status('查看文件状态', CupertinoIcons.info_circle),
  chapters('查看本卷目录…', CupertinoIcons.list_bullet),
  toggleRead('标为已读', CupertinoIcons.check_mark_circled),
  shelf('单本加入书架', CupertinoIcons.bookmark),
  want('加入欲读清单', CupertinoIcons.bookmark),
  seriesDetails('查看所属系列', CupertinoIcons.square_stack_3d_up),
  details('文件详情…', CupertinoIcons.info_circle),
  download('离线下载…', CupertinoIcons.cloud_download),
  edition('设置文件版本', CupertinoIcons.doc_on_doc),
  rename('修改卷名…', CupertinoIcons.pencil),
  move('更改所属系列', CupertinoIcons.square_stack_3d_up),
  crop('裁剪单本封面…', CupertinoIcons.crop),
  resetCover('恢复原漫画封面', CupertinoIcons.arrow_counterclockwise),
  remark('卷册备注…', CupertinoIcons.text_bubble),
  review('单本评价…', CupertinoIcons.star),
  editorial('整理章节与资料…', CupertinoIcons.doc_text),
  kindle('发送到 Kindle…', CupertinoIcons.paperplane),
  location('文件位置…', CupertinoIcons.location),
  folder('所属文件夹设置…', CupertinoIcons.folder),
  upload('上传到百度网盘', CupertinoIcons.cloud_upload),
  relocate('更换网盘来源…', CupertinoIcons.link),
  removeDownload('移除下载…', CupertinoIcons.minus_circle),
  removeLocal('删除本地文件…', CupertinoIcons.folder_badge_minus),
  delete('永久删除书库记录…', CupertinoIcons.trash);

  const LibraryBookAction(this._label, this.icon);
  final String _label;
  String get label => tr(_label);
  final IconData icon;
}

List<PopupMenuEntry<LibraryMenuCommand>> libraryBookMenuItems(
  BuildContext context,
  LibraryEntry entry, {
  required Map<LibraryBookAction, VoidCallback> actions,
  Map<LibraryBookAction, String> labels = const {},
}) {
  LibraryMenuCommand? command(LibraryBookAction action) {
    if (action == LibraryBookAction.kindle && entry.document.isReflowableEpub) {
      return null;
    }
    final callback = actions[action];
    return callback == null
        ? null
        : LibraryMenuCommand(
            labels[action] ?? action.label,
            action.icon,
            callback,
            destructive: switch (action) {
              LibraryBookAction.removeLocal || LibraryBookAction.delete => true,
              _ => false,
            },
          );
  }

  List<LibraryMenuCommand> group(List<LibraryBookAction> actions) => [
    for (final action in actions) ?command(action),
  ];
  final organize = group(const [
    LibraryBookAction.edition,
    LibraryBookAction.rename,
    LibraryBookAction.move,
    LibraryBookAction.crop,
    LibraryBookAction.resetCover,
    LibraryBookAction.remark,
    LibraryBookAction.review,
    LibraryBookAction.editorial,
  ]);
  final copies = group(const [
    LibraryBookAction.location,
    LibraryBookAction.folder,
    LibraryBookAction.upload,
    LibraryBookAction.relocate,
    LibraryBookAction.removeDownload,
    LibraryBookAction.removeLocal,
  ]);
  final delete = command(LibraryBookAction.delete);
  return [
    for (final command in group(const [
      LibraryBookAction.read,
      LibraryBookAction.status,
      LibraryBookAction.chapters,
      LibraryBookAction.toggleRead,
      LibraryBookAction.shelf,
      LibraryBookAction.want,
      LibraryBookAction.seriesDetails,
      LibraryBookAction.details,
      LibraryBookAction.download,
      LibraryBookAction.kindle,
    ]))
      command.item(context),
    const PopupMenuDivider(),
    if (organize.isNotEmpty)
      LibraryMenuCommand(
        tr('整理卷册…'),
        CupertinoIcons.pencil,
        () => showLibraryActionPanel(
          context,
          title: tr('整理卷册'),
          commands: organize,
        ),
      ).item(context),
    LibraryMenuCommand(
      tr('复制链接…'),
      CupertinoIcons.link,
      () => showLibraryActionPanel(
        context,
        title: tr('复制链接'),
        commands: resourceLinkCommands(
          uriLabel: tr('复制单本首页链接'),
          copy: (markdown) =>
              copyDocumentResourceLink(context, entry, markdown: markdown),
        ),
      ),
    ).item(context),
    if (copies.isNotEmpty)
      LibraryMenuCommand(
        tr('管理副本…'),
        CupertinoIcons.folder,
        () => showLibraryActionPanel(
          context,
          title: tr('管理副本'),
          commands: copies,
        ),
      ).item(context),
    if (delete != null) ...[const PopupMenuDivider(), delete.item(context)],
  ];
}
