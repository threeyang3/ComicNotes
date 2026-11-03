import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

/// Display-only placeholder. It never registers or re-associates a document.
LibraryEntry unavailableNoteSource(Annotation note) {
  final source = note.source;
  final series = Series(
    id: SeriesId('unavailable:${note.documentId.value}'),
    title: source?.seriesTitle ?? '原作不可用',
  );
  return LibraryEntry(
    series: series,
    publication: Publication(
      id:
          note.publicationId ??
          PublicationId('unavailable:${note.documentId.value}'),
      seriesId: series.id,
      title: source?.publicationTitle ?? note.documentId.value,
    ),
    document: Document(
      id: note.documentId,
      format:
          DocumentFormat.values
              .where((f) => f.name == source?.format)
              .firstOrNull ??
          DocumentFormat.cbz,
      pageCount: 0,
      fingerprint: source?.fingerprint,
    ),
  );
}

Annotation withNoteSource(
  Annotation note,
  LibraryEntry? entry, {
  Map<String, Object?> provenance = const {},
}) {
  final source = note.source;
  final seriesId = entry?.series.id;
  if (source != null) {
    if (source.seriesId != null || seriesId == null) return note;
    return Annotation.fromJson({
      ...note.toJson(),
      'source': {...source.toJson(), 'seriesId': seriesId.value},
    });
  }
  if (entry == null && provenance.isEmpty) return note;
  return Annotation.fromJson({
    ...note.toJson(),
    'source': AnnotationSourceSnapshot(
      seriesId: seriesId,
      seriesTitle:
          provenance['seriesTitle'] as String? ??
          entry?.series.title ??
          '原作不可用',
      publicationTitle:
          provenance['publicationTitle'] as String? ??
          entry?.publication.title ??
          note.documentId.value,
      // Current catalog metadata cannot prove the version at capture time.
      fingerprint: provenance['fingerprint'] as String?,
      format: entry?.document.format.name,
    ).toJson(),
  });
}
