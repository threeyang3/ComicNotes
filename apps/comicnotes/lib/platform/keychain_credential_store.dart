import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/services.dart';

class KeychainCredentialStore implements CredentialStore {
  const KeychainCredentialStore({
    this.channel = const MethodChannel('comicnotes/platform'),
  });
  final MethodChannel channel;
  Future<T?> _invoke<T>(String operation, Map<String, String> values) async {
    if (!values['key']!.startsWith('comicnotes/')) {
      throw const AccountException(AccountProblem.denied);
    }
    try {
      return await channel.invokeMethod<T>(operation, values);
    } on PlatformException catch (e) {
      throw AccountException(switch (e.code) {
        'locked' => AccountProblem.locked,
        'denied' => AccountProblem.denied,
        'corrupt' => AccountProblem.corrupt,
        'writeFailed' => AccountProblem.writeFailed,
        'deleteFailed' => AccountProblem.deleteFailed,
        _ => AccountProblem.unavailable,
      });
    } on MissingPluginException {
      throw const AccountException(AccountProblem.unavailable);
    }
  }

  @override
  Future<CredentialBundle?> read(String reference) async {
    final value = await readSecret(reference);
    return value == null ? null : CredentialBundle.decode(value);
  }

  @override
  Future<void> write(String reference, CredentialBundle bundle) =>
      writeSecret(reference, bundle.encode());

  Future<String?> readSecret(String reference) =>
      _invoke<String>('read', {'key': reference});

  Future<void> writeSecret(String reference, String value) =>
      _invoke<void>('write', {'key': reference, 'value': value});

  @override
  Future<void> delete(String reference) async {
    await _invoke<void>('delete', {'key': reference});
  }
}
