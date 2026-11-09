import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';

extension PublicationStatusLabel on PublicationStatus {
  String get label => switch (this) {
    PublicationStatus.unknown => '未知',
    PublicationStatus.ongoing => '连载中',
    PublicationStatus.completed => '已完结',
  };
}

enum LibraryPublicationFilter {
  all('全部连载状态'),
  ongoing('连载中'),
  completed('已完结'),
  unknown('连载状态未知');

  const LibraryPublicationFilter(this.label);
  final String label;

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
  });

  final PublicationStatus status;
  final bool showPrefix;

  @override
  Widget build(BuildContext context) {
    final palette = CNPalette.of(context);
    final label = showPrefix
        ? '连载状态：${status.label}'
        : status == PublicationStatus.unknown
        ? '状态未知'
        : status.label;
    return Semantics(
      label: '连载状态：${status.label}',
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.surfaceElevated,
          borderRadius: CNRadius.pill,
        ),
        child: CNBadge(
          label: label,
          color: status == PublicationStatus.unknown
              ? palette.textSecondary
              : palette.accent,
        ),
      ),
    );
  }
}

Widget publicationStatusCover(Widget cover, PublicationStatus status) => Stack(
  fit: StackFit.expand,
  children: [
    cover,
    Positioned(
      top: 8,
      left: 8,
      child: IgnorePointer(child: PublicationStatusBadge(status: status)),
    ),
  ],
);
