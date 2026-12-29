import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reader modes distinguish off from close after language changes', () {
    final original = AppLocale.current;
    addTearDown(() => AppLocale.current = original);

    AppLocale.current = AppLanguage.ja;
    expect(ReaderGutterMode.off.label, 'オフ');
    expect(ReaderLineEnhancement.off.label, 'オフ');
    expect(tr('关闭'), '閉じる');

    AppLocale.current = AppLanguage.zh;
    expect(ReaderGutterMode.off.label, '关闭');
    expect(ReaderLineEnhancement.off.label, '关闭');
  });
}
