import 'dart:async';

import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Uses Flutter's native selection and copy shortcuts, with study actions for
/// the exact selected substring. No operation sends text until it is tapped.
class JapaneseSelectableText extends StatefulWidget {
  const JapaneseSelectableText({
    super.key,
    required this.text,
    required this.onLookup,
    required this.onAddVocabulary,
    this.style,
    this.enabled = true,
  });

  final String text;
  final Future<void> Function(String) onLookup;
  final Future<void> Function(String) onAddVocabulary;
  final TextStyle? style;
  final bool enabled;

  @override
  State<JapaneseSelectableText> createState() => _JapaneseSelectableTextState();
}

class _JapaneseSelectableTextState extends State<JapaneseSelectableText> {
  TextSelection _selection = const TextSelection.collapsed(offset: -1);
  bool _opening = false;
  String? _message;

  String _selected(TextSelection selection) {
    if (!selection.isValid ||
        selection.isCollapsed ||
        selection.start < 0 ||
        selection.end > widget.text.length) {
      return '';
    }
    return selection.textInside(widget.text);
  }

  String get _selectedText => _selected(_selection);
  String get _actionText => _selectedText.isEmpty ? widget.text : _selectedText;
  bool get _enabled => widget.enabled && !_opening;

  @override
  void didUpdateWidget(covariant JapaneseSelectableText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _selection = const TextSelection.collapsed(offset: -1);
      _message = null;
    }
  }

  Future<void> _open(
    Future<void> Function(String) operation,
    String text,
  ) async {
    if (!_enabled || text.trim().isEmpty) return;
    setState(() {
      _opening = true;
      _message = null;
    });
    try {
      await operation(text);
    } catch (_) {
      if (mounted) setState(() => _message = tr('未能打开词句操作，请重试。'));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _copySelection() async {
    final selected = _selectedText;
    if (selected.isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: selected));
      if (mounted) setState(() => _message = tr('已复制所选文字'));
    } catch (_) {
      if (mounted) setState(() => _message = tr('未能复制，请重试。'));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SelectableText(
        widget.text,
        // Replacing corrected OCR must also discard the native selection.
        key: ValueKey(widget.text),
        style: widget.style,
        onSelectionChanged: (selection, _) {
          if (_selection != selection) {
            setState(() {
              _selection = selection;
              _message = null;
            });
          }
        },
        contextMenuBuilder: (context, editable) {
          final selected = _selected(editable.textEditingValue.selection);
          final canStudy = _enabled && selected.trim().isNotEmpty;
          return AdaptiveTextSelectionToolbar.buttonItems(
            anchors: editable.contextMenuAnchors,
            buttonItems: [
              ...editable.contextMenuButtonItems,
              if (canStudy) ...[
                ContextMenuButtonItem(
                  label: tr('查询词句'),
                  onPressed: () {
                    editable.hideToolbar();
                    unawaited(_open(widget.onLookup, selected));
                  },
                ),
                ContextMenuButtonItem(
                  label: tr('加入生词本'),
                  onPressed: () {
                    editable.hideToolbar();
                    unawaited(_open(widget.onAddVocabulary, selected));
                  },
                ),
              ],
            ],
          );
        },
      ),
      if (_selectedText.isNotEmpty) ...[
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 2,
          children: [
            TextButton.icon(
              key: const ValueKey('japanese-selected-copy'),
              onPressed: _selectedText.isEmpty
                  ? null
                  : () => unawaited(_copySelection()),
              icon: const CNSystemSymbol(
                'doc.on.doc',
                fallback: CupertinoIcons.doc_on_doc,
                size: 14,
              ),
              label: Text(tr('复制所选')),
            ),
            TextButton.icon(
              key: const ValueKey('japanese-lookup'),
              onPressed: !_enabled || _actionText.trim().isEmpty
                  ? null
                  : () => unawaited(_open(widget.onLookup, _actionText)),
              icon: const CNSystemSymbol(
                'magnifyingglass',
                fallback: CupertinoIcons.search,
                size: 15,
              ),
              label: Text(tr('查询词句')),
            ),
            TextButton.icon(
              key: const ValueKey('japanese-add-vocabulary'),
              onPressed: !_enabled || _actionText.trim().isEmpty
                  ? null
                  : () => unawaited(_open(widget.onAddVocabulary, _actionText)),
              icon: const CNSystemSymbol(
                'bookmark',
                fallback: CupertinoIcons.bookmark,
                size: 15,
              ),
              label: Text(tr('加入生词本')),
            ),
          ],
        ),
      ] else if (widget.text.trim().isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: CNPopupMenuButton<String>(
            key: const ValueKey('japanese-text-menu'),
            tooltip: tr('词句操作'),
            enabled: _enabled,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    tr('词句操作'),
                    style: TextStyle(
                      fontSize: 12,
                      color: CNPalette.of(context).textSecondary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    CupertinoIcons.chevron_down,
                    size: 11,
                    color: CNPalette.of(context).textSecondary,
                  ),
                ],
              ),
            ),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'lookup', child: Text(tr('查询这段文字…'))),
              PopupMenuItem(value: 'save', child: Text(tr('收藏这段文字…'))),
            ],
            onSelected: (action) => unawaited(
              _open(
                action == 'lookup' ? widget.onLookup : widget.onAddVocabulary,
                widget.text,
              ),
            ),
          ),
        ),
      if (_message case final message?)
        Text(
          message,
          style: TextStyle(
            fontSize: 11,
            color: CNPalette.of(context).textSecondary,
          ),
        ),
    ],
  );
}
