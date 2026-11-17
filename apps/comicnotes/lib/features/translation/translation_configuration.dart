import 'package:comicnotes_translation/comicnotes_translation.dart';

import '../../platform/keychain_credential_store.dart';
import 'translation_settings.dart';

/// A settings edit, never a request to send text to a provider.
final class OnlineTranslationConfiguration {
  const OnlineTranslationConfiguration({
    required this.endpoint,
    required this.model,
    required this.translationPrompt,
    required this.explanationPrompt,
    this.apiKey,
    this.deleteKey = false,
  });

  final String endpoint, model, translationPrompt, explanationPrompt;
  final String? apiKey;
  final bool deleteKey;
}

Future<bool> hasTranslationCredential(
  TranslationSettings settings,
  KeychainCredentialStore credentials,
) async =>
    settings.endpoint.isNotEmpty &&
    (await credentials.readSecret(settings.credentialReference))?.isNotEmpty ==
        true;

/// Share endpoint/key validation between the reader and the OCR tool. The
/// caller can invalidate a pending settings edit if its owning view closes.
Future<void> configureTranslationService({
  required TranslationSettingsStore settings,
  required KeychainCredentialStore credentials,
  required OnlineTranslationConfiguration edit,
  bool Function()? isCurrent,
}) async {
  bool current() => isCurrent?.call() ?? true;
  if (!current()) return;
  if (edit.deleteKey) {
    if (settings.value.endpoint.isNotEmpty) {
      await credentials.delete(settings.value.credentialReference);
    }
    return;
  }
  final uri = Uri.tryParse(edit.endpoint.trim());
  if (uri == null) {
    throw const TranslationFailure('configuration', '服务地址无效。');
  }
  ChatCompletionsTranslationProvider.validateEndpoint(uri);
  TranslationPrompts.validate(edit.translationPrompt);
  TranslationPrompts.validate(edit.explanationPrompt);
  final next = TranslationSettings(
    provider: ReadingTranslationProvider.online,
    endpoint: uri.toString(),
    model: edit.model.trim(),
    translationPrompt: edit.translationPrompt,
    explanationPrompt: edit.explanationPrompt,
  );
  if (next.model.isEmpty || next.model.length > 256) {
    throw const TranslationFailure('configuration', '请填写有效的模型名称。');
  }
  final secret = edit.apiKey?.trim();
  if (secret != null && secret.isNotEmpty) {
    if (secret.length > 16384 ||
        secret.contains('\r') ||
        secret.contains('\n')) {
      throw const TranslationFailure('configuration', '服务密钥格式无效。');
    }
    await credentials.writeSecret(next.credentialReference, secret);
  } else if (!await hasTranslationCredential(next, credentials)) {
    throw const TranslationFailure('configuration', '此服务尚未保存密钥，请填写。');
  }
  if (current()) settings.save(next);
}
