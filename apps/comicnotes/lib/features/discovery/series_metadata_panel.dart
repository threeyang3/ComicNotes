import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import '../../platform/series_web_link.dart';
import '../settings/app_preferences.dart';
import 'bangumi_collection_panel.dart';
import 'bangumi_match_dialog.dart';
import 'comic_discovery.dart';
import 'discovery_store.dart';
import 'series_metadata.dart';
import 'metadata_identity.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

Future<bool> openSeriesMetadataLink(Uri link) async {
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return openSeriesWebLink(link.toString());
  }
  return await const MethodChannel(
        'comicnotes/platform',
      ).invokeMethod<bool>('openMetadataLink', {'url': link.toString()}) ==
      true;
}

class SeriesCredits extends StatelessWidget {
  const SeriesCredits({
    super.key,
    this.author,
    this.publisher,
    this.onBrowseAuthor,
    this.trailing,
    this.bottomPadding = CNSpace.xxs,
  });

  final String? author, publisher;
  final ValueChanged<String>? onBrowseAuthor;
  final Widget? trailing;
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final author = this.author?.trim() ?? '';
    final publisher = this.publisher?.trim() ?? '';
    if (author.isEmpty && publisher.isEmpty && trailing == null) {
      return const SizedBox.shrink();
    }
    final authorCredit = _SeriesCredit.author(author);
    final content = Wrap(
      spacing: CNSpace.sm,
      runSpacing: CNSpace.xxs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (author.isNotEmpty)
          KeyedSubtree(
            key: const ValueKey('series-author'),
            child: onBrowseAuthor == null
                ? authorCredit
                : TextButton(
                    key: const ValueKey('series-author-link'),
                    onPressed: () => onBrowseAuthor!(author),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 2,
                      ),
                      minimumSize: const Size(0, 24),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      alignment: Alignment.centerLeft,
                    ),
                    child: authorCredit,
                  ),
          ),
        if (publisher.isNotEmpty)
          KeyedSubtree(
            key: const ValueKey('series-publisher'),
            child: _SeriesCredit.publisher(publisher),
          ),
        ?trailing,
      ],
    );
    return bottomPadding == 0
        ? content
        : Padding(
            padding: EdgeInsets.only(bottom: bottomPadding),
            child: content,
          );
  }
}

class _SeriesCredit extends StatelessWidget {
  const _SeriesCredit.author(this.value)
    : _label = '作者',
      _icon = CupertinoIcons.person_crop_circle,
      _emphasized = true;

  const _SeriesCredit.publisher(this.value)
    : _label = '出版社',
      _icon = CupertinoIcons.book,
      _emphasized = false;

