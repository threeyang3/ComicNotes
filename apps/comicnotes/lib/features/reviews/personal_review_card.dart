import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'personal_review.dart';
import 'personal_review_store.dart';

class PersonalReviewCard extends StatefulWidget {
  const PersonalReviewCard({
    super.key,
    required this.store,
    required this.target,
    required this.title,
    this.onChanged,
    this.loadBangumi,
    this.compact = false,
  });

  final PersonalReviewStore store;
  final ReviewTarget target;
  final String title;
  final VoidCallback? onChanged;
  final Future<ReviewSourceSnapshot?> Function()? loadBangumi;
  final bool compact;

  @override
  State<PersonalReviewCard> createState() => _PersonalReviewCardState();
}

class _PersonalReviewCardState extends State<PersonalReviewCard> {
  bool _loading = false;
  String? _message;
  int _request = 0;

  Future<void> _edit() async {
    if (await showPersonalReviewEditor(
          context,
          store: widget.store,
          target: widget.target,
          title: widget.title,
        ) &&
        mounted) {
      widget.onChanged?.call();
    }
  }

  Future<void> _showConflicts() async {
    final target = widget.target;
    final store = widget.store;
    final conflict = store.conflictFor(target);
    if (conflict == null) return;
    final selected = await _chooseReviewConflict(context, conflict);
    if (selected == null ||
        !mounted ||
        widget.target != target ||
        widget.store != store) {
      return;
    }
    try {
      store.resolveConflict(
        target,
        selected.key,
        expectedToken: conflict.token,
      );
      setState(() => _message = tr('已保存选择，其他设备同步后也会采用此评价。'));
      widget.onChanged?.call();
    } catch (error) {
      setState(() => _message = _reviewError(error));
      if (widget.compact) {
        cnShowNotice(
          context,
          CNNotice(title: _reviewError(error), kind: CNNoticeKind.warning),
        );
      }
    }
  }

  Future<void> _showSources() => showDialog<void>(
    context: context,
    builder: (dialogContext) => CNDialog(
      title: Text(tr('来源评价')),
      content: SizedBox(
        width: 460,
        child: PersonalReviewCard(
          store: widget.store,
          target: widget.target,
          title: widget.title,
          loadBangumi: widget.loadBangumi,
          onChanged: widget.onChanged,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(tr('完成')),
        ),
      ],
    ),
  );

