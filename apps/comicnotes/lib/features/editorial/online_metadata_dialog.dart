import 'dart:async';
import 'dart:convert';

import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../library/import_title.dart';
import 'editorial_session.dart';
import 'online_metadata_client.dart';
import 'online_metadata_match.dart';

enum OnlineMetadataReviewResult { saved, draft }

/// Explicit review of selected fields, with the option to save or keep editing.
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
  late final bool _openedWithDraft;
  late OnlineMetadataSource _source;
  late OnlineEditionScope _scope;
  List<OnlineMetadataMatch> _matches = const [];
  int? _activeIndex;
  Set<EditorialField> _selected = {};
  bool _busy = false;
  bool _loadingPublisher = false;
  bool _saving = false;
  bool get _working => _busy || _loadingPublisher || _saving;
  bool get _canAccept =>
      !_working &&
      _selected.isNotEmpty &&
      _activeIndex != null &&
      !_matches[_activeIndex!].blocked;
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
    _openedWithDraft = session.dirty;
    final suggested = recommendedOnlineMetadataLookup(
      session.initialEntry,
      edition: session.displayedFields[EditorialField.edition],
    );
    _source = suggested.source;
    _scope = suggested.scope;
    _query = TextEditingController(text: _initialQuery());
    if (_query.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_search());
      });
    }
  }

  String _initialQuery() {
    final fields = session.displayedFields;
    final isbn =
        fields[_scope == OnlineEditionScope.japanese
            ? EditorialField.japaneseIsbn
            : EditorialField.isbn];
    if (normalizeOnlineIsbn(isbn) != null) return isbn!;
    return _lookupTitle(fields);
  }

  String _lookupTitle(Map<EditorialField, String?> fields) =>
      ((_source == OnlineMetadataSource.taiwanIsbn
                  ? null
                  : fields[EditorialField.originalTitle]) ??
              fields[EditorialField.seriesTitle] ??
              fields[EditorialField.title] ??
              session.initialEntry.series.title)
          .trim();

  OnlineMetadataHints _hints() {
    final fields = session.displayedFields;
    final input = _query.text.trim();
    return OnlineMetadataHints(
      title: normalizeOnlineIsbn(input) != null ? _lookupTitle(fields) : input,
      volume: fields[EditorialField.number] ?? '',
      searchedIsbn: normalizeOnlineIsbn(input) ?? '',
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
      edition: onlineMetadataEditionLabels(
        session.initialEntry,
        edition: fields[EditorialField.edition],
      ).join(' · '),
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
    if (_working || _query.text.trim().isEmpty) return;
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
      final found = await _searcher.search(
        source,
        text,
        volume: int.tryParse(hints.volume.trim()),
      );
      if (!mounted || serial != _requestSerial) return;
      final ranked = rankOnlineMetadata(found, hints, scope: scope);
      setState(() {
        _matches = ranked;
        _message = ranked.isEmpty
            ? (source == OnlineMetadataSource.taiwanIsbn
                  ? tr('没有检索到候选。可尝试繁体书名或 ISBN。')
                  : tr('没有检索到候选。可尝试日文标题、ISBN 或其他来源。'))
            : null;
        _busy = false;
      });
    } catch (error) {
      if (!mounted || serial != _requestSerial) return;
      setState(() {
        _busy = false;
        _hasError = true;
        _message = trf('检索失败：{error}', {'error': error});
      });
    }
  }

  Set<EditorialField> _initialFields(OnlineMetadataMatch match) {
    if (match.blocked) return {};
    final fields = session.displayedFields;
    final draft = session.history.current.metadata;
    bool canFill(EditorialField field) {
      if (draft.containsKey(field)) return false;
      final existing = fields[field]?.trim() ?? '';
      if (existing.isEmpty) return true;
      if (field != EditorialField.title) return false;
      final number = int.tryParse(fields[EditorialField.number] ?? '');
      if (number == null) return false;
      final generated = ImportTitle.volumeLabel(number);
      final edition = fields[EditorialField.edition];
      // Generated import labels are placeholders. Existing custom names
      // and edits made in the draft still require explicit selection.
      return existing == generated ||
          existing == '$edition · $generated' ||
          existing == session.initialEntry.series.title;
    }

    return match.proposals(_scope).keys.where(canFill).toSet();
  }

  Future<void> _selectCandidate(int index) async {
    if (_working) return;
    if (_activeIndex == index) {
      setState(() => _showReview = true);
      return;
    }
    final match = _matches[index];
    final searcher = _searcher;
    final lookup = searcher is OnlinePublisherLookup
        ? searcher as OnlinePublisherLookup
        : null;
    final supplement =
        !match.blocked &&
        match.publisherVolume == null &&
        (lookup?.supportsPublisher(match.candidate) ?? false);
    if (_reviewScroll.hasClients) _reviewScroll.jumpTo(0);
    setState(() {
      _activeIndex = index;
      _selected = _initialFields(match);
      _showReview = true;
      _message = null;
      _hasError = false;
      _loadingPublisher = supplement;
    });
    if (!supplement) return;
    final serial = _requestSerial;
    PublisherVolumeMetadata? book;
    try {
      book = await lookup!.supplementPublisher(match.candidate);
    } on Exception {
      // The catalogue result is still useful if the publisher is unreachable.
    } on StateError {
      // The source may be rate-limited or the dialog may have closed.
    }
    if (!mounted || serial != _requestSerial || index != _activeIndex) return;
    final updated = match.withPublisherVolume(book);
    setState(() {
      _matches = [..._matches]..[index] = updated;
      _selected = _initialFields(updated);
      _loadingPublisher = false;
      if (updated.publisherVolume == null) {
        _message = tr('未取得可核对的出版社资料，仍可采用书目已有字段。');
      }
    });
  }

  Future<void> _apply({required bool save}) async {
    if (!_canAccept) return;
    try {
      if (!session.documentIsCurrent ||
          session.document.fingerprint != _openedFingerprint ||
          session.state.revision != _openedRevision ||
          session.catalog.editorialState(session.id).revision !=
              _openedRevision ||
          !mapEquals(
            session.catalog.libraryEditorialFields(session.id),
            session.expectedLibraryFields,
          ) ||
          jsonEncode(session.history.current.toJson()) != _openedDraft) {
        throw StateError(tr('书库资料或文件版本已发生变化，请重新打开整理器后检索。'));
      }
      final content = onlineFieldsContent(
        session.history.current,
        _matches[_activeIndex!],
        _scope,
        _selected,
      );
      if (!save) {
        session.history.push(content);
        Navigator.pop(context, OnlineMetadataReviewResult.draft);
        return;
      }
      setState(() {
        _saving = true;
        _message = null;
        _hasError = false;
      });
      await session.save(proposedContent: content);
      if (mounted) Navigator.pop(context, OnlineMetadataReviewResult.saved);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _hasError = true;
        _message = save
            ? trf('保存未完成：{error}', {'error': error})
            : trf('未采用候选：{error}', {'error': error});
      });
    }
  }

  Widget _candidateList() {
    final palette = CNPalette.of(context);
    if (_busy) {
      if (Theme.of(context).platform == TargetPlatform.macOS) {
        return Center(
          child: Semantics(
            liveRegion: true,
            label: tr('正在检索书目'),
            child: const CupertinoActivityIndicator(),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_matches.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            _hasError ? tr('请检查网络或更换信息源后重试。') : tr('选择数据源，搜索书名或 ISBN。'),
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
              [
                [
                  candidate.isVolume ? tr('逐卷书目') : tr('系列资料'),
                  if (candidate.volume.isNotEmpty)
                    trf('第 {volume} 卷', {'volume': candidate.volume}),
                ].join(' · '),
                if (candidate.isbn.isNotEmpty) 'ISBN ${candidate.isbn}',
                [
                  trf('匹配参考 {score}', {'score': (item.score * 100).round()}),
                  if (item.exactIsbn) tr('ISBN 一致'),
                  if (item.blocked) tr('身份冲突'),
                ].join(' · '),
              ].join('\n'),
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
    if (index == null) return Center(child: Text(tr('选择候选后逐字段核对。')));
    final match = _matches[index];
    final candidate = match.candidate;
    final fields = session.displayedFields;
    final book = match.publisherVolume;
    final proposals = match.proposals(_scope);
    final small = Theme.of(context).textTheme.bodySmall;
    final errorColor = Theme.of(context).colorScheme.error;
    final kindLabel = candidate.isVolume ? tr('单行本书目') : tr('作品级资料');
    return Scrollbar(
      controller: _reviewScroll,
      child: ListView(
        key: const ValueKey('online-metadata-review'),
        controller: _reviewScroll,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        children: [
          Text(candidate.title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text('${candidate.source.label} · $kindLabel', style: small),
          if (match.traditionalChineseVolume &&
              _scope == OnlineEditionScope.japanese)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(tr('所选资料将保存到日版出版参考。'), style: small),
            ),
          if (candidate.catalogEdition.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                trf('书目版次：{edition}（不修改日版／台版资源分组）', {
                  'edition': candidate.catalogEdition,
                }),
                style: small,
              ),
            ),
          if (_loadingPublisher)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(tr('正在按 ISBN 核对出版社资料…')),
            ),
          if (book != null) ...[
            const SizedBox(height: 8),
            Text(tr('出版社补全 · 小学館'), style: small),
            _sourceLink(book.url, small),
          ],
          if (candidate.publicationDate.isNotEmpty &&
              !isCompleteOnlineDate(candidate.publicationDate) &&
              !isCompleteOnlineDate(book?.paperReleaseDate ?? ''))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                trf('来源日期：{date}（精度不足，不补造具体日期）', {
                  'date': candidate.publicationDate,
                }),
                style: small,
              ),
            ),
          if (candidate.url.isNotEmpty) _sourceLink(candidate.url, small),
          if (match.evidence.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                trf('匹配依据：{evidence}', {
                  'evidence': match.evidence.join(tr('；')),
                }),
                style: small,
              ),
            ),
          if (match.warnings.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                match.warnings.join(tr('；')),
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
                tr('身份不一致，已禁止采用。请调整检索条件后重新核对。'),
                style: TextStyle(color: errorColor),
              ),
            ),
          const Divider(height: 20),
          if (proposals.isEmpty) Text(tr('此候选没有可采用的字段。')),
          for (final entry in proposals.entries)
            CNCheckboxListTile(
              key: ValueKey('online-field-${entry.key.name}'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _selected.contains(entry.key),
              onChanged: match.blocked || _working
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
                [
                  trf('当前：{value}', {'value': fields[entry.key] ?? tr('（空）')}),
                  trf('候选：{value}', {'value': entry.value}),
                  if (session.history.current.metadata.containsKey(entry.key))
                    tr('已人工编辑或明确清空，须主动勾选覆盖'),
                ].join('\n'),
                maxLines: 7,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }

  Widget _sourceLink(String url, TextStyle? style) => Row(
    children: [
      Expanded(child: SelectableText(url, maxLines: 2, style: style)),
      IconButton(
        tooltip: tr('复制来源链接'),
        style: CNCompactWindowToolbar.buttonStyle(context),
        icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
        onPressed: () => Clipboard.setData(ClipboardData(text: url)),
      ),
    ],
  );

  Widget _lookupStatus(String message) {
    final theme = Theme.of(context);
    final palette = CNPalette.of(context);
    final color = _hasError ? theme.colorScheme.error : palette.textSecondary;
    final text = Text(
      message,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: color),
    );
    return Semantics(
      liveRegion: true,
      child: theme.platform == TargetPlatform.macOS
          ? Container(
              decoration: BoxDecoration(
                color: _hasError
                    ? color.withValues(alpha: .08)
                    : palette.sidebar,
                borderRadius: CNRadius.control,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      _hasError
                          ? CupertinoIcons.exclamationmark_circle
                          : CupertinoIcons.info,
                      color: color,
                      size: 15,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: text),
                ],
              ),
            )
          : text,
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
              decoration: InputDecoration(labelText: tr('信息源'), isDense: true),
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
              onChanged: _working
                  ? null
                  : (source) {
                      if (source != null && source != _source) {
                        setState(() {
                          final previous = _source;
                          _source = source;
                          if (source == OnlineMetadataSource.taiwanIsbn) {
                            _scope = OnlineEditionScope.current;
                            _query.text = _initialQuery();
                          } else if (previous ==
                              OnlineMetadataSource.taiwanIsbn) {
                            _scope = OnlineEditionScope.japanese;
                            _query.text = _initialQuery();
                          }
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
              decoration: InputDecoration(labelText: tr('采用目标'), isDense: true),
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
              onChanged: _working || _source == OnlineMetadataSource.taiwanIsbn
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
              enabled: !_working,
              maxLength: 160,
              decoration: InputDecoration(
                labelText: tr('书名 / ISBN'),
                hintText: _source == OnlineMetadataSource.taiwanIsbn
                    ? tr('繁体书名或 ISBN')
                    : tr('日文原名或 ISBN'),
                isDense: true,
                counterText: '',
              ),
              onChanged: (_) => setState(_invalidate),
              onSubmitted: (_) => unawaited(_search()),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: _working ? null : _search,
            icon: const Icon(CupertinoIcons.search, size: 16),
            label: Text(tr('检索')),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: CNDialog(
      title: Text(tr('在线匹配单本资料')),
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
                      tr('逐字段确认；日版出版参考与当前文件版别分开保存。'),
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
                      label: Text(
                        trf('返回候选（{count}）', {'count': _matches.length}),
                      ),
                    ),
                  ),
                if (_message case final message?)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _lookupStatus(message),
                  ),
                if (_openedWithDraft && _showReview)
                  Text(tr('保存到书库时会一并保存当前整理草稿。')),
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
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(tr('取消')),
        ),
        TextButton(
          onPressed: _canAccept ? () => _apply(save: false) : null,
          child: Text(tr('采用到草稿继续编辑')),
        ),
        FilledButton.icon(
          onPressed: _canAccept && !session.state.hasConflicts
              ? () => _apply(save: true)
              : null,
          icon: const Icon(CupertinoIcons.checkmark, size: 16),
          label: Text(_saving ? tr('正在保存…') : tr('采用并保存到书库')),
        ),
      ],
    ),
  );
}
