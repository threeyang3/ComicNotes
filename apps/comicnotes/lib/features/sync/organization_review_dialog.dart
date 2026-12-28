part of 'drive_conflict_dialog.dart';

const _subjectsPerPage = 12;
const _previousPage = -1, _nextPage = -2;

final class _ReviewCard {
  const _ReviewCard(
    this.title,
    this.detail, {
    this.action,
    this.index,
    this.current = false,
    this.image,
  });
  final String title, detail;
  final String? action;
  final int? index;
  final bool current;
  final Uint8List? image;
}

typedef _ReviewSection = ({
  String title,
  String caption,
  List<_ReviewCard> cards,
});

Future<void> reviewDriveOrganizationConflicts(
  BuildContext context,
  DriveConflictResolver model, {
  required bool parentSettings,
}) async {
  var page = 0;
  while (true) {
    if (!context.mounted) return;
    final groups = <OrganizationSubject, List<OrganizationConflict>>{};
    final conflicts = model.organizationConflicts;
    if (conflicts.isEmpty) return;
    for (final field in conflicts) {
      (groups[field.subject] ??= []).add(field);
    }
    final last = (groups.length - 1) ~/ _subjectsPerPage;
    if (page > last) page = last;
    final fields = <OrganizationConflict>[];
    final sections = <_ReviewSection>[];
    var locked = 0;
    for (final group
        in groups.values.skip(page * _subjectsPerPage).take(_subjectsPerPage)) {
      final info = model.reviewSubject(group);
      if (info == null) {
        locked += group.length;
        continue;
      }
      final cards = <_ReviewCard>[];
      for (final field in group) {
        cards.add(
          _ReviewCard(
            info.labelFor(field),
            info.summary(field),
            action: tr('对比…'),
            index: fields.length,
          ),
        );
        fields.add(field);
      }
      sections.add((title: info.heading, caption: info.caption, cards: cards));
    }
    final selection = await _showReview(
      context,
      model,
      parentSettings: parentSettings,
      title: tr('书库整理冲突'),
      message: [
        trf('共 {count} 项待核对。先对比，再逐项选择。稍后处理会保留所有版本。', {
          'count': conflicts.length,
        }),
        if (locked > 0) trf('本页有 {count} 项受保护，请解锁隐私空间后查看。', {'count': locked}),
        if (last > 0)
          trf('第 {page} / {total} 页', {'page': page + 1, 'total': last + 1}),
      ].join('\n'),
      sections: sections,
      previous: page > 0,
      next: page < last,
      closeLabel: tr('稍后处理'),
    );
    if (selection == null || !context.mounted) return;
    if (selection == _previousPage || selection == _nextPage) {
      page += selection == _previousPage ? -1 : 1;
      continue;
    }
    if (selection < 0 || selection >= fields.length) return;
    final conflict = fields[selection];
    final group = groups[conflict.subject]!;
    final info = model.reviewSubject(group);
    if (info == null) continue;
    final cards = await _versionCards(conflict, info, model);
    if (!context.mounted || model.reviewSubject(group) == null) return;
    final descriptions = <String>{};
    final indistinguishable = cards.any(
      (card) => card.image == null && !descriptions.add(card.detail.trim()),
    );
    final choice = await _showReview(
      context,
      model,
      parentSettings: parentSettings,
      title: info.labelFor(conflict),
      message: [
        ?_reviewHint(conflict),
        tr('同步记录没有设备名和修改时间。请选择要保留的内容，其他冲突不受影响。'),
        if (!cards.any((card) => card.current))
          tr('当前值与候选不一致或暂时无法核实，建议返回并重新同步。'),
        if (indistinguishable) tr('有些版本显示的内容相同，但底层记录不同。无法判断时请返回，稍后处理。'),
      ].join('\n'),
      sections: [(title: info.heading, caption: info.caption, cards: cards)],
      closeLabel: tr('返回'),
    );
    if (choice == null || !context.mounted) continue;
    if (!cards.any((card) => card.index == choice)) return;
    try {
      if (model.reviewSubject(group) == null) return;
      model.resolveOrganizationConflict(conflict, choice);
    } on StateError {
      await showSyncPanelError(
        context,
        tr('书库记录已变更，请重新检查冲突。'),
        parentSettings: parentSettings,
      );
    }
  }
}