  final String value, _label;
  final IconData _icon;
  final bool _emphasized;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    return Tooltip(
      message: '$_label\n$value',
      excludeFromSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: _emphasized
                  ? palette.accent.withValues(alpha: .12)
                  : palette.hover,
              borderRadius: CNRadius.surface,
            ),
            alignment: Alignment.center,
            child: Icon(
              _icon,
              size: 12,
              color: _emphasized ? palette.accent : palette.textSecondary,
            ),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              value,
              semanticsLabel: trf('{_label}，{value}', {
                '_label': _label,
                'value': value,
              }),
              style: CNTypography.bodySecondary.copyWith(
                height: 1.25,
                color: _emphasized
                    ? palette.textPrimary
                    : palette.textSecondary,
                fontWeight: _emphasized ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

enum SeriesMetadataAction {
  match('匹配在线资料'),
  rematch('重新匹配'),
  refresh('刷新在线资料'),
  restoreDescription('使用在线简介'),
  unlink('解除关联…');

  const SeriesMetadataAction(this._label);

  final String _label;
  String get label => tr(_label);

  String labelFor(ComicDiscovery model, String seriesId) =>
      this == restoreDescription &&
          bangumiSubjectId(model.store.metadata(seriesId)) != null
      ? tr('使用 Bangumi 简介')
      : label;

  static List<SeriesMetadataAction> available(
    ComicDiscovery model,
    String seriesId,
  ) {
    final data = model.store.metadata(seriesId);
    if (data == null) return [match];
    final onlineDescription = data['summary'];
    final savedDescription = model.catalog
        .findSeries(SeriesId(seriesId))
        ?.description;
    return [
      rematch,
      refresh,
      if (onlineDescription is String &&
          onlineDescription.trim().isNotEmpty &&
          savedDescription?.trim().isNotEmpty != true)
        restoreDescription,
      unlink,
    ];
  }

  Future<void> run(
    BuildContext context, {
    required ComicDiscovery model,
    required String seriesId,
    required String title,
  }) async {
    if (model.busy) return;
    switch (this) {
      case match:
      case rematch:
        final previous = model.store.metadata(seriesId);
        final original = previous == null
            ? ''
            : SeriesMetadata(previous).originalTitle;
        final adoptCoverByDefault = model.store.defaultsToBangumiCover(
          seriesId,
        );
        final selected = await showBangumiMatchSelection(
          context,
          title: original.isEmpty ? title : original,
          search: (query) => model.searchMetadata(query, refresh: true),
          adoptCoverByDefault: adoptCoverByDefault,
          initialResults: this == match
              ? model.initialMatchCandidates(seriesId, title.trim())
              : null,
        );
        if (selected != null && context.mounted) {
          final applied = await model.bindMetadata(
            seriesId,
            selected.metadata,
            adoptCover: selected.adoptCover,
            overwriteFields: {
              if (selected.adoptCover && !adoptCoverByDefault)
                SeriesMetadataField.cover,
            },
          );
          if (!context.mounted || applied == null) return;
          _showResult(
            context,
            applied: applied,
            title: trf('已匹配 {provider} 资料', {
              'provider': selected.metadata.providerLabel,
            }),
            detail: model.error ?? selected.metadata.title,
            error: model.error ?? tr('匹配未完成，请重试。'),
          );
        }
      case refresh:
        final applied = await model.refreshMetadata(seriesId);
        if (!context.mounted || applied == null) return;
        _showResult(
          context,
          applied: applied,
          title: tr('在线资料已刷新'),
          detail: title,
          error: model.error ?? tr('在线资料刷新失败，请稍后重试。'),
        );
      case restoreDescription:
        model.restoreOnlineDescription(seriesId);
      case unlink:
        final saved = model.store.metadata(seriesId);
        if (saved == null) return;
        final confirmed = await cnConfirm(
          context,
          title: trf('解除 {provider} 关联？', {
            'provider': SeriesMetadata(saved).providerLabel,
          }),
          message: tr('已采纳的在线资料和题材会移除，作品资料及人工编辑会保留。'),
          confirm: tr('解除关联'),
        );
        if (confirmed && context.mounted) model.removeMetadata(seriesId);
    }
  }

  void _showResult(
    BuildContext context, {
    required bool applied,
    required String title,
    required String detail,
    required String error,
  }) {
    cnShowNotice(
      context,
      CNNotice(
        title: applied ? title : error,
        detail: applied ? detail : null,
        kind: applied ? CNNoticeKind.success : CNNoticeKind.error,
      ),
    );
  }
}

Future<void> openBangumiSubject(int id) async {
  final link = Uri.https('bgm.tv', '/subject/$id');
  try {
    if (await openSeriesMetadataLink(link)) return;
  } on MissingPluginException {
    // Copy the link when a native opener is unavailable.
  } on PlatformException {
    // Preserve access when the system rejects the opener.
  }
  await Clipboard.setData(ClipboardData(text: link.toString()));
}

class BangumiSubjectLink extends StatelessWidget {
  const BangumiSubjectLink({super.key, required this.id});

  final int id;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tr('打开 Bangumi 条目'),
    onPressed: () => openBangumiSubject(id),
    style: IconButton.styleFrom(
      minimumSize: const Size.square(30),
      fixedSize: const Size.square(30),
      padding: EdgeInsets.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
    icon: const BangumiSubjectIcon(),
  );
}

class BangumiSubjectIcon extends StatelessWidget {
  const BangumiSubjectIcon({super.key});

  @override
  Widget build(BuildContext context) => Image.asset(
    'assets/series_links/bangumi.png',
    width: 16,
    height: 16,
    excludeFromSemantics: true,
  );
}

class SeriesMetadataPanel extends StatelessWidget {
  const SeriesMetadataPanel({
    super.key,
    required this.model,
    required this.seriesId,
    required this.title,
    this.author,
    this.onBrowseAuthor,
    this.appPreferences,
    this.relatedLinks,
    this.summaryOnly = false,
  });
  final ComicDiscovery model;
  final String seriesId, title;
  final String? author;
  final ValueChanged<String>? onBrowseAuthor;
  final AppPreferencesStore? appPreferences;
  final Widget? relatedLinks;

  /// Reading-home summary uses saved data only and leaves matching, provenance
  /// and diagnostics on the work's metadata page.
  final bool summaryOnly;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([model, model.bangumiAccount, appPreferences]),
    builder: (context, _) {
      final data = model.store.metadata(seriesId);
      final palette = CNPalette.of(context);
      final gold = palette.warning;
      final community = switch (data?['score']) {
        final num score when score > 0 => score,
        _ => null,
      };
      final personal = switch (bangumiSubjectId(data)) {
        final int id => model.bangumiAccount?.cachedCollection(id)?.rating,
        _ => null,
      };
      final usePersonal =
          personal != null &&
          (community == null ||
              appPreferences?.value.seriesRatingSource ==
                  SeriesRatingSource.personal);
      final score = usePersonal ? personal : community;
      final canChoose =
          community != null &&
          personal != null &&
          appPreferences != null &&
          !summaryOnly;
      final ratingValue = score?.toStringAsFixed(usePersonal ? 0 : 1);
      final rating = ratingValue == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Icon(CupertinoIcons.star_fill, color: gold, size: 13),
                const SizedBox(width: 4),
                Text(
                  ratingValue,
                  semanticsLabel: summaryOnly
                      ? trf('评分 {ratingValue}', {'ratingValue': ratingValue})
                      : trf('{usePersonal} {ratingValue}', {
                          'usePersonal': usePersonal ? tr('我的评分') : tr('社区评分'),
                          'ratingValue': ratingValue,
                        }),
                  style: CNTypography.bodySecondary.copyWith(
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: gold,
                  ),
                ),
                if (canChoose)
                  Icon(
                    CupertinoIcons.chevron_down,
                    size: 13,
                    color: palette.textSecondary,
                  ),
              ],
            );
      final publisher = data == null ? null : SeriesMetadata(data).publisher;
      if (summaryOnly) {
        return SeriesCredits(
          author: author,
          publisher: publisher,
          onBrowseAuthor: onBrowseAuthor,
          trailing: rating,
          bottomPadding: 0,
        );
      }
      final credits = SeriesCredits(
        author: author,
        publisher: publisher,
        onBrowseAuthor: onBrowseAuthor,
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          credits,
          Wrap(
            spacing: 6,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (data == null)
                TextButton.icon(
                  onPressed: model.busy
                      ? null
                      : () => SeriesMetadataAction.match.run(
                          context,
                          model: model,
                          seriesId: seriesId,
                          title: title,
                        ),
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    alignment: Alignment.centerLeft,
                  ),
                  icon: const Icon(CupertinoIcons.sparkles, size: 15),
                  label: Text(SeriesMetadataAction.match.label),
                )
              else ...[
                if (canChoose)
                  CNPopupMenuButton<SeriesRatingSource>(
                    tooltip: tr('选择评分来源'),
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem(
                        checked: !usePersonal,
                        value: SeriesRatingSource.community,
                        child: Text(tr('社区评分')),
                      ),
                      CheckedPopupMenuItem(
                        checked: usePersonal,
                        value: SeriesRatingSource.personal,
                        child: Text(tr('我的评分')),
                      ),
                    ],
                    onSelected: appPreferences!.setSeriesRatingSource,
                    child: SizedBox(height: 28, child: rating),
                  )
                else
                  ?rating,
                if (bangumiSubjectId(data) case final id?)
                  BangumiSubjectLink(id: id),
              ],
              ?relatedLinks,
            ],
          ),
          if (model.busy)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: SizedBox(
                width: 120,
                child: LinearProgressIndicator(minHeight: 2),
              ),
            ),
          if (model.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                model.error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
        ],
      );
    },
  );
}

