import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/material.dart';

import 'publication_section.dart';

extension LibraryEntryPublicationStatus on LibraryEntry {
  bool get hasPublicationStatus =>
      !PublicationSection.isArtbookOrReference(this);
}

extension SeriesSummaryPublicationStatus on SeriesSummary {
  bool get hasPublicationStatus =>
      documents.isEmpty || documents.any((entry) => entry.hasPublicationStatus);
}

extension PublicationStatusLabel on PublicationStatus {
  String get label => switch (this) {
    PublicationStatus.unknown => tr('未知'),
    PublicationStatus.ongoing => tr('连载中'),
    PublicationStatus.completed => tr('已完结'),
  };
}

enum LibraryPublicationFilter {
  all('全部连载状态'),
  ongoing('连载中'),
  completed('已完结'),
  unknown('连载状态未知');

  const LibraryPublicationFilter(this._label);
  final String _label;
  String get label => tr(_label);

  bool includes(Series series) => switch (this) {
    all => true,
    ongoing => series.publicationStatus == PublicationStatus.ongoing,
    completed => series.publicationStatus == PublicationStatus.completed,
    unknown => series.publicationStatus == PublicationStatus.unknown,
  };
}

class PublicationStatusBadge extends StatelessWidget {
  const PublicationStatusBadge({
    super.key,
    required this.status,
    this.showPrefix = false,
    this.onCover = false,
  });

  final PublicationStatus status;
  final bool showPrefix;
  final bool onCover;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final label = showPrefix
        ? trf('连载状态：{status}', {'status': status.label})
        : status == PublicationStatus.unknown
        ? tr('状态未知')
        : status.label;
    final color = switch (status) {
      PublicationStatus.unknown => palette.textSecondary,
      PublicationStatus.ongoing => Color.lerp(
        palette.textSecondary,
        palette.warning,
        .60,
      )!,
      PublicationStatus.completed => Color.lerp(
        palette.textSecondary,
        palette.success,
        .42,
      )!,
    };
    // Small cover labels need strong contrast over both black and white artwork.
    final highContrast = MediaQuery.highContrastOf(context);
    final coverFill = palette.dark
        ? const Color(0xFF1A1C20).withValues(alpha: highContrast ? 1 : .84)
        : const Color(0xFFFCFCFE).withValues(alpha: highContrast ? 1 : .88);
    final foreground = onCover
        ? switch (status) {
            PublicationStatus.unknown =>
              palette.dark ? Colors.white : const Color(0xFF181A1F),
            PublicationStatus.ongoing =>
              palette.dark ? const Color(0xFFFFE7BA) : const Color(0xFF6B3E07),
            PublicationStatus.completed =>
              palette.dark ? const Color(0xFFD5F7E3) : const Color(0xFF165B33),
          }
        : color;
    return Semantics(
      label: trf('连载状态：{status}', {'status': status.label}),
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: onCover ? coverFill : color.withValues(alpha: .10),
          borderRadius: CNRadius.pill,
          border: onCover
              ? Border.all(
                  color: foreground.withValues(alpha: highContrast ? .6 : .24),
                  width: highContrast ? 1 : .5,
                )
              : null,
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: onCover ? 6 : 8,
            vertical: onCover ? 2 : 3,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: onCover ? 10.5 : 11,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: foreground,
            ),
          ),
        ),
      ),
    );
  }
}

Widget publicationStatusCover(
  Widget cover,
  PublicationStatus status, {
  required LibraryEntry coverEntry,
  bool showStatus = true,
}) => showStatus && coverEntry.hasPublicationStatus
    ? Stack(
        fit: StackFit.expand,
        children: [
          cover,
          Positioned(
            top: 6,
            left: 6,
            right: 6,
            child: Align(
              alignment: AlignmentDirectional.topStart,
              child: IgnorePointer(
                child: PublicationStatusBadge(status: status, onCover: true),
              ),
            ),
          ),
        ],
      )
    : cover;