Future<List<_ReviewCard>> _versionCards(
  OrganizationConflict conflict,
  OrganizationConflictContext info,
  DriveConflictResolver model,
) async {
  final cards = <_ReviewCard>[];
  for (final (index, value) in conflict.values.indexed) {
    final current = info.inUse(conflict, index);
    final digest = conflict.field == 'cover_uri'
        ? organizationCoverDigest(value)
        : null;
    final image = digest == null ? null : await model.reviewCover(digest);
    final missing = digest != null && image == null;
    final invalidLink = switch (conflict.field) {
      'links' => (value as List).any(
        (p) => !info.publications.containsKey(p[0]),
      ),
      'series_id' => !info.series.containsKey(value),
      _ => false,
    };
    final enabled = !missing && !invalidLink;
    cards.add(
      _ReviewCard(
        info.versionLabel(conflict, index),
        missing ? tr('封面图片尚未同步，请稍后再试。') : info.describe(conflict, value),
        // Keep the original journal index even when the displayed order changes.
        index: enabled ? index : null,
        action: enabled ? (current ? tr('保留当前值') : tr('采用此版本')) : null,
        current: current,
        image: image,
      ),
    );
  }
  final active = cards.indexWhere((card) => card.current);
  if (active > 0) cards.insert(0, cards.removeAt(active));
  if (active < 0 && info.current.containsKey(conflict)) {
    cards.insert(
      0,
      _ReviewCard(tr('本机当前值'), info.describe(conflict, info.current[conflict])),
    );
  }
  return cards;
}

Future<int?> _showReview(
  BuildContext context,
  DriveConflictResolver model, {
  required bool parentSettings,
  required String title,
  required String message,
  required List<_ReviewSection> sections,
  required String closeLabel,
  bool previous = false,
  bool next = false,
}) async {
  final visibility = model.reviewVisibility;
  final actions = {
    if (previous) _previousPage: tr('上一页'),
    if (next) _nextPage: tr('下一页'),
  };
  if (CNNativeForms.available && parentSettings) {
    late final CNNativePanel panel;
    panel = CNNativePanel(
      title: title,
      closeLabel: closeLabel,
      parentSettings: true,
      items: [
        {'type': 'heading', 'label': title},
        {'label': message},
        for (final section in sections) ...[
          {'type': 'heading', 'label': section.title},
          if (section.caption.isNotEmpty) {'label': section.caption},
          for (final card in section.cards) ...[
            if (card.image != null)
              {'type': 'image', 'label': card.title, 'bytes': card.image},
            {
              'type': 'review',
              'label': card.title,
              'detail': card.detail,
              'current': card.current,
              if (card.index != null) ...{
                'id': '${card.index}',
                'action': card.action,
              },
            },
          ],
        ],
        if (actions.isNotEmpty)
          {
            'type': 'buttonRow',
            'buttons': [
              for (final entry in actions.entries)
                {'id': '${entry.key}', 'label': entry.value},
            ],
          },
      ],
      onAction: (id, _) => panel.close(id),
    );
    void close() {
      unawaited(panel.close());
    }

    visibility?.addListener(close);
    try {
      final answer = await panel.show();
      return int.tryParse(answer ?? '');
    } finally {
      visibility?.removeListener(close);
    }
  }
  Route<int>? route;
  void close() {
    final current = route;
    if (current != null && current.isActive) {
      current.navigator?.removeRoute(current);
    }
  }

  visibility?.addListener(close);
  try {
    return await showDialog<int>(
      context: context,
      builder: (dialog) {
        route = ModalRoute.of<int>(dialog);
        return CNDialog(
          title: Text(title),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(message),
                for (final section in sections) ...[
                  const SizedBox(height: 18),
                  Text(
                    section.title,
                    style: Theme.of(dialog).textTheme.titleMedium,
                  ),
                  if (section.caption.isNotEmpty) Text(section.caption),
                  for (final card in section.cards) _ReviewCardView(card),
                ],
              ],
            ),
          ),
          actions: [
            for (final entry in actions.entries)
              TextButton(
                onPressed: () => Navigator.pop(dialog, entry.key),
                child: Text(entry.value),
              ),
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(closeLabel),
            ),
          ],
        );
      },
    );
  } finally {
    visibility?.removeListener(close);
  }
}

class _ReviewCardView extends StatelessWidget {
  const _ReviewCardView(this.card);
  final _ReviewCard card;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: CNSurfaceCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                if (card.current) ...[
                  Icon(
                    Icons.check_circle_outline,
                    color: theme.colorScheme.primary,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(card.title, style: theme.textTheme.titleSmall),
                ),
              ],
            ),
            if (card.image case final image?)
              Image.memory(image, height: 160, fit: BoxFit.contain),
            const SizedBox(height: 6),
            SelectableText(card.detail),
            if (card.action case final label?)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  onPressed: () => Navigator.pop(context, card.index),
                  child: Text(label),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