class SeriesPublicationStatus extends StatelessWidget {
  const SeriesPublicationStatus({
    super.key,
    required this.model,
    required this.seriesId,
    required this.onPressed,
  });

  final ComicDiscovery model;
  final String seriesId;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final service = model.wikipedia;
      if (service == null) return const SizedBox.shrink();
      final reference = service.reference(seriesId);
      final count = reference?.range?.japaneseVolumeCount;
      final touch = CNTheme.usesTouchLayout(context);
      if (count == null &&
          (!touch ||
              (reference == null &&
                  service.legacyReference(seriesId) == null &&
                  service.moegirlLink(seriesId) == null))) {
        return const SizedBox.shrink();
      }
      return TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: CNPalette.of(context).textSecondary,
          alignment: Alignment.centerLeft,
          padding: EdgeInsets.zero,
          minimumSize: touch ? const Size(44, 44) : const Size(0, 28),
          visualDensity: touch ? VisualDensity.standard : null,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: count == null
            ? Text(tr('出版参考'))
            : Text(
                trf('{count} 卷', {'count': count}),
                semanticsLabel: trf('查看出版参考，{count} 卷', {'count': count}),
              ),
      );
    },
  );
}

class SeriesPublicationReferenceDetails extends StatelessWidget {
  const SeriesPublicationReferenceDetails({
    super.key,
    required this.model,
    required this.seriesId,
  });

