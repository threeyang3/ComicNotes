import 'package:comicnotes/features/light_novel/light_novel_store.dart';
import 'package:comicnotes/features/light_novel/light_novel_volumes.dart';
import 'package:comicnotes/features/reader/reader_volume_sequence.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'same confirmed volume groups separate publication IDs without merging files',
    () {
      final first = _entry('1-zh', 1),
          original = _entry('1-ja', 1),
          second = _entry('2-zh', 2);
      final groups = lightNovelVolumeGroups([second, first, original]);
      expect(groups, hasLength(2));
      expect(groups.first.map((entry) => entry.document.id), [
        first.document.id,
        original.document.id,
      ]);
      expect(groups.last.single.document.id, second.document.id);
      expect(first.publication.id, isNot(original.publication.id));
    },
  );

  test(
    'next volume uses novel translation identity instead of comic region labels',
    () {
      final current = _entry('1-fan', 1),
          matching = _entry('2-fan', 2),
          other = _entry('2-official', 2);
      final store = LightNovelStore()..install();
      addTearDown(store.dispose);
      store.saveEdition(_edition(current, translator: '同一译者'));
      store.saveEdition(_edition(matching, translator: '同一译者'));
      store.saveEdition(_edition(other, translator: '另一译者'));
      final next = ReaderVolumeSequence([
        current,
        other,
        matching,
      ], current).next!;
      expect(preferredLightNovelVolume(store, next, current), same(matching));
      store.saveEdition(
        _edition(matching, translator: '同一译者').copyWith(revision: '修订版'),
      );
      expect(preferredLightNovelVolume(store, next, current), isNull);
      expect(
        preferredLightNovelVolume(
          store,
          next,
          current,
          remembered: other.document.id,
        ),
        same(other),
      );
    },
  );

  test('unknown or ambiguous novel versions require an explicit selection', () {
    final current = _entry('1', 1),
        first = _entry('2-a', 2),
        second = _entry('2-b', 2);
    final store = LightNovelStore()..install();
    addTearDown(store.dispose);
    final next = ReaderVolumeSequence([current, first, second], current).next!;
    expect(preferredLightNovelVolume(store, next, current), isNull);
    for (final entry in [current, first, second]) {
      store.saveEdition(_edition(entry));
    }
    expect(preferredLightNovelVolume(store, next, current), isNull);
    store.removeEdition(first.document.id);
    store.removeEdition(second.document.id);
    expect(preferredLightNovelVolume(store, next, current), isNull);
  });
}

LibraryEntry _entry(String id, int number) => LibraryEntry(
  series: Series(id: const SeriesId('novel'), title: '合成小说'),
  publication: Publication(
    id: PublicationId('publication-$id'),
    seriesId: const SeriesId('novel'),
    title: '第 $number 卷',
    number: number,
  ),
  document: Document(
    id: DocumentId(id),
    format: DocumentFormat.epub,
    fingerprint: 'epub-text-v1:$id',
    pageCount: 4,
  ),
  edition: '台版',
);

LightNovelEdition _edition(LibraryEntry entry, {String translator = '测试译者'}) =>
    LightNovelEdition(
      seriesId: entry.series.id,
      publicationId: entry.publication.id,
      documentId: entry.document.id,
      language: 'zh-Hant',
      kind: LightNovelEditionKind.fanTranslation,
      translator: translator,
    );
