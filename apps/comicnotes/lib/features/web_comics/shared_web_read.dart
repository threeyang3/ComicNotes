import 'package:comicnotes_documents/comicnotes_documents.dart';

/// A page fetch or manifest advance can be needed by several consumers.
/// Cancel the upstream operation only after its last consumer has left.
class SharedWebRead<T> {
  SharedWebRead(Future<T> Function(CancellationToken) start) {
    _result = start(_owner.token);
  }

  final _owner = CancellationController();
  late final Future<T> _result;
  int _users = 0;
  bool get abandoned => _owner.token.isCancelled;

  Future<T> join(CancellationToken? consumer) async {
    _users++;
    try {
      return await (consumer?.wait(_result) ?? _result);
    } finally {
      if (--_users == 0) cancel();
    }
  }

  void cancel() => _owner.cancel();
}
