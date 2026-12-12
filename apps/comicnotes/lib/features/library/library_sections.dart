import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import 'publication_section.dart';

/// Routing and category filters share one view of the user's preferences.
/// Callers must apply access control before passing in library rows.
final class LibrarySections {
  const LibrarySections({
    required this.hasPrivacy,
    required this.showArtbookSection,
    required this.showLightNovelSection,
    required this.lightNovelsEnabled,
    required this.isLightNovelSeries,
  });

  final bool hasPrivacy, showArtbookSection, showLightNovelSection;
  final bool lightNovelsEnabled;
  final bool Function(SeriesId) isLightNovelSeries;

  static const privateSpace = '隐私空间'; // l10n-ignore
  static const manageable = {
    '全部', // l10n-ignore
    '画集', // l10n-ignore
    '轻小说', // l10n-ignore
    '欲读清单', // l10n-ignore
  };

  static bool usesMediaLayout(String section, bool management) =>
      section == '媒体库' || // l10n-ignore
      (!management && manageable.contains(section));

  static bool usesShelfRows(
    String section, {
    required bool showsMedia,
    required bool hasSources,
  }) =>
      !showsMedia &&
      !const {
        '主页', // l10n-ignore
        '搜索', // l10n-ignore
        '设置', // l10n-ignore
        '阅读统计', // l10n-ignore
        '笔记', // l10n-ignore
        '题材标签', // l10n-ignore
        '轻小说', // l10n-ignore
      }.contains(section) &&
      (section != '网盘来源' || !hasSources); // l10n-ignore

  ({String section, bool management}) resolve(
    String value, {
    required bool management,
    required String fileSection,
  }) {
    if (!isVisible(value)) {
      return (section: '主页', management: false); // l10n-ignore
    }
    if (value == '文件') value = fileSection; // l10n-ignore
    return (section: value, management: management);
  }

  bool _isAssignedLightNovel(LibraryEntry entry) =>
      entry.document.format == DocumentFormat.epub &&
      !PublicationSection.isArtbookOrReference(entry) &&
      isLightNovelSeries(entry.series.id);

  bool _isLightNovel(LibraryEntry entry) =>
      lightNovelsEnabled && _isAssignedLightNovel(entry);

  bool isVisible(String section) => switch (section) {
    privateSpace => hasPrivacy,
    '画集' => showArtbookSection, // l10n-ignore
    '轻小说' => showLightNovelSection, // l10n-ignore
    _ => true,
  };

  bool get allVisible => showArtbookSection && showLightNovelSection;

  Iterable<LibraryEntry> visibleEntries(Iterable<LibraryEntry> entries) {
    if (allVisible) return entries;
    return entries.where(
      (entry) =>
          (showArtbookSection ||
              !PublicationSection.isArtbookOrReference(entry)) &&
          (showLightNovelSection || !_isAssignedLightNovel(entry)),
    );
  }

  Iterable<LibraryEntry> browseEntries(
    String section,
    Iterable<LibraryEntry> entries, {
    bool includeRelatedReferences = false,
  }) => switch (section) {
    '全部' || '漫画' => visibleEntries(entries).where(
      // l10n-ignore
      (entry) =>
          !_isLightNovel(entry) &&
          !PublicationSection.artbook.includes(entry) &&
          (includeRelatedReferences ||
              !PublicationSection.reference.includes(entry)),
    ),
    '画集' => entries.where(
      PublicationSection.isArtbookOrReference,
    ), // l10n-ignore
    '轻小说' => entries.where(_isLightNovel), // l10n-ignore
    '所有作品' => visibleEntries(entries), // l10n-ignore
    _ when section.startsWith('tag:') => visibleEntries(entries),
    _ => entries,
  };
}
