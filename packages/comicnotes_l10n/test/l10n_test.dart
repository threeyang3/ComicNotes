import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() {
    AppLocale.current = AppLanguage.zh;
    recordMissingTranslations = false;
    missingTranslations.clear();
  });

  test('resolves system language from ordered device language codes', () {
    expect(
      AppLanguagePreference.system.resolve(const ['ja-JP', 'en-US']),
      AppLanguage.ja,
    );
    expect(
      AppLanguagePreference.system.resolve(const ['en-US', 'ja']),
      AppLanguage.ja,
    );
    expect(
      AppLanguagePreference.system.resolve(const ['zh-Hans-CN', 'ja-JP']),
      AppLanguage.zh,
    );
    expect(
      AppLanguagePreference.system.resolve(const ['en-US', 'fr-FR']),
      AppLanguage.zh,
    );
    expect(AppLanguagePreference.ja.resolve(const ['zh-CN']), AppLanguage.ja);
    expect(AppLanguagePreference.zh.resolve(const ['ja-JP']), AppLanguage.zh);
  });

  test('parses stored language preferences safely', () {
    expect(AppLanguagePreference.parse('ja'), AppLanguagePreference.ja);
    expect(AppLanguagePreference.parse('zh'), AppLanguagePreference.zh);
    expect(AppLanguagePreference.parse('system'), AppLanguagePreference.system);
    expect(
      AppLanguagePreference.parse('unknown'),
      AppLanguagePreference.system,
    );
    expect(AppLanguagePreference.parse(null), AppLanguagePreference.system);
  });

  test('tr and trf translate in Japanese and preserve Chinese source', () {
    AppLocale.current = AppLanguage.zh;
    expect(tr('界面语言'), '界面语言');
    expect(trf('已读 {volumes} 卷', {'volumes': 3}), '已读 3 卷');

    AppLocale.current = AppLanguage.ja;
    expect(tr('界面语言'), '表示言語');
    expect(tr('跟随系统'), 'システムに合わせる');
    expect(trf('已读 {volumes} 卷', {'volumes': 3}), '既読 3 巻');
    expect(tr('__untranslated_fallback__'), '__untranslated_fallback__');
  });

  test('online reader quality controls have Japanese labels', () {
    AppLocale.current = AppLanguage.ja;
    expect(tr('在线画质（仅本卷）'), 'オンライン画質（この巻のみ）');
    expect(tr('自动'), '自動');
    expect(tr('节省流量'), 'データ通信量を節約');
    expect(tr('高清'), '高画質');
    expect(tr('原图'), '元画像');
  });

  test('toggle states and dialog actions have distinct Japanese meanings', () {
    AppLocale.current = AppLanguage.ja;
    expect(trToggle(true), 'オン');
    expect(trToggle(false), 'オフ');
    expect(tr('关闭'), '閉じる');
    AppLocale.current = AppLanguage.zh;
    expect(trToggle(true), '开启');
    expect(trToggle(false), '关闭');
    expect(tr('关闭'), '关闭');
  });

  test('AppLocale notifies listeners only when language changes', () {
    var notifications = 0;
    void listener() => notifications++;
    AppLocale.addListener(listener);
    addTearDown(() => AppLocale.removeListener(listener));

    AppLocale.current = AppLanguage.zh;
    expect(notifications, 0);
    AppLocale.current = AppLanguage.ja;
    expect(notifications, 1);
    AppLocale.current = AppLanguage.ja;
    expect(notifications, 1);
    AppLocale.current = AppLanguage.zh;
    expect(notifications, 2);
  });

  test(
    'Japanese catalogue entries are populated and preserve placeholders',
    () {
      final placeholder = RegExp(r'\{(\w+)\}');
      final keys = japaneseCatalogKeys.toList();
      expect(keys.length, greaterThan(5000));
      for (final key in keys) {
        final value = japaneseFor(key);
        expect(value, isNotNull, reason: 'Missing value for $key');
        final keyVars = placeholder.allMatches(key).map((m) => m[1]).toSet();
        final valVars = placeholder.allMatches(value!).map((m) => m[1]).toSet();
        expect(
          valVars,
          keyVars,
          reason: 'Placeholder mismatch for $key -> $value',
        );
      }
    },
  );
}
