import 'package:comicnotes_l10n/comicnotes_l10n.dart';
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

/// DeepL has its own endpoint and key; AI prompts and model settings are not
/// part of this edit and are never changed by it.
final class DeepLTranslationConfiguration {
  const DeepLTranslationConfiguration({
    required this.endpoint,
    this.apiKey,
    this.deleteKey = false,
  });

  final String endpoint;
  final String? apiKey;
  final bool deleteKey;
}

Future<bool> hasTranslationCredential(
  TranslationSettings settings,
  KeychainCredentialStore credentials,
) async =>
    settings.endpoint.isNotEmpty &&
    (await credentials.readSecret(
          settings.credentialReference,
        ))?.trim().isNotEmpty ==
        true;

Future<bool> hasDeepLCredential(
  TranslationSettings settings,
  KeychainCredentialStore credentials,
) async =>
    (await credentials.readSecret(
      settings.deeplCredentialReference,
    ))?.trim().isNotEmpty ==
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
  settings.reload();
  if (edit.deleteKey) {
    // The edit belongs to the destination shown when its form was opened.
    // A different view may have changed the current destination meanwhile.
    final endpoint = edit.endpoint.trim();
    if (endpoint.isNotEmpty) {
      final uri = Uri.tryParse(endpoint);
      if (uri == null) {
        throw TranslationFailure('configuration', tr('服务地址无效。'));
      }
      ChatCompletionsTranslationProvider.validateEndpoint(uri);
      await credentials.delete(
        TranslationSettings(endpoint: uri.toString()).credentialReference,
      );
    }
    return;
  }
  final uri = Uri.tryParse(edit.endpoint.trim());
  if (uri == null) {
    throw TranslationFailure('configuration', tr('服务地址无效。'));
  }
  ChatCompletionsTranslationProvider.validateEndpoint(uri);
  TranslationPrompts.validate(edit.translationPrompt);
  TranslationPrompts.validate(edit.explanationPrompt);
  final next = settings.value.copyWith(
    endpoint: uri.toString(),
    model: edit.model.trim(),
    translationPrompt: edit.translationPrompt,
    explanationPrompt: edit.explanationPrompt,
  );
  if (next.model.isEmpty || next.model.length > 256) {
    throw TranslationFailure('configuration', tr('请填写有效的模型名称。'));
  }
  final secret = edit.apiKey?.trim();
  if (secret != null && secret.isNotEmpty) {
    if (secret.length > 16384 ||
        secret.contains('\r') ||
        secret.contains('\n')) {
      throw TranslationFailure('configuration', tr('服务密钥格式无效。'));
    }
    await credentials.writeSecret(next.credentialReference, secret);
  } else if (!await hasTranslationCredential(next, credentials)) {
    throw TranslationFailure('configuration', tr('此服务尚未保存密钥，请填写。'));
  }
  // Merge only this form's AI fields into the latest settings. A DeepL edit or
  // explicit provider choice may have completed while Keychain was awaited.
  if (current()) {
    settings.reload();
    settings.save(
      settings.value.copyWith(
        endpoint: next.endpoint,
        model: next.model,
        translationPrompt: next.translationPrompt,
        explanationPrompt: next.explanationPrompt,
      ),
    );
  }
}

Future<void> configureDeepLService({
  required TranslationSettingsStore settings,
  required KeychainCredentialStore credentials,
  required DeepLTranslationConfiguration edit,
  bool Function()? isCurrent,
}) async {
  bool current() => isCurrent?.call() ?? true;
  if (!current()) return;
  settings.reload();
  final endpoint = TranslationSettings.canonicalDeepLEndpoint(
    edit.endpoint.trim(),
  );
  final next = settings.value.copyWith(deeplEndpoint: endpoint);
  if (edit.deleteKey) {
    // Delete the credential belonging to this form, not a newer selection.
    await credentials.delete(next.deeplCredentialReference);
    return;
  }
  final secret = edit.apiKey?.trim();
  if (secret != null && secret.isNotEmpty) {
    if (!RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(secret)) {
      throw TranslationFailure('configuration', tr('DeepL 密钥格式无效。'));
    }
    await credentials.writeSecret(next.deeplCredentialReference, secret);
  } else if (!await hasDeepLCredential(next, credentials)) {
    throw TranslationFailure('configuration', tr('此 DeepL 服务尚未保存密钥，请填写。'));
  }
  if (current()) {
    // Preserve AI fields and the user's latest explicit page provider choice.
    settings.reload();
    settings.save(settings.value.copyWith(deeplEndpoint: next.deeplEndpoint));
  }
}
