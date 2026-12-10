import 'dart:async';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../editorial/editorial_session.dart';

Future<bool> markReaderChapter(
  BuildContext context, {
  required SqliteLibraryCatalog catalog,
  required ComicDocument document,
  required int pageIndex,
}) async {
  final route = ModalRoute.of(context);
  final native = NativeEditorial();
  try {
    final existing = catalog.editorialContent(document.id);
    if (existing?.overridesChapters != true) {
      final info = await document.loadComicInfoResult(retry: true);
      if (info.status == ComicInfoLoadStatus.failed ||
          info.status == ComicInfoLoadStatus.cancelled) {
        throw StateError(tr('现有目录暂时无法核对，请稍后重试。'));
      }
    }
    if (!context.mounted || route?.isCurrent == false) return false;
    final session = EditorialSession(
      catalog: catalog,
      document: document,
      native: native,
      localPath: null,
      readable: false,
    );
    if (!session.canAnchorPages ||
        pageIndex < 0 ||
        pageIndex >= document.pageCount) {
      throw StateError(tr('当前页无法与书库记录核对。'));
    }
    if (session.state.hasConflicts ||
        catalog.editorialDraft(document.id) != null) {
      throw StateError(tr('此卷已有整理草稿或修订冲突，请在「章节与资料」中继续整理。'));
    }
    final baseline = session.history.current;
    final page = document.pageAt(pageIndex);
    final starts = baseline.chapters.where(
      (chapter) => chapter.pageIndex == pageIndex,
    );
    if (starts.length > 1) {
      throw StateError(tr('此页已有多个章节起点，请在「章节与资料」中选择要修改的章节。'));
    }
    final previousMark = starts.singleOrNull;
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _MarkChapterDialog(
        pageNumber: pageIndex + 1,
        title:
            previousMark?.title ??
            readerChapterSuggestion(baseline.chapters, pageIndex),
        onSave: (title) async {
          if (title == previousMark?.title) return false;
          final candidate = previousMark == null
              ? EditorialChapter.manual(
                  title: title,
                  pageIndex: pageIndex,
                  pageId: page.id.value,
                  resource: page.sourceName,
                )
              : EditorialChapter(
                  id: previousMark.id,
                  title: title,
                  pageIndex: pageIndex,
                  pageId: page.id.value,
                  resource: page.sourceName,
                  number: previousMark.number,
                  parentId: previousMark.parentId,
                );
          final chapters = [...baseline.chapters];
          if (previousMark != null) {
            chapters[chapters.indexOf(previousMark)] = candidate;
          } else {
            final after = chapters.indexWhere(
              (chapter) => chapter.pageIndex > pageIndex,
            );
            chapters.insert(after < 0 ? chapters.length : after, candidate);
          }
          final actor = await native.installationId();
          if (!context.mounted ||
              route?.isActive == false ||
              !session.documentIsCurrent) {
            throw StateError(tr('阅读文件或书库版本已变化，请重新打开后再标记。'));
          }
          if (catalog.editorialDraft(document.id) != null) {
            throw StateError(tr('此卷已有新的整理草稿，请在「章节与资料」中继续整理。'));
          }
          catalog.saveEditorial(
            document.id,
            baseline.copyWith(overridesChapters: true, chapters: chapters),
            actor: actor,
            expectedRevision: session.state.revision,
          );
          return true;
        },
      ),
    );
    if (saved == true && context.mounted) {
      cnShowNotice(
        context,
        CNNotice(title: tr('章节已保存到目录'), kind: CNNoticeKind.success),
      );
    }
    return saved == true;
  } catch (error) {
    if (context.mounted && route?.isActive != false) {
      cnShowNotice(
        context,
        CNNotice(
          title: tr('无法标记章节'),
          detail: '$error',
          kind: CNNoticeKind.error,
        ),
      );
    }
    return false;
  }
}

String readerChapterSuggestion(List<EditorialChapter> chapters, int pageIndex) {
  final earlier =
      chapters.where((chapter) => chapter.pageIndex < pageIndex).toList()
        ..sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
  final number = earlier.reversed
      .map(_chapterNumber)
      .whereType<int>()
      .firstOrNull;
  final next = (number ?? earlier.length) + 1;
  return chapters.any((chapter) => _chapterNumber(chapter) == next)
      ? tr('新章节')
      : trf('第 {number} 话', {'number': next});
}

final _titleNumber = RegExp(
  r'^(?:第\s*([0-9]+)\s*[话話章回卷]|(?:chapter|ch)\.?\s*([0-9]+)\b)', // l10n-ignore
  caseSensitive: false,
);
final _wideDigit = RegExp(r'[０-９]');

int? _chapterNumber(EditorialChapter chapter) {
  String digits(String text) => text.trim().replaceAllMapped(
    _wideDigit,
    (match) => String.fromCharCode(match[0]!.codeUnitAt(0) - 0xfee0),
  );
  final title = _titleNumber.firstMatch(digits(chapter.title));
  return int.tryParse(digits(chapter.number ?? '')) ??
      int.tryParse(title?.group(1) ?? title?.group(2) ?? '');
}

class _MarkChapterDialog extends StatefulWidget {
  const _MarkChapterDialog({
    required this.pageNumber,
    required this.title,
    required this.onSave,
  });

  final int pageNumber;
  final String title;
  final Future<bool> Function(String) onSave;

  @override
  State<_MarkChapterDialog> createState() => _MarkChapterDialogState();
}

class _MarkChapterDialogState extends State<_MarkChapterDialog> {
  late final _title = TextEditingController.fromValue(
    TextEditingValue(
      text: widget.title,
      selection: TextSelection(
        baseOffset: 0,
        extentOffset: widget.title.length,
      ),
    ),
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (_saving || title.isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final changed = await widget.onSave(title);
      if (mounted) Navigator.pop(context, changed);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = trf('保存未完成：{error}', {'error': error});
        });
      }
    }
  }

  KeyEventResult _submitFromKeyboard(FocusNode _, KeyEvent event) {
    final composing = _title.value.composing;
    if (composing.isValid && !composing.isCollapsed) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    const shortcuts = [
      SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false),
      SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false),
    ];
    if (!shortcuts.any((binding) => binding.accepts(event, keyboard))) {
      return KeyEventResult.ignored;
    }
    unawaited(_save());
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: CNDialog(
      title: Text(tr('标记为章节')),
      maxWidth: 380,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(trf('文件第 {page} 页', {'page': widget.pageNumber})),
          const SizedBox(height: 8),
          Focus(
            canRequestFocus: false,
            onKeyEvent: _submitFromKeyboard,
            child: TextField(
              key: const ValueKey('reader-mark-chapter-title'),
              controller: _title,
              autofocus: true,
              maxLength: 240,
              readOnly: _saving,
              decoration: InputDecoration(
                labelText: tr('章节标题'),
                counterText: '',
                errorText: _error,
              ),
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              onChanged: (_) => setState(() => _error = null),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        FilledButton(
          onPressed: _saving || _title.text.trim().isEmpty ? null : _save,
          child: Text(_saving ? tr('正在保存…') : tr('保存章节')),
        ),
      ],
    ),
  );
}