  Widget _compactReview(PersonalReview? review, {required bool hasSources}) {
    final palette = CNPalette.of(context);
    final hasReview = review?.hasContent == true;
    final rating = hasReview ? review?.rating : null;
    final comment = hasReview ? review!.comment : '';
    final editTooltip = hasReview ? tr('编辑我的评价') : tr('写评价');
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (rating != null)
              Tooltip(
                message: editTooltip,
                child: TextButton.icon(
                  onPressed: _edit,
                  icon: const CNSystemSymbol(
                    'star',
                    fallback: CupertinoIcons.star,
                    size: 14,
                  ),
                  label: Text(personalRatingLabel(rating)),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.textSecondary,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: CNTypography.bodySecondary,
                  ),
                ),
              )
            else if (comment.isEmpty)
              IconButton(
                tooltip: editTooltip,
                onPressed: _edit,
                style: CNCompactWindowToolbar.buttonStyle(context),
                icon: const Icon(CupertinoIcons.text_bubble, size: 16),
              ),
            if (widget.loadBangumi != null || hasSources)
              IconButton(
                tooltip: tr('来源评价'),
                onPressed: _showSources,
                style: CNCompactWindowToolbar.buttonStyle(context),
                icon: const Icon(CupertinoIcons.cloud_download, size: 16),
              ),
            if (widget.store.conflictFor(widget.target) != null)
              IconButton(
                tooltip: tr('核对评价冲突'),
                onPressed: _showConflicts,
                style: CNCompactWindowToolbar.buttonStyle(context),
                icon: const CNSystemSymbol(
                  'arrow.left.arrow.right',
                  fallback: CupertinoIcons.arrow_right_arrow_left,
                  size: 15,
                ),
              ),
          ],
        ),
        if (comment.isNotEmpty)
          Tooltip(
            message: editTooltip,
            child: TextButton(
              onPressed: _edit,
              style: TextButton.styleFrom(
                foregroundColor: palette.textSecondary,
                padding: const EdgeInsets.symmetric(vertical: 6),
                minimumSize: const Size(0, 32),
                alignment: Alignment.centerLeft,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: CNTypography.bodySecondary.copyWith(height: 1.45),
              ),
              child: Text(
                comment,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
      ],
    );
  }

  @override
  void didUpdateWidget(covariant PersonalReviewCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target != widget.target || oldWidget.store != widget.store) {
      _request++;
      _loading = false;
      _message = null;
    }
  }

  Future<void> _loadBangumi() async {
    if (_loading || widget.loadBangumi == null) return;
    final target = widget.target;
    final store = widget.store;
    final request = ++_request;
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final snapshot = await widget.loadBangumi!();
      if (!mounted || request != _request) return;
      if (snapshot == null) {
        setState(() => _message = tr('当前账号没有此条目的收藏评价。'));
        return;
      }
      if (snapshot.source.provider != ReviewSourceProvider.bangumi) {
        throw FormatException(tr('读取的评价来源不匹配。'));
      }
      store.linkSource(target, snapshot.source);
      store.recordSourceSnapshot(target, snapshot);
      setState(() => _message = tr('已读取来源评价，核对后可采纳为我的评价。'));
    } catch (error) {
      if (mounted && request == _request) {
        setState(() => _message = _reviewError(error));
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  Future<void> _adopt(ReviewSourceSnapshot snapshot) async {
    final store = widget.store;
    final target = widget.target;
    final revision = store.get(target)?.revision ?? 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => CNDialog(
        title: Text(tr('采纳来源评价')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              trf('将 {provider} 的以下内容用于《{title}》：', {
                'provider': snapshot.source.provider.label,
                'title': widget.title,
              }),
            ),
            const SizedBox(height: 12),
            _snapshotText(snapshot),
            const SizedBox(height: 12),
            Text(tr('来源中提供的字段将替换当前评价；未提供的字段保留。')),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('确认采纳')),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        widget.target != target ||
        widget.store != store) {
      return;
    }
    try {
      store.adoptSource(
        target,
        snapshot.source,
        expectedRevision: revision,
        expectedSourceRevision: snapshot.sourceRevision,
      );
      setState(() => _message = tr('已保存为我的评价。'));
      widget.onChanged?.call();
    } catch (error) {
      setState(() => _message = _reviewError(error));
    }
  }

  Future<void> _unlink(ReviewSourceIdentity source) async {
    final target = widget.target;
    final store = widget.store;
    final confirmed = await cnConfirm(
      context,
      title: tr('解除评价来源关联'),
      message: tr('移除此来源的关联和已读取副本，保留已经保存的我的评价。'),
      confirm: tr('解除关联'),
      destructive: true,
    );
    if (confirmed != true ||
        !mounted ||
        widget.target != target ||
        widget.store != store) {
      return;
    }
    // A refresh that started before this explicit disconnect must not restore
    // the link when its network response arrives later.
    _request++;
    setState(() {
      _loading = false;
      _message = null;
    });
    store.unlinkSource(target, source);
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final review = widget.store.get(widget.target);
      final hasReview = review?.hasContent == true;
      final sources = widget.store.linkedSources(widget.target);
      if (widget.compact) {
        return _compactReview(review, hasSources: sources.isNotEmpty);
      }
      return CNSurfaceCard(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  widget.target.kind == ReviewTargetKind.series
                      ? tr('我的系列评价')
                      : tr('我的单本评价'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                Text(personalRatingLabel(hasReview ? review?.rating : null)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              hasReview && review!.comment.isNotEmpty
                  ? review.comment
                  : tr('记录读后的感受，也可以只评分或只写短评。'),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  onPressed: _edit,
                  icon: const CNSystemSymbol(
                    'square.and.pencil',
                    fallback: CupertinoIcons.square_pencil,
                    size: 16,
                  ),
                  label: Text(hasReview ? tr('编辑我的评价') : tr('写评价')),
                ),
                if (widget.store.conflictFor(widget.target)
                    case final conflict?)
                  TextButton.icon(
                    onPressed: _showConflicts,
                    icon: const CNSystemSymbol(
                      'arrow.left.arrow.right',
                      fallback: CupertinoIcons.arrow_right_arrow_left,
                      size: 16,
                    ),
                    label: Text(
                      trf('核对评价冲突（{count}）', {
                        'count': conflict.candidates.length,
                      }),
                    ),
                  ),
                if (widget.loadBangumi != null)
                  TextButton.icon(
                    onPressed: _loading ? null : _loadBangumi,
                    icon: _loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const CNSystemSymbol(
                            'icloud.and.arrow.down',
                            fallback: CupertinoIcons.cloud_download,
                            size: 16,
                          ),
                    label: Text(_loading ? tr('读取中…') : tr('读取 Bangumi 我的评价')),
                  ),
              ],
            ),
            if (_message != null) ...[
              const SizedBox(height: 4),
              Text(_message!, style: Theme.of(context).textTheme.bodySmall),
            ],
            for (final source in sources) ...[
              Divider(
                height: 24,
                thickness: .5,
                color: CNPalette.of(context).separator.withValues(alpha: .55),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      trf(
                        '{provider} 来源副本 · 账号 {account}\n{entityType} {entityId}',
                        {
                          'provider': source.provider.label,
                          'account': source.accountScope,
                          'entityType': switch (source.entityType) {
                            'subject' => tr('条目'),
                            'work' => tr('作品'),
                            _ => tr('系列'),
                          },
                          'entityId': source.entityId,
                        },
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  IconButton(
                    tooltip: tr('解除评价来源关联'),
                    onPressed: () => _unlink(source),
                    icon: const CNSystemSymbol(
                      'link.badge.minus',
                      fallback: CupertinoIcons.link,
                      size: 16,
                    ),
                  ),
                ],
              ),
              if (widget.store.sourceSnapshot(widget.target, source)
                  case final snapshot?) ...[
                _snapshotText(snapshot, maxLines: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed:
                        snapshot.deleted ||
                            snapshot.hasRating ||
                            snapshot.hasComment
                        ? () => _adopt(snapshot)
                        : null,
                    child: Text(tr('采纳为我的评价')),
                  ),
                ),
              ] else
                Text(tr('尚未读取来源评价。')),
            ],
          ],
        ),
      );
    },
  );
}

