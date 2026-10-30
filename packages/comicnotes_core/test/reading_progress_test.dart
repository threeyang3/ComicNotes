import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:test/test.dart';

void main() {
  test('progress fraction is clamped to the document bounds', () {
    final progress = ReadingProgress(
      publicationId: const EntityId('one'),
      pageIndex: 99,
      updatedAt: DateTime.utc(2026),
    );

    expect(progress.fractionOf(10), 1);
    expect(progress.fractionOf(0), 0);
  });
}
