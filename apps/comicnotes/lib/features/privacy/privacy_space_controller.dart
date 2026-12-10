import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter/foundation.dart';

import '../../shared/pin_verifier.dart';
import 'private_library_store.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

final _pin = RegExp(r'^[0-9]{6,12}$');
final _recoveryCode = RegExp(r'^[0-9a-f]{32}$');
const _pinDomain = 'manjian-privacy-space-pin-v1';
const _recoveryDomain = 'manjian-privacy-space-recovery-v1';

bool isPrivacyPin(String value) => _pin.hasMatch(value);

String createPrivacyRecoveryCode() => generateUuidV4().toUpperCase();

String _normalizeRecoveryCode(String code) =>
    code.replaceAll(RegExp(r'[-\s]'), '').toLowerCase();

class PrivacySpaceController extends ChangeNotifier {
  PrivacySpaceController({required PrivateLibraryStore store})
    : _store = store {
    _credentials = store.credentials;
    store.addListener(_onStoreChanged);
  }

  final PrivateLibraryStore _store;
  ({String pinVerifier, String recoveryVerifier})? _credentials;
  bool _unlocked = false;
  bool _checking = false;
  int _attempt = 0;
  int _failures = 0;
  DateTime? _retryAt;

  bool get configured => _credentials != null;
  bool get unavailable => _store.unavailable;
  bool get unlocked => _unlocked && !unavailable;
  Set<SeriesId> get hiddenSeriesIds => _store.hiddenSeriesIds;
  bool get hasProtectedSeries => unavailable || hiddenSeriesIds.isNotEmpty;

  bool isPrivate(SeriesId id) => unavailable || hiddenSeriesIds.contains(id);

  bool canOpen(SeriesId id) => !unavailable && (!isPrivate(id) || unlocked);

  Duration get retryDelay {
    final remaining = _retryAt?.difference(DateTime.now()) ?? Duration.zero;
    return remaining.isNegative ? Duration.zero : remaining;
  }

  void lock() {
    _attempt++;
    if (!_unlocked) return;
    _unlocked = false;
    notifyListeners();
  }

  void _onStoreChanged() {
    if (_credentials != _store.credentials || unavailable) {
      _credentials = _store.credentials;
      _attempt++;
      _unlocked = false;
    }
    notifyListeners();
  }

  void setHidden(SeriesId id, bool hidden) {
    if (!unlocked) throw StateError(tr('请先解锁隐私空间'));
    _store.setHidden(id, hidden);
  }

  Future<bool> setup(String pin, String recoveryCode) async {
    final recovery = _normalizeRecoveryCode(recoveryCode);
    if (configured || !isPrivacyPin(pin) || !_recoveryCode.hasMatch(recovery)) {
      return false;
    }
    return _authenticate((attempt) async {
      final verifiers = await Future.wait([
        createPinVerifier(_pinDomain, pin),
        createPinVerifier(_recoveryDomain, recovery),
      ]);
      if (attempt != _attempt || configured || unavailable) return false;
      _store.saveCredentials(
        pinVerifier: verifiers[0],
        recoveryVerifier: verifiers[1],
      );
      return _complete();
    });
  }

  Future<bool> unlock(String pin) async {
    final credentials = _credentials;
    if (credentials == null || !isPrivacyPin(pin)) return false;
    return _authenticate((attempt) async {
      final matches = await matchesPinVerifier(
        credentials.pinVerifier,
        _pinDomain,
        pin,
      );
      if (attempt != _attempt || unavailable) return false;
      return matches ? _complete() : _reject();
    });
  }

  Future<bool> recover(String recoveryCode, String newPin) async {
    final credentials = _credentials;
    final recovery = _normalizeRecoveryCode(recoveryCode);
    if (credentials == null ||
        !isPrivacyPin(newPin) ||
        !_recoveryCode.hasMatch(recovery)) {
      return false;
    }
    return _authenticate((attempt) async {
      final matches = await matchesPinVerifier(
        credentials.recoveryVerifier,
        _recoveryDomain,
        recovery,
      );
      if (attempt != _attempt || unavailable) return false;
      if (!matches) return _reject();
      final verifier = await createPinVerifier(_pinDomain, newPin);
      if (attempt != _attempt || unavailable) return false;
      _store.saveCredentials(
        pinVerifier: verifier,
        recoveryVerifier: credentials.recoveryVerifier,
      );
      return _complete();
    });
  }

  Future<bool> _authenticate(Future<bool> Function(int) operation) async {
    if (_checking || unavailable || retryDelay > Duration.zero) return false;
    _checking = true;
    try {
      return await operation(_attempt);
    } finally {
      _checking = false;
    }
  }

  bool _complete() {
    if (unavailable || !configured) return false;
    _failures = 0;
    _retryAt = null;
    _unlocked = true;
    notifyListeners();
    return true;
  }

  bool _reject() {
    _failures++;
    if (_failures >= 5) {
      _retryAt = DateTime.now().add(const Duration(seconds: 30));
    }
    return false;
  }

  @override
  void dispose() {
    _attempt++;
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }
}
