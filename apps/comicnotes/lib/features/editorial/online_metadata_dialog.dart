import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'editorial_session.dart';
import 'online_metadata_client.dart';
import 'online_metadata_match.dart';

/// Explicit, draft-only review. Layout follows the dialog's available space,
/// including keyboard insets, rather than a hardcoded fraction of the screen.
class OnlineMetadataReviewDialog extends StatefulWidget {
  const OnlineMetadataReviewDialog({
    super.key,
    required this.session,
    this.searcher,
  });
  final EditorialSession session;
  final OnlineMetadataSearcher? searcher;

  @override
  State<OnlineMetadataReviewDialog> createState() =>
      _OnlineMetadataReviewDialogState();
}

class _OnlineMetadataReviewDialogState
    extends State<OnlineMetadataReviewDialog> {
  EditorialSession get session => widget.session;
  late final OnlineMetadataSearcher _searcher =
      widget.searcher ?? OnlineMetadataClient();
  late final TextEditingController _query;
  final _reviewScroll = ScrollController();
  final _candidatesScroll = ScrollController();
  late final String _openedFingerprint;
  late final String _openedRevision;
  late final String _openedDraft;
  OnlineMetadataSource _source = OnlineMetadataSource.ndl;
  OnlineEditionScope _scope = OnlineEditionScope.japanese;
  List<OnlineMetadataMatch> _matches = const [];
  int? _activeIndex;
  Set<EditorialField> _selected = {};
  bool _busy = false;
  bool _showReview = false;
  bool _hasError = false;
  String? _message;
  int _requestSerial = 0;

  @override
  void initState() {
    super.initState();
    _openedFingerprint = session.document.fingerprint;
    _openedRevision = session.state.revision;
    _openedDraft = jsonEncode(session.history.current.toJson());
    _query = TextEditingController(text: _initialQuery());
  }

  String _initialQuery() {
    final fields = session.displayedFields;
    final isbn =
        fields[_scope == OnlineEditionScope.japanese
            ? EditorialField.japaneseIsbn
            : EditorialField.isbn];
    if (normalizeOnlineIsbn(isbn) != null) return isbn!;
    return (fields[EditorialField.originalTitle] ??
            fields[EditorialField.seriesTitle] ??
            fields[EditorialField.title] ??
            session.initialEntry.series.title)
        .trim();
  }

  OnlineMetadataHints _hints() {
    final fields = session.displayedFields;
    final input = _query.text.trim();
    return OnlineMetadataHints(
      title: normalizeOnlineIsbn(input) != null
          ? (fields[EditorialField.originalTitle] ??
                fields[EditorialField.seriesTitle] ??
                session.initialEntry.series.title)
          : input,
      volume: fields[EditorialField.number] ?? '',
      isbn:
          fields[_scope == OnlineEditionScope.japanese
              ? EditorialField.japaneseIsbn
              : EditorialField.isbn] ??
          '',
      language: fields[EditorialField.language] ?? '',
      publisher:
          fields[_scope == OnlineEditionScope.japanese
              ? EditorialField.japanesePublisher
              : EditorialField.publisher] ??
          '',
      edition: fields[EditorialField.edition] ?? '',
    );
  }

  @override
  void dispose() {
    _requestSerial++;
    if (widget.searcher == null) _searcher.close();
    _query.dispose();
    _reviewScroll.dispose();
    _candidatesScroll.dispose();
    super.dispose();
  }

  void _invalidate() {
    _requestSerial++;
    _matches = const [];
    _activeIndex = null;
    _selected = {};
    _showReview = false;
    _message = null;
    _hasError = false;
  }

  Future<void> _search() async {
    if (_busy || _query.text.trim().isEmpty) return;
    final hints = _hints();
    final source = _source;
    final scope = _scope;
    final text = _query.text;
    if (_candidatesScroll.hasClients) _candidatesScroll.jumpTo(0);
    setState(() {
      _invalidate();
      _busy = true;
    });
    final serial = _requestSerial;
    try {
      final found = await _searcher.search(source, text);
      if (!mounted || serial != _requestSerial) return;
      final ranked = rankOnlineMetadata(found, hints, scope: scope);
      setState(() {
        _matches = ranked;
        _message = ranked.isEmpty ? '没有检索到候选。可尝试日文标题、ISBN 或其他来源。' : null;
        _busy = false;
      });
    } catch (error) {
      if (!mounted || serial != _requestSerial) return;
      setState(() {
        _busy = false;
        _hasError = true;
        _message = '检索失败：$error';
      });
    }
  }

  void _selectCandidate(int index) {
    if (_activeIndex == index) {
      setState(() => _showReview = true);
      return;
    }
    final match = _matches[index];
    final fields = session.displayedFields;
    final selected = <EditorialField>{};
    if (!match.blocked) {
      for (final entry in match.candidate.proposals(_scope).entries) {
        if (!session.history.current.metadata.containsKey(entry.key) &&
            (fields[entry.key]?.trim().isEmpty ?? true)) {
          selected.add(entry.key);
        }
      }
    }
    if (_reviewScroll.hasClients) _reviewScroll.jumpTo(0);
    setState(() {
      _activeIndex = index;
      _selected = selected;
      _showReview = true;
      _message = null;
      _hasError = false;
    });
  }

  void _apply() {
    final index = _activeIndex;
    if (_busy || index == null || _selected.isEmpty) return;
    try {
      if (!session.documentIsCurrent ||
          session.document.fingerprint != _openedFingerprint ||
          session.state.revision != _openedRevision ||
          session.catalog.editorialState(session.id).revision !=
              _openedRevision ||
          jsonEncode(session.history.current.toJson()) != _openedDraft) {
        throw StateError('书库资料或文件版本已发生变化，请重新打开整理器后检索。');
      }
      stageOnlineFields(session.history, _matches[index], _scope, _selected);
      Navigator.pop(context, true);
    } catch (error) {
      setState(() {
        _hasError = true;
        _message = '未采用候选：$error';
      });
    }
  }

  Widget _candidateList() {
    final palette = CNPalette.of(context);
    if (_busy) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_matches.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _hasError ? '请检查网络或更换信息源后重试。' : '选择数据源，搜索书名或 ISBN。',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      );
    }
    return Scrollbar(
      controller: _candidatesScroll,
      child: ListView.builder(
        controller: _candidatesScroll,
        itemCount: _matches.length,
        itemBuilder: (context, index) {
          final item = _matches[index];
          final candidate = item.candidate;
          return ListTile(
            key: ValueKey(('online-candidate', candidate.source, candidate.id)),
            dense: true,
            selected: index == _activeIndex,
            selectedTileColor: palette.selected,
            title: Text(
              candidate.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              '${candidate.isVolume ? '逐卷书目' : '系列资料'}'
              '${candidate.volume.isEmpty ? '' : ' · 第 ${candidate.volume} 卷'}'
              '${candidate.isbn.isEmpty ? '' : '\nISBN ${candidate.isbn}'}'
              '\n匹配参考 ${(item.score * 100).round()}${item.blocked ? ' · 身份冲突' : ''}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: item.blocked
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : null,
            ),
            trailing: const Icon(CupertinoIcons.chevron_right, size: 14),
            onTap: () => _selectCandidate(index),
          );
        },
      ),
    );
  }

  Widget _reviewPanel() {
    final index = _activeIndex;
    if (index == null) return const Center(child: Text('选择候选后逐字段核对。'));
    final match = _matches[index];
    final candidate = match.candidate;
    final fields = session.displayedFields;
    final proposals = candidate.proposals(_scope);
    final small = Theme.of(context).textTheme.bodySmall;
    final errorColor = Theme.of(context).colorScheme.error;
    return Scrollbar(
      controller: _reviewScroll,
      child: ListView(
        key: const ValueKey('online-metadata-review'),
        controller: _reviewScroll,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        children: [
          Text(candidate.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            '${candidate.source.label} · ${candidate.isVolume ? '单行本书目' : '作品级资料'}',
            style: small,
          ),
          if (candidate.catalogEdition.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '书目版次：${candidate.catalogEdition}（不修改日版／台版资源分组）',
                style: small,
              ),
            ),
          if (candidate.publicationDate.isNotEmpty &&
              !isCompleteOnlineDate(candidate.publicationDate))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '来源日期：${candidate.publicationDate}（精度不足，不补造具体日期）',
                style: small,
              ),
            ),
          if (candidate.url.isNotEmpty)
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    candidate.url,
                    maxLines: 2,
                    style: small,
                  ),
                ),
                IconButton(
                  tooltip: '复制来源链接',
                  style: CNCompactWindowToolbar.buttonStyle(context),
                  icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
                  onPressed: () =>
                      Clipboard.setData(ClipboardData(text: candidate.url)),
                ),
              ],
            ),
          if (match.evidence.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('匹配依据：${match.evidence.join('；')}', style: small),
            ),
          if (match.warnings.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                match.warnings.join('；'),
                style: TextStyle(
                  color: match.blocked
                      ? errorColor
                      : CNPalette.of(context).textSecondary,
                ),
              ),
            ),
          if (match.blocked)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '身份不一致，已禁止采用。请调整检索条件后重新核对。',
                style: TextStyle(color: errorColor),
              ),
            ),
          const Divider(height: 20),
          if (proposals.isEmpty) const Text('此候选没有可采用的字段。'),
          for (final entry in proposals.entries)
            CNCheckboxListTile(
              key: ValueKey('online-field-${entry.key.name}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _selected.contains(entry.key),
              onChanged: match.blocked
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        _selected.add(entry.key);
                      } else {
                        _selected.remove(entry.key);
                      }
                    }),
              title: Text(
                entry.key.label,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                '当前：${fields[entry.key] ?? '（空）'}\n候选：${entry.value}'
                '${session.history.current.metadata.containsKey(entry.key) ? '\n已人工编辑或明确清空，须主动勾选覆盖' : ''}',
                maxLines: 7,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  Widget _controls() => Column(
    children: [
      Row(
        children: [
          Expanded(
            child: CNDropdownButtonFormField<OnlineMetadataSource>(
              key: const ValueKey('online-source'),
              isExpanded: true,
              initialValue: _source,
              decoration: const InputDecoration(
                labelText: '信息源',
                isDense: true,
              ),
              items: [
                for (final source in OnlineMetadataSource.values)
                  DropdownMenuItem(
                    value: source,
                    child: Text(
                      source.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (source) {
                      if (source != null && source != _source) {
                        setState(() {
                          _source = source;
                          _invalidate();
                        });
                      }
                    },
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: CNDropdownButtonFormField<OnlineEditionScope>(
              key: const ValueKey('online-scope'),
              isExpanded: true,
              initialValue: _scope,
              decoration: const InputDecoration(
                labelText: '采用目标',
                isDense: true,
              ),
              items: [
                for (final scope in OnlineEditionScope.values)
                  DropdownMenuItem(
                    value: scope,
                    child: Text(
                      scope.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (scope) {
                      if (scope != null && scope != _scope) {
                        setState(() {
                          _scope = scope;
                          _query.text = _initialQuery();
                          _invalidate();
                        });
                      }
                    },
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          Expanded(
            child: TextField(
              controller: _query,
              enabled: !_busy,
              maxLength: 160,
              decoration: const InputDecoration(
                labelText: '书名 / ISBN',
                hintText: '日文原名或 ISBN',
                isDense: true,
                counterText: '',
              ),
              onChanged: (_) => setState(_invalidate),
              onSubmitted: (_) => unawaited(_search()),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _search,
            icon: const Icon(CupertinoIcons.search, size: 16),
            label: const Text('检索'),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => CNDialog(
    title: const Text('在线匹配单本资料'),
    maxWidth: 920,
    scrollable: false,
    content: SizedBox(
      width: 850,
      height: 560,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 610;
          final detailOnly = compact && _showReview;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!detailOnly) ...[
                if (constraints.maxHeight >= 330) ...[
                  Text(
                    '逐字段确认；日版出版参考与当前文件版别分开保存。',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                ],
                _controls(),
              ] else
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const ValueKey('online-back-to-candidates'),
                    onPressed: () => setState(() => _showReview = false),
                    icon: const Icon(CupertinoIcons.chevron_left, size: 14),
                    label: Text('返回候选（${_matches.length}）'),
                  ),
                ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _message!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _hasError
                            ? Theme.of(context).colorScheme.error
                            : CNPalette.of(context).textSecondary,
                      ),
                    ),
                  ),
                ),
              const Divider(height: 12),
              Expanded(
                child: compact
                    ? (_showReview ? _reviewPanel() : _candidateList())
                    : Row(
                        children: [
                          SizedBox(width: 280, child: _candidateList()),
                          const VerticalDivider(width: 12),
                          Expanded(child: _reviewPanel()),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('取消'),
      ),
      FilledButton.icon(
        onPressed:
            _busy ||
                _selected.isEmpty ||
                _activeIndex == null ||
                _matches[_activeIndex!].blocked
            ? null
            : _apply,
        icon: const Icon(CupertinoIcons.checkmark, size: 16),
        label: Text('采用 ${_selected.length} 项到草稿'),
      ),
    ],
  );
}
