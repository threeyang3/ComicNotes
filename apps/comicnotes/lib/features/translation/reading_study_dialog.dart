import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_translation/comicnotes_translation.dart';
import 'package:flutter/material.dart';

import '../../platform/keychain_credential_store.dart';
import 'japanese_lookup_dialog.dart';
import 'japanese_reading_service.dart';
import 'translation_configuration.dart';
import 'translation_settings.dart';
import 'translation_settings_dialog.dart';
import 'deepl_settings_dialog.dart';

/// Connects the same selection workflow to the reader and the editorial OCR
/// tool. Page provenance is only written to the local vocabulary database.
Future<void> showReadingStudyDialog(
  BuildContext context, {
  required String text,
  required String contextText,
  required TranslationSettingsStore settings,
  required SqliteVocabularyStore vocabulary,
  String? documentId,
  String? pageId,
  int? pageIndex,
  NormalizedRect? region,
  bool addOnly = false,
  bool Function()? isCurrent,
  Future<void> Function()? onConfigureAi,
  Future<void> Function()? onConfigureDeepL,
  KeychainCredentialStore credentials = const KeychainCredentialStore(),
}) async {
  final service = JapaneseReadingService(
    settings: settings,
    credentials: credentials,
    isCurrent: isCurrent,
  );
  try {
    await showJapaneseLookupDialog(
      context,
      text: text,
      contextText: _boundedContext(contextText, text),
      translate: service.translate,
      translateDeepL: service.translateDeepL,
      explain: service.explain,
      prepareTranslation: service.prepare,
      addOnly: addOnly,
      isAiConfigured: () => settings.value.onlineConfigured,
      onConfigureAi:
          onConfigureAi ??
          () => showOnlineTranslationSettingsDialog(
            context,
            initialSettings: settings.value,
            loadWarning: settings.loadWarning,
            hasSavedKey: () =>
                hasTranslationCredential(settings.value, credentials),
            onSave: (edit) => configureTranslationService(
              settings: settings,
              credentials: credentials,
              edit: edit,
              isCurrent: isCurrent,
            ),
          ),
      onConfigureDeepL:
          onConfigureDeepL ??
          () => showDeepLSettingsDialog(
            context,
            initialSettings: settings.value,
            loadWarning: settings.loadWarning,
            hasSavedKey: (endpoint) => hasDeepLCredential(
              settings.value.copyWith(deeplEndpoint: endpoint),
              credentials,
            ),
            onSave: (edit) => configureDeepLService(
              settings: settings,
              credentials: credentials,
              edit: edit,
              isCurrent: isCurrent,
            ),
          ),
      onSave: (request, explanation) {
        if (!(isCurrent?.call() ?? true)) {
          throw const TranslationFailure('cancelled', '原页面已关闭，请重新打开后收藏。');
        }
        final existing = vocabulary.findMatching(
          term: request.text,
          context: request.context,
          documentId: documentId,
          pageId: pageId,
        );
        vocabulary.add(
          term: request.text,
          context: request.context,
          translation: explanation.translation,
          reading: explanation.reading,
          dictionaryForm: explanation.dictionaryForm,
          partOfSpeech: explanation.partOfSpeech,
          explanation: explanation.explanation,
          example: explanation.example,
          notes: explanation.notes,
          documentId: documentId,
          pageId: pageId,
          pageIndex: pageIndex,
          region: region,
        );
        return existing == null
            ? '已加入生词本，可从笔记管理或阅读辅助工具打开。'
            : '此词句已收藏，保留原有释义和笔记。可在生词本中编辑。';
      },
    );
  } finally {
    service.close();
  }
}

String _boundedContext(String context, String selection) {
  const limit = JapaneseLookupRequest.maximumContextCharacters;
  if (context.length <= limit) return context;
  final position = context.indexOf(selection);
  var start = (position < 0 ? 0 : position - limit ~/ 2).clamp(
    0,
    context.length - limit,
  );
  var end = start + limit;
  // Avoid splitting a UTF-16 surrogate pair at either context boundary.
  if (start > 0 &&
      context.codeUnitAt(start) >= 0xDC00 &&
      context.codeUnitAt(start) <= 0xDFFF) {
    start++;
  }
  if (end < context.length &&
      context.codeUnitAt(end - 1) >= 0xD800 &&
      context.codeUnitAt(end - 1) <= 0xDBFF) {
    end--;
  }
  return context.substring(start, end);
}
