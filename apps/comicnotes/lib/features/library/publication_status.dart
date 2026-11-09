import 'package:comicnotes_core/comicnotes_core.dart';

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
