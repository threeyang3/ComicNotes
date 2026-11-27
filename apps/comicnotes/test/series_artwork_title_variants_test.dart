import 'package:comicnotes/features/library/series_artwork_title_variants.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'includes the published mixed spelling and the standard spelling',
    () async {
      expect(await seriesArtworkTitleVariants('薰香花朵凛然绽放'), [
        '薰香花朵凛然綻放',
        '薰香花朵凜然綻放',
      ]);
      expect(await seriesArtworkTitleVariants('薰香花朵凛然綻放'), [
        '薰香花朵凛然绽放',
        '薰香花朵凜然綻放',
      ]);
    },
  );

  test('converts other Chinese titles and preserves unrelated text', () async {
    expect(await seriesArtworkTitleVariants('进击的巨人 · 𠮷'), ['進擊的巨人 · 𠮷']);
    expect(await seriesArtworkTitleVariants('進擊的巨人 · 𠮷'), ['进击的巨人 · 𠮷']);
  });

  test('skips unchanged spellings and Japanese titles with kana', () async {
    for (final title in ['', '太空', 'Spy × Family', '薫る花は凛と咲く', 'ドラゴン学園']) {
      expect(await seriesArtworkTitleVariants(title), isEmpty, reason: title);
    }
  });
}
