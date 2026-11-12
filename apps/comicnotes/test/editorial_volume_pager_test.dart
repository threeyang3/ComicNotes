import 'dart:math' as math;

import 'package:comicnotes/features/editorial/editorial_volume_pager.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'queries one bounded page plus sentinel and selecting does not query again',
    () {
      final rows = [for (var i = 0; i < 153; i++) _entry(i)];
      final calls = <(String, int, int)>[];
      final pager = EditorialVolumePager(
        query: (text, limit, offset) {
          calls.add((text, limit, offset));
          return rows.sublist(offset, math.min(rows.length, offset + limit));
        },
      );
      addTearDown(pager.dispose);
      pager.reload();
      expect(calls, [('', 51, 0)]);
      expect(pager.items, hasLength(50));
      expect(pager.page, 1);
      expect(pager.hasNext, isTrue);
      pager.select(pager.items[12].document.id);
      expect(pager.selected!.document.id, const DocumentId('document-12'));
      expect(calls, hasLength(1));
      pager.next();
      expect(calls.last, ('', 51, 50));
      expect(pager.page, 2);
      expect(pager.selected, isNull);
      pager.previous();
      expect(calls.last, ('', 51, 0));
      expect(pager.page, 1);
      expect(() => pager.items.clear(), throwsUnsupportedError);
    },
  );

  testWidgets(
    'typing immediately invalidates selection and debounces only the query',
    (tester) async {
      final calls = <(String, int, int)>[];
      final pager = EditorialVolumePager(
        query: (text, limit, offset) {
          calls.add((text, limit, offset));
          return [_entry(text == 'second' ? 2 : 1)];
        },
      );
      addTearDown(pager.dispose);
      pager.reload();
      pager.select(const DocumentId('document-1'));
      pager.search(' sec ');
      expect(pager.selected, isNull);
      expect(pager.pending, isTrue);
      pager.select(const DocumentId('document-1'));
      expect(pager.selected, isNull);
      await tester.pump(const Duration(milliseconds: 100));
      pager.search(' second ');
      await tester.pump(const Duration(milliseconds: 149));
      expect(calls, hasLength(1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(calls, [('', 51, 0), ('second', 51, 0)]);
      expect(pager.pending, isFalse);
      expect(pager.items.single.document.id, const DocumentId('document-2'));
      expect(pager.selected, isNull);
    },
  );

  test(
    'reload after removal clears selection and recovers an invalid final page',
    () {
      var rows = [for (var i = 0; i < 55; i++) _entry(i)];
      final offsets = <int>[];
      final pager = EditorialVolumePager(
        query: (text, limit, offset) {
          offsets.add(offset);
          return offset >= rows.length
              ? []
              : rows.sublist(offset, math.min(rows.length, offset + limit));
        },
      );
      addTearDown(pager.dispose);
      pager.reload();
      pager.next();
      pager.select(const DocumentId('document-54'));
      rows = [_entry(0)];
      pager.reload();
      expect(pager.selected, isNull);
      expect(pager.items, hasLength(1));
      expect(pager.page, 1);
      expect(pager.hasNext, isFalse);
      expect(offsets, [0, 50, 50, 0]);
    },
  );

  test(
    'query failure is visible and retry cannot retain an old selected book',
    () {
      var unavailable = false;
      final pager = EditorialVolumePager(
        query: (text, limit, offset) {
          if (unavailable) throw StateError('Synthetic catalog failure');
          return [_entry(0)];
        },
      );
      addTearDown(pager.dispose);
      pager.reload();
      pager.select(const DocumentId('document-0'));
      unavailable = true;
      pager.reload();
      expect(pager.error, isA<StateError>());
      expect(pager.selected, isNull);
      expect(pager.items, isEmpty);
      expect(pager.hasNext, isFalse);
      unavailable = false;
      pager.reload();
      expect(pager.error, isNull);
      expect(pager.items, hasLength(1));
      expect(pager.selected, isNull);
    },
  );

  testWidgets(
    'disposing a pending search cancels its timer and further queries',
    (tester) async {
      var reads = 0;
      final pager = EditorialVolumePager(
        query: (_, limit, offset) {
          reads++;
          return [];
        },
      );
      pager.reload();
      pager.search('pending');
      pager.dispose();
      await tester.pump(const Duration(seconds: 1));
      expect(reads, 1);
    },
  );

  test('duplicate physical documents do not create duplicate row keys', () {
    final pager = EditorialVolumePager(
      query: (_, limit, offset) => [_entry(1), _entry(1), _entry(2)],
    );
    addTearDown(pager.dispose);
    pager.reload();
    expect(pager.items.map((entry) => entry.document.id), [
      const DocumentId('document-1'),
      const DocumentId('document-2'),
    ]);
    pager.select(const DocumentId('unknown'));
    expect(pager.selected, isNull);
  });
}

LibraryEntry _entry(int index) => LibraryEntry(
  series: Series(id: SeriesId('series-$index'), title: '作品 $index'),
  publication: Publication(
    id: PublicationId('volume-$index'),
    seriesId: SeriesId('series-$index'),
    title: '第 1 卷',
    number: 1,
  ),
  document: Document(
    id: DocumentId('document-$index'),
    format: DocumentFormat.cbz,
    fingerprint: 'fingerprint-$index',
    pageCount: 100,
  ),
);