Future<PersonalReviewConflictCandidate?> _chooseReviewConflict(
  BuildContext context,
  PersonalReviewConflict conflict,
) async {
  final help = tr('各设备的评价和清除状态均已保留。核对完整内容后选择要继续使用的版本；稍后处理会保留全部候选。');
  if (CNNativeForms.available) {
    late final CNNativePanel panel;
    panel = CNNativePanel(
      title: tr('评价同步冲突'),
      items: [
        {'label': help},
        for (var index = 0; index < conflict.candidates.length; index++) ...[
          {
            'type': 'heading',
            'label': trf('候选 {index}', {'index': index + 1}),
          },
          {'label': _reviewConflictDetails(conflict.candidates[index])},
          {
            'type': 'button',
            'id': conflict.candidates[index].key,
            'label': conflict.candidates[index].deleted
                ? tr('保留清除状态')
                : tr('保留这个评价'),
          },
        ],
      ],
      onAction: (id, _) => panel.close(id),
    );
    final key = await panel.show();
    return conflict.candidates.where((row) => row.key == key).firstOrNull;
  }
  if (!context.mounted) return null;
  return showDialog<PersonalReviewConflictCandidate>(
    context: context,
    builder: (dialogContext) => CNDialog(
      title: Text(tr('评价同步冲突')),
      content: SizedBox(
        width: 560,
        height: 420,
        child: ListView(
          children: [
            Text(help),
            for (var index = 0; index < conflict.candidates.length; index++)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      trf('候选 {index}', {'index': index + 1}),
                      style: Theme.of(dialogContext).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    SelectableText(
                      _reviewConflictDetails(conflict.candidates[index]),
                    ),
                    TextButton(
                      key: ValueKey(
                        'review-conflict-${conflict.candidates[index].key}',
                      ),
                      onPressed: () => Navigator.pop(
                        dialogContext,
                        conflict.candidates[index],
                      ),
                      child: Text(
                        conflict.candidates[index].deleted
                            ? tr('保留清除状态')
                            : tr('保留这个评价'),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(tr('稍后处理')),
        ),
      ],
    ),
  );
}

String _reviewConflictDetails(PersonalReviewConflictCandidate row) => [
  if (row.updatedAt.millisecondsSinceEpoch != 0)
    row.updatedAt.toLocal().toString(),
  if (row.deleted)
    tr('此版本已清除评价。')
  else ...[
    personalRatingLabel(row.rating),
    row.comment.isEmpty ? tr('短评为空') : row.comment,
  ],
].join('\n\n');

Widget _snapshotText(ReviewSourceSnapshot snapshot, {int? maxLines}) => Text(
  snapshot.deleted
      ? tr('来源评价已删除；采纳后会清除我的评价。')
      : [
          if (snapshot.hasRating) personalRatingLabel(snapshot.rating),
          if (snapshot.hasComment)
            snapshot.comment?.isNotEmpty == true
                ? snapshot.comment!
                : tr('短评为空'),
          if (!snapshot.hasRating && !snapshot.hasComment) tr('来源未提供评分或短评。'),
        ].join('\n'),
  maxLines: maxLines,
  overflow: maxLines == null ? null : TextOverflow.ellipsis,
);

Future<bool> showPersonalReviewEditor(
  BuildContext context, {
  required PersonalReviewStore store,
  required ReviewTarget target,
  required String title,
}) async {
  if (CNNativeForms.available) {
    try {
      final previous = store.get(target);
      final revision = previous?.revision ?? 0;
      final canClear = previous != null && !previous.deleted;
      var rating = previous?.rating?.toString() ?? '';
      var comment = previous?.comment ?? '';
      var message = '';
      while (context.mounted) {
        final values = await CNNativeForms.show(
          title: trf('评价《{title}》', {'title': title}),
          message: message,
          submit: tr('保存评价'),
          secondaryAction: canClear ? tr('清除评价') : null,
          fields: [
            {
              'id': 'rating',
              'label': tr('我的评分（0–10）'),
              'help': tr('支持小数；留空表示未评分。'),
              'value': rating,
            },
            {
              'id': 'comment',
              'label': tr('我的短评'),
              'multiline': true,
              'maxLength': 10000,
              'value': comment,
            },
          ],
        );
        if (values == null || !context.mounted) return false;
        try {
          if (canClear && values['_secondary'] == true) {
            store.clear(target, expectedRevision: revision);
          } else {
            rating = values['rating'] as String? ?? '';
            comment = values['comment'] as String? ?? '';
            final error = _ratingError(rating);
            if (error != null) throw FormatException(error);
            final score = rating.trim();
            store.save(
              target,
              rating: score.isEmpty ? null : double.parse(score),
              comment: comment,
              expectedRevision: revision,
            );
          }
          return true;
        } catch (error) {
          message = _reviewError(error);
        }
      }
      return false;
    } on MissingPluginException {
      // A preview or older host can still use the in-app editor.
    } on PlatformException catch (error) {
      if (context.mounted) {
        cnShowNotice(
          context,
          CNNotice(
            title: error.message ?? _reviewError(error),
            kind: CNNoticeKind.error,
          ),
        );
      }
      return false;
    }
  }
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (_) =>
            _PersonalReviewEditor(store: store, target: target, title: title),
      ) ??
      false;
}

String? _ratingError(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty) return null;
  final rating = double.tryParse(text);
  return rating == null || !rating.isFinite || rating < 0 || rating > 10
      ? tr('请输入 0–10 之间的数值。')
      : null;
}

class _PersonalReviewEditor extends StatefulWidget {
  const _PersonalReviewEditor({
    required this.store,
    required this.target,
    required this.title,
  });
  final PersonalReviewStore store;
  final ReviewTarget target;
  final String title;
  @override
  State<_PersonalReviewEditor> createState() => _PersonalReviewEditorState();
}

class _PersonalReviewEditorState extends State<_PersonalReviewEditor> {
  final _form = GlobalKey<FormState>();
  late final _previous = widget.store.get(widget.target);
  late final _rating = TextEditingController(
    text: _previous?.rating?.toString() ?? '',
  );
  late final _comment = TextEditingController(text: _previous?.comment ?? '');
  String? _error;

  void _save({bool clear = false}) {
    if (!clear && !_form.currentState!.validate()) return;
    try {
      if (clear) {
        widget.store.clear(
          widget.target,
          expectedRevision: _previous?.revision ?? 0,
        );
      } else {
        widget.store.save(
          widget.target,
          rating: _rating.text.trim().isEmpty
              ? null
              : double.parse(_rating.text.trim()),
          comment: _comment.text,
          expectedRevision: _previous?.revision ?? 0,
        );
      }
      Navigator.pop(context, true);
    } catch (error) {
      setState(() => _error = _reviewError(error));
    }
  }

  @override
  void dispose() {
    _rating.dispose();
    _comment.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(trf('评价《{title}》', {'title': widget.title})),
    content: SizedBox(
      width: 460,
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFormField(
              controller: _rating,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: tr('我的评分（0–10）'),
                helperText: tr('支持小数；留空表示未评分。'),
              ),
              validator: _ratingError,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _comment,
              minLines: 4,
              maxLines: 8,
              maxLength: 10000,
              decoration: InputDecoration(labelText: tr('我的短评')),
              validator: (value) {
                try {
                  validatePersonalComment(value ?? '');
                  return null;
                } on FormatException catch (error) {
                  return error.message;
                }
              },
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      if (_previous != null && !_previous.deleted)
        TextButton(
          onPressed: () => _save(clear: true),
          child: Text(tr('清除评价')),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(tr('取消')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('保存评价'))),
    ],
  );
}

String _reviewError(Object error) => switch (error) {
  ReviewConflictException(:final message) => message,
  FormatException(:final message) => message,
  _ => tr('评价操作未完成，请重试。'),
};
