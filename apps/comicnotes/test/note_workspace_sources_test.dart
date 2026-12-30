import 'package:comicnotes/features/notes/note_workspace_sources.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('source search matches kana and width without changing titles', () {
    const seriesId = SeriesId('s');
    final entry = LibraryEntry(
      series: Series(id: seriesId, title: 'ボールﾍﾟﾝ'),
      publication: const Publication(
        id: PublicationId('volume'),
        seriesId: seriesId,
        title: 'ＶＯＬ．２',
      ),
      document: Document(
        id: const DocumentId('d'),
        format: DocumentFormat.cbz,
        pageCount: 1,
      ),
    );
    for (final text in ['ぺん', 'ペン vol.2']) {
      expect(noteSourceIdsMatching([entry], text), [entry.document.id]);
    }
    expect(entry.series.title, 'ボールﾍﾟﾝ');
  });

  test('verified aliases group notes without replacing their saved source', () {
    const currentId = DocumentId('current');
    const seriesId = SeriesId('same-id');
    const publicationId = PublicationId('volume');
    final catalog = _AliasedCatalog([
      LibraryEntry(
        series: Series(id: seriesId, title: 'Current series'),
        publication: const Publication(
          id: publicationId,
          seriesId: seriesId,
          title: 'Current volume',
        ),
        document: Document(
          id: currentId,
          format: DocumentFormat.cbz,
          pageCount: 2,
          fingerprint: 'captured-version',
        ),
      ),
    ]);
    const oldId = DocumentId('old-device');
    const changedId = DocumentId('same-id');
    const missingPageId = DocumentId('missing-page');
    catalog.aliases.addAll({
      oldId: currentId,
      changedId: currentId,
      missingPageId: currentId,
    });
    final date = DateTime.utc(2026);
    Annotation note(DocumentId id, String fingerprint, int pageIndex) =>
        Annotation(
          id: id.value,
          documentId: id,
          pageId: const PageId('saved-page'),
          pageIndex: pageIndex,
          kind: AnnotationKind.pageNote,
          body: '',
          source: AnnotationSourceSnapshot(
            seriesTitle: 'Captured series',
            publicationTitle: 'Captured volume',
            fingerprint: fingerprint,
          ),
          createdAt: date,
          updatedAt: date,
        );

    final verified = note(oldId, 'captured-version', 1);
    final changed = note(changedId, 'changed-version', 1);
    final missing = note(missingPageId, 'captured-version', 2);
    final sources = NoteWorkspaceSources(
      catalog,
      MemoryAnnotationStore([verified, changed, missing]),
      kinds: const [AnnotationKind.pageNote],
    );

    expect(sources.readableEntryFor(verified, catalog)?.document.id, currentId);
    expect(sources.seriesIdentityFor(oldId), seriesId);
    expect(sources.publicationIdentityFor(oldId), publicationId);
    expect(sources.entryFor(oldId)?.series.title, 'Captured series');
    expect(sources.registeredEntryFor(oldId), isNull);

    expect(sources.readableEntryFor(changed, catalog), isNull);
    expect(sources.seriesIdentityFor(changedId), changedId);
    expect(sources.readableEntryFor(missing, catalog), isNull);
    expect(sources.publicationIdentityFor(missingPageId), missingPageId);
  });
}

class _AliasedCatalog extends MemoryLibraryCatalog
    implements LibraryDocumentAliases {
  _AliasedCatalog(super.seed);

  final aliases = <DocumentId, DocumentId>{};

  @override
  DocumentId? lookupDocumentAlias(DocumentId peerDocument) =>
      aliases[peerDocument];
}
