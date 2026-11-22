import '../../shared/pin_verifier.dart';

Future<String> createQuarkPinVerifier(String nickname, String pin) =>
    createPinVerifier(nickname, pin);

Future<bool> matchesQuarkPinVerifier(
  String verifier,
  String nickname,
  String pin,
) => matchesPinVerifier(verifier, nickname, pin);
