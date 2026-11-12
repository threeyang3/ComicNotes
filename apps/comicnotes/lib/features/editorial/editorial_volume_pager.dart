import 'dart:async';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/foundation.dart';

typedef EditorialPageQuery =
    List<LibraryEntry> Function(String text, int limit, int offset);

/// Bounded, debounced catalog browsing. Selecting a row performs no query and
/// never loads page maps, images or file data. All limits apply at the database.
class EditorialVolumePager extends ChangeNotifier {
  EditorialVolumePager({
    required EditorialPageQuery query,
    this.pageSize = 50,
    this.debounce = const Duration(milliseconds: 150),
  }) : _read = query {
    if (pageSize < 1 || pageSize > 100) {
      throw RangeError.range(pageSize, 1, 100, 'pageSize');
    }
  }

  final EditorialPageQuery _read;
  final int pageSize;
  final Duration debounce;
  Timer? _timer;
  bool _disposed = false;
  String _query = '';
  int _offset = 0;
  bool _pending = false;
  bool _hasNext = false;
  Object? _error;
  DocumentId? _selectedId;
  List<LibraryEntry> _items = const [];

  String get query => _query;
  int get page => _offset ~/ pageSize + 1;
  bool get pending => _pending;
  bool get hasNext => !_pending && _error == null && _hasNext;
  bool get hasPrevious => !_pending && _error == null && _offset > 0;
  Object? get error => _error;
  List<LibraryEntry> get items => _items;
  DocumentId? get selectedId => _selectedId;
  LibraryEntry? get selected => _pending || _error != null
      ? null
      : _items.where((entry) => entry.document.id == _selectedId).firstOrNull;

  void search(String text) {
    if (_disposed) return;
    final normalized = text.trim();
    if (normalized == _query) return;
    _timer?.cancel();
    _query = normalized;
    _offset = 0;
    _selectedId = null;
    _pending = true;
    _error = null;
    notifyListeners();
    _timer = Timer(debounce, reload);
  }

  void select(DocumentId id) {
    if (_disposed ||
        _pending ||
        _error != null ||
        !_items.any((entry) => entry.document.id == id)) {
      return;
    }
    _selectedId = id;
    notifyListeners();
  }

  void next() {
    if (!hasNext || _disposed) return;
    _offset += pageSize;
    reload();
  }

  void previous() {
    if (!hasPrevious || _disposed) return;
    _offset -= pageSize;
    reload();
  }

  void reload() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = null;
    _selectedId = null;
    _error = null;
    try {
      var rows = _read(_query, pageSize + 1, _offset);
      if (rows.isEmpty && _offset > 0) {
        // A deletion/sync can invalidate the last page. Do not strand the
        // picker there, and do not keep a selection from before that change.
        _offset = 0;
        rows = _read(_query, pageSize + 1, 0);
      }
      _hasNext = rows.length > pageSize;
      final seen = <DocumentId>{};
      _items = List.unmodifiable(
        rows.take(pageSize).where((entry) => seen.add(entry.document.id)),
      );
    } catch (error) {
      _error = error;
      _items = const [];
      _hasNext = false;
    }
    _pending = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
