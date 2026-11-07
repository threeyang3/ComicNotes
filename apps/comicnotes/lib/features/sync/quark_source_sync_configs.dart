import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

typedef _QuarkConfig = ({
  String accountId,
  String authProfileId,
  String displayName,
  String? pinVerifier,
});

final _verifiedAccount = RegExp(r'^uid-sha256:[0-9a-f]{64}$');
final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');

List<Map<String, Object?>> exportQuarkSourceSyncConfigs(
  SourceAccountStore store,
) {
  final configs = <_QuarkConfig>[];
  for (final row in store.all()) {
    if (row.provider != 'quark') continue;
    final verifier =
        row.quarkPinVerifier ??
        (row.quarkLoginKey == null ? null : quarkLegacyPinVerifier);
    final config = _validate(
      row.accountId,
      row.authProfileId,
      row.displayName,
      verifier,
    );
    if (config != null) configs.add(config);
  }
  configs.sort((a, b) => a.accountId.compareTo(b.accountId));
  return [
    for (final config in configs)
      {
        'provider': 'quark',
        'accountId': config.accountId,
        'authProfileId': config.authProfileId,
        'displayName': config.displayName,
        'quarkPinVerifier': config.pinVerifier,
      },
  ];
}

void validateQuarkSourceSyncConfigs(List<Object?> rows) {
  _decodeRows(rows);
}

/// Restores account metadata. The receiving device authorizes its own session.
int mergeQuarkSourceSyncConfigs(SourceAccountStore store, List<Object?> rows) {
  final incoming = _decodeRows(rows);
  final local = {
    for (final row in store.all())
      if (row.provider == 'quark') row.accountId: row,
  };
  final usedVerifiers = {
    for (final row in local.values)
      if (isPortableQuarkPinVerifier(row.quarkPinVerifier))
        row.quarkPinVerifier!,
  };
  var changed = 0;
  for (final config in incoming) {
    final verifier = config.pinVerifier;
    if (usedVerifiers.contains(verifier)) continue;
    final current = local[config.accountId];
    if (current == null) {
      final id = SourceId(generateUuidV4());
      final now = DateTime.now().toUtc();
      store.save(
        SourceAccount(
          id: id,
          provider: 'quark',
          accountId: config.accountId,
          authProfileId: config.authProfileId,
          displayName: config.displayName,
          credentialRef: 'comicnotes/quark/${id.value}',
          createdAt: now,
          updatedAt: now,
          lifecycle: SourceLifecycle.disconnected,
          // An unenrolled Quark source must first set its PIN at the origin.
          quarkPinVerifier:
              verifier ??
              (config.authProfileId == quarkLocalAuthProfileId
                  ? quarkLegacyPinVerifier
                  : null),
        ),
      );
    } else {
      if (current.authProfileId != config.authProfileId ||
          current.displayName != config.displayName ||
          !isPortableQuarkPinVerifier(verifier) ||
          isPortableQuarkPinVerifier(current.quarkPinVerifier) ||
          current.quarkLoginKey != null) {
        continue;
      }
      store.save(current.change(quarkPinVerifier: verifier));
    }
    if (isPortableQuarkPinVerifier(verifier)) usedVerifiers.add(verifier!);
    changed++;
  }
  return changed;
}

List<_QuarkConfig> _decodeRows(List<Object?> rows) {
  final accounts = <String>{};
  final verifiers = <String>{};
  final configs = <_QuarkConfig>[];
  for (final row in rows) {
    final config = switch (row) {
      final Map<String, Object?> row &&
              {
                'provider': 'quark',
                'accountId': final String account,
                'authProfileId': final String profile,
                'displayName': final String name,
                'quarkPinVerifier': final String? verifier,
              }
          when row.length == 5 =>
        _validate(account, profile, name, verifier),
      _ => null,
    };
    if (config == null ||
        !accounts.add(config.accountId) ||
        (isPortableQuarkPinVerifier(config.pinVerifier) &&
            !verifiers.add(config.pinVerifier!))) {
      throw const FormatException('Invalid Quark account configuration');
    }
    configs.add(config);
  }
  return configs;
}

_QuarkConfig? _validate(
  String account,
  String profile,
  String name,
  String? verifier,
) {
  if (name.isEmpty ||
      name.length > 256 ||
      name != name.trim() ||
      _control.hasMatch(name) ||
      name.contains('://')) {
    return null;
  }
  final valid = switch (profile) {
    quarkVerifiedAuthProfileId =>
      account.length == 75 &&
          _verifiedAccount.hasMatch(account) &&
          verifier == null,
    quarkLocalAuthProfileId =>
      isQuarkLocalAccountId(account) &&
          (verifier == null ||
              verifier == quarkLegacyPinVerifier ||
              isPortableQuarkPinVerifier(verifier)),
    _ => false,
  };
  if (!valid) return null;
  return (
    accountId: account,
    authProfileId: profile,
    displayName: name,
    pinVerifier: verifier,
  );
}
