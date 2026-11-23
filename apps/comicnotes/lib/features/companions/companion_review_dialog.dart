import 'dart:math' as math;

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

import '../editorial/editorial_session.dart';
import 'companion_model.dart';
import 'companion_service.dart';
import 'companion_ui.dart';

final class CompanionImportChoice {
  const CompanionImportChoice(this.snapshot, this.fields, this.chapters);
  final ManjianCompanion snapshot;
  final Set<EditorialField> fields;
  final bool chapters;
}

class CompanionReviewDialog extends StatefulWidget {
  const CompanionReviewDialog({
    super.key,
    required this.session,
    required this.read,
  });
  final EditorialSession session;
  final VerifiedCompanionRead read;

  @override
  State<CompanionReviewDialog> createState() => _CompanionReviewDialogState();
}

class _CompanionReviewDialogState extends State<CompanionReviewDialog> {
  ManjianCompanion? _head;
  final _fields = <EditorialField>{};
  bool _chapters = false;

  @override
  void initState() {
    super.initState();
    if (widget.read.bundle.heads.length == 1) {
      _choose(widget.read.bundle.heads.single);
    }
  }

  void _choose(ManjianCompanion head) {
    _head = head;
    _fields.clear();
    _chapters = false;
  }

  @override
  Widget build(BuildContext context) {
    final head = _head;
    return CNDialog(
      title: const Text('比较外挂资料与书库'),
      maxWidth: 800,
      content: SizedBox(
        width: 680,
        height: math.min(540.0, MediaQuery.sizeOf(context).height * .62),
        child: ListView(
          children: [
            const CompanionPolicyNotice(),
            const SizedBox(height: 12),
            Text(
              widget.read.bundle.hasConflicts
                  ? '有多个并发修订，请逐个查看；不会按时间挑选胜者。'
                  : '抽样内容相符。选择字段只载入草稿，不立即覆盖书库。',
            ),
            for (final candidate in widget.read.bundle.heads)
              ListTile(
                selected: head?.revision == candidate.revision,
                leading: Icon(
                  head?.revision == candidate.revision
                      ? CupertinoIcons.largecircle_fill_circle
                      : CupertinoIcons.circle,
                ),
                title: Text('修订 ${candidate.revision.substring(0, 12)}'),
                subtitle: Text(
                  '${candidate.content.metadata.length} 个字段 · '
                  '${candidate.content.chapters.length} 项目录',
                ),
                onTap: () => setState(() => _choose(candidate)),
              ),
            if (head != null) ...[
              const Divider(),
              for (final entry in head.content.metadata.entries)
                CheckboxListTile(
                  value: _fields.contains(entry.key),
                  onChanged: (value) => setState(() {
                    if (value == true) {
                      _fields.add(entry.key);
                    } else {
                      _fields.remove(entry.key);
                    }
                  }),
                  title: Text(entry.key.label),
                  subtitle: Text(
                    '书库：${widget.session.displayedFields[entry.key] ?? '空'}\n'
                    '外挂：${entry.value ?? '（明确清空）'}',
                    maxLines: 8,
                  ),
                ),
              const Divider(),
              CheckboxListTile(
                value: _chapters,
                onChanged: (value) => setState(() => _chapters = value == true),
                title: const Text('采用这份目录设置'),
                subtitle: Text(
                  head.content.overridesChapters
                      ? '${head.content.chapters.length} 项人工目录；空目录表示明确清空。'
                      : '跟随文件原生目录，不是清空原文件目录。',
                ),
              ),
              for (final chapter in head.content.chapters.take(80))
                Text('第 ${chapter.pageIndex + 1} 页 · ${chapter.displayTitle}'),
              if (head.content.chapters.length > 80) const Text('此处仅预览前 80 项。'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('仅查看／返回'),
        ),
        FilledButton(
          onPressed: head == null || (_fields.isEmpty && !_chapters)
              ? null
              : () => Navigator.pop(
                  context,
                  CompanionImportChoice(head, {..._fields}, _chapters),
                ),
          child: const Text('采用所选到草稿'),
        ),
      ],
    );
  }
}
