import 'dart:async';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';

import 'models.dart';

final class TranslationText {
  const TranslationText(this.id, this.text);
  final String id;
  final String text;
}

abstract interface class TranslationProvider {
  TranslationEngine get engine;
  Future<Map<String, String>> translate(
    List<TranslationText> items, {
    required TranslationCancellation cancellation,
  });
  void close();
}

class TranslationFailure implements Exception {
  const TranslationFailure(this.code, this.message, {this.retryable = false});
  final String code;
  final String message;
  final bool retryable;

  @override
  String toString() => message;
}

final class TranslationCancelled extends TranslationFailure {
  const TranslationCancelled() : super('cancelled', '翻译已取消。');

  @override
  String get message => tr(super.message);
}

/// Cancellation is also observable during connection setup, retry delays and
/// between batches. A late native/HTTP response can never revive this token.
final class TranslationCancellation {
  final _cancelled = Completer<void>();
  final _listeners = <void Function()>{};

  bool get isCancelled => _cancelled.isCompleted;
  Future<void> get whenCancelled => _cancelled.future;

  void cancel() {
    if (isCancelled) return;
    _cancelled.complete();
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      try {
        listener();
      } catch (_) {}
    }
  }

  void throwIfCancelled() {
    if (isCancelled) throw TranslationCancelled();
  }

  /// Returns an unsubscribe callback. Registration after cancellation runs the
  /// listener immediately, so sockets opened during cancellation are aborted.
  void Function() onCancel(void Function() listener) {
    if (isCancelled) {
      listener();
      return () {};
    }
    _listeners.add(listener);
    return () => _listeners.remove(listener);
  }
}
