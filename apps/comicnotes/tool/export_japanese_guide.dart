import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/settings/user_guide_content.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Keep the static website build independent of Flutter. Export only the
/// offline manual's public text, with no app startup or preferences access.
String japaneseGuideJson() {
  final previous = AppLocale.current;
  try {
    AppLocale.current = AppLanguage.ja;
    final topics = [
      for (final topic in userGuideTopics)
        {
          'title': topic.title,
          'summary': topic.summary,
          'sections': [
            for (final section in topic.sections)
              {'title': section.title, 'paragraphs': section.paragraphs},
          ],
        },
    ];
    return '${const JsonEncoder.withIndent("  ").convert(topics)}\n';
  } finally {
    AppLocale.current = previous;
  }
}

void main() {
  final target = Platform.script.resolve('../../../website/ja-guide.json');
  File.fromUri(target).writeAsStringSync(japaneseGuideJson());
}
