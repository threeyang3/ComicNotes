import 'dart:io';

import 'package:comicnotes/features/settings/user_guide_content.dart';
import 'package:comicnotes/features/settings/user_guide_page.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tool/export_japanese_guide.dart';

void main() {
  test(
    'Japanese website matches every offline topic and switches with the UI',
    () {
      final previous = AppLocale.current;
      final recording = recordMissingTranslations;
      addTearDown(() {
        AppLocale.current = previous;
        recordMissingTranslations = recording;
        missingTranslations.clear();
      });
      missingTranslations.clear();
      recordMissingTranslations = true;
      AppLocale.current = AppLanguage.zh;
      expect(userGuideWebsite, 'https://threeyang.top/ComicNotes/');
      final exported = japaneseGuideJson();
      expect(AppLocale.current, AppLanguage.zh);
      AppLocale.current = AppLanguage.ja;
      expect(Uri.parse(userGuideWebsite).fragment, 'ja');
      expect(userGuideTopics.length, greaterThanOrEqualTo(14));
      expect(missingTranslations, isEmpty);
      expect(exported, contains('日本語版 Wikipedia'));
      for (final action in ['更改所属系列', '收藏画面', '翻译 / 查词', '临时打开本地漫画…']) {
        expect(exported, contains(tr(action)), reason: action);
      }
      expect(exported, contains('半角カタカナ'));
      expect(exported, contains('簡体字中国語'));
      final root = Directory('website').existsSync() ? '.' : '../..';
      expect(
        File(
          '$root/website/ja-guide.json',
        ).readAsStringSync().replaceAll('\r\n', '\n'),
        exported,
        reason:
            'Run dart apps/comicnotes/tool/export_japanese_guide.dart after guide updates.',
      );
    },
  );
}
