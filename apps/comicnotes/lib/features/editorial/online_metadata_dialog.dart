import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'editorial_session.dart';
import 'online_metadata_client.dart';
import 'online_metadata_match.dart';

/// An explicit review surface inside the existing editorial flow. Sources are
/// selected by users; they are never queried by background library scanning.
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
  late final String _openedFingerprint;
  late final String _openedRevision;
  late final String _openedDraft;

  OnlineMetadataSource _source = OnlineMetadataSource.ndl;
  OnlineEditionScope _scope = OnlineEditionScope.japanese;
  List<OnlineMetadataMatch> _matches = const [];
  int? _activeIndex;
  Set<EditorialField> _selected = {};
  bool _busy = false;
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
    final isbn =
        fields[_scope == OnlineEditionScope.japanese
            ? EditorialField.japaneseIsbn
            : EditorialField.isbn] ??
        '';
    final input = _query.text.trim();
    final queryIsIsbn = normalizeOnlineIsbn(input) != null;
    return OnlineMetadataHints(
      title: queryIsIsbn
          ? (fields[EditorialField.originalTitle] ??
                fields[EditorialField.seriesTitle] ??
                session.initialEntry.series.title)
          : input,
      volume: fields[EditorialField.number] ?? '',
      isbn: isbn,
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
    super.dispose();
  }

  void _resetForSource(OnlineMetadataSource source) {
    setState(() {
      _source = source;
      _requestSerial++;
      _matches = const [];
      _activeIndex = null;
      _selected = {};
      _message = null;
      _busy = false;
    });
  }

  void _changeScope(OnlineEditionScope scope) {
    setState(() {
      _scope = scope;
      _requestSerial++;
      _query.text = _initialQuery();
      _matches = const [];
      _activeIndex = null;
      _selected = {};
      _message = null;
      _busy = false;
    });
  }

  Future<void> _search() async {
    if (_busy || _query.text.trim().isEmpty) return;
    final serial = ++_requestSerial;
    final source = _source, scope = _scope;
    final hints = _hints();
    setState(() {
      _busy = true;
      _matches = const [];
      _activeIndex = null;
      _selected = {};
      _message = null;
    });
    try {
      final found = await _searcher.search(source, _query.text);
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
        _message = '检索失败：$error';
      });
    }
  }

  void _selectCandidate(int index) {
    final match = _matches[index];
    final autoSelected = <EditorialField>{};
    if (!match.blocked) {
      for (final entry in match.candidate.proposals(_scope).entries) {
        final existing = session.displayedFields[entry.key];
        // Includes deliberate clears and user-modified data; explicit opt-in
        // is mandatory before such a value can be replaced.
        if (!session.history.current.metadata.containsKey(entry.key) &&
            (existing == null || existing.trim().isEmpty)) {
          autoSelected.add(entry.key);
        }
      }
    }
    setState(() {
      _activeIndex = index;
      _selected = autoSelected;
      _message = null;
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
      setState(() => _message = '未采用候选：$error');
    }
  }

  Widget _candidateTile(OnlineMetadataMatch item, int index) {
    final selected = index == _activeIndex;
    final blocked = item.blocked;
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
      color: selected
          ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .4)
          : null,
      child: ListTile(
        dense: true,
        selected: selected,
        title: Text(
          item.candidate.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${item.candidate.isVolume ? '逐卷书目' : '系列资料'}${item.candidate.volume.isEmpty ? '' : ' · 第 ${item.candidate.volume} 卷'}${item.candidate.isbn.isEmpty ? '' : '\nISBN ${item.candidate.isbn}'}\n匹配参考 ${(item.score * 100).round()}${blocked ? ' · 身份冲突' : ''}',
          maxLines: 4,
          style: TextStyle(
            color: blocked ? Theme.of(context).colorScheme.error : null,
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _selectCandidate(index),
      ),
    );
  }

  Widget _candidateList() => _busy
      ? const Center(child: CircularProgressIndicator())
      : _matches.isEmpty
      ? Center(
          child: Text(
            _message == null ? '选择数据源并搜索书名或 ISBN' : '没有可显示的候选',
            textAlign: TextAlign.center,
          ),
        )
      : ListView.builder(
          itemCount: _matches.length,
          itemBuilder: (context, index) =>
              _candidateTile(_matches[index], index),
        );

  Widget _reviewPanel() {
    final index = _activeIndex;
    if (index == null) {
      return const Center(child: Text('选择左侧候选，逐字段核对后采用。'));
    }
    final match = _matches[index];
    final candidate = match.candidate;
    final proposals = candidate.proposals(_scope);
    final fields = session.displayedFields;
    final colors = Theme.of(context).colorScheme;
    return ListView(
      key: const ValueKey('online-metadata-review'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      children: [
        Text(candidate.title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          candidate.source.label +
              (candidate.isVolume ? ' · 单行本书目' : ' · 作品级资料'),
        ),
        if (candidate.catalogEdition.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('书目版次：${candidate.catalogEdition}（不会修改当前的日版／台版资源分组）'),
          ),
        if (candidate.publicationDate.isNotEmpty &&
            !isCompleteOnlineDate(candidate.publicationDate))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '来源日期：${candidate.publicationDate}（精度不足，不填入 YYYY-MM-DD）',
            ),
          ),
        if (candidate.url.isNotEmpty)
          Row(
            children: [
              Expanded(
                child: SelectableText(
                  candidate.url,
                  maxLines: 2,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              IconButton(
                tooltip: '复制来源链接',
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: candidate.url)),
              ),
            ],
          ),
        if (match.evidence.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '匹配依据：${match.evidence.join('；')}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (match.warnings.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              match.warnings.join('；'),
              style: TextStyle(color: colors.error),
            ),
          ),
        if (match.blocked)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '身份不一致，已禁止采用。请修改检索条件并重新核对。',
              style: TextStyle(color: colors.error),
            ),
          ),
        const Divider(height: 20),
        if (proposals.isEmpty) const Text('这一条来源没有适合当前整理字段的内容。'),
        for (final entry in proposals.entries)
          CheckboxListTile(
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
              '当前：${fields[entry.key] ?? '（空）'}\n候选：${entry.value}${session.history.current.metadata.containsKey(entry.key) ? '\n已人工编辑或明确清空，须主动勾选覆盖' : ''}',
              maxLines: 7,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final width = math.max(260.0, math.min(850.0, size.width - 48));
    final height = math.max(270.0, math.min(570.0, size.height * .7));
    final compact = width < 610;
    return CNDialog(
      title: const Text('在线匹配单本资料'),
      maxWidth: 920,
      content: SizedBox(
        width: width,
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '仅手动检索、逐字段确认。日版出版参考与当前文件版别分开保存。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: compact ? width : 260,
                  child: DropdownButtonFormField<OnlineMetadataSource>(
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
                          child: Text(source.label),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (source) {
                            if (source != null) _resetForSource(source);
                          },
                  ),
                ),
                SizedBox(
                  width: compact ? width : 260,
                  child: DropdownButtonFormField<OnlineEditionScope>(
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
                          child: Text(scope.label),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (scope) {
                            if (scope != null) _changeScope(scope);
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
                      hintText: '建议用日文原名或 ISBN',
                      isDense: true,
                      counterText: '',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {
                      _matches = const [];
                      _activeIndex = null;
                      _selected = {};
                      _message = null;
                    }),
                    onSubmitted: (_) => unawaited(_search()),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _search,
                  icon: const Icon(Icons.search, size: 18),
                  label: const Text('检索'),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  _message!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const Divider(height: 12),
            Expanded(
              child: compact
                  ? Column(
                      children: [
                        SizedBox(
                          height: math.min(170.0, height * .34),
                          child: _candidateList(),
                        ),
                        const Divider(height: 6),
                        Expanded(child: _reviewPanel()),
                      ],
                    )
                  : Row(
                      children: [
                        SizedBox(width: 285, child: _candidateList()),
                        const VerticalDivider(width: 12),
                        Expanded(child: _reviewPanel()),
                      ],
                    ),
            ),
          ],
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
          icon: const Icon(Icons.check),
          label: Text('采用 ${_selected.length} 项到草稿'),
        ),
      ],
    );
  }
}