  final ComicDiscovery model;
  final String seriesId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final record = model.store.metadataRecord(seriesId);
      if (record == null) return const SizedBox.shrink();
      final time = DateTime.tryParse(record.recordedAt)?.toLocal();
      final data = record.data;
      final palette = CNPalette.of(context);
      final fields = <(String, String)>[
        if (data['volumeCount'] case final int count when count > 0)
          (tr('条目卷数记录'), '$count'),
        if (data['legacyVolumeCount'] case final int legacy
            when legacy > 0 && legacy != data['volumeCount'])
          (tr('历史卷数记录'), '$legacy'),
        if (data['latestVerifiedVolume'] case final int latest when latest > 0)
          (tr('条目最高卷号'), '$latest'),
        if (data['releaseDate'] case final String date when date.isNotEmpty)
          (tr('条目日期'), date),
        if (time != null)
          (
            tr('记录时间'),
            time.toIso8601String().substring(0, 16).replaceFirst('T', ' '),
          ),
      ];
      return ExpansionTile(
        key: const ValueKey('bangumi-publication-details'),
        dense: true,
        minTileHeight: 60,
        tilePadding: const EdgeInsets.symmetric(horizontal: 2),
        childrenPadding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(
          trf('{provider} · 已保存资料', {
            'provider': SeriesMetadata(data).providerLabel,
          }),
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          tr('日版普通单行本口径未核实。'),
          style: TextStyle(fontSize: 12, color: palette.textSecondary),
        ),
        children: [
          for (final (label, value) in fields)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 90,
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SelectableText(
                      value,
                      style: const TextStyle(fontSize: 12, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
          if (SeriesMetadata(data).articleUri case final link?)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  try {
                    if (await openSeriesMetadataLink(link)) return;
                  } on MissingPluginException {
                    // Copy the link when a native opener is unavailable.
                  } on PlatformException {
                    // Preserve access when the system rejects the opener.
                  }
                  await Clipboard.setData(ClipboardData(text: link.toString()));
                },
                icon: const Icon(CupertinoIcons.arrow_up_right, size: 14),
                label: Text(
                  trf('查看 {provider} 原文', {
                    'provider': SeriesMetadata(data).providerLabel,
                  }),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class SeriesMetadataTagsPanel extends StatelessWidget {
  const SeriesMetadataTagsPanel({
    super.key,
    required this.model,
    required this.seriesId,
    this.appPreferences,
  });

  final ComicDiscovery model;
  final String seriesId;
  final AppPreferencesStore? appPreferences;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final data = model.store.metadata(seriesId);
      if (data == null) return const SizedBox.shrink();
      final subjectId = bangumiSubjectId(data);
      final tags = data['tags'];
      return BangumiCollectionPanel(
        account: model.bangumiAccount,
        subjectId: subjectId,
        communityTags: tags is List
            ? tags.whereType<String>().toList(growable: false)
            : const [],
        appPreferences: appPreferences,
      );
    },
  );
}
