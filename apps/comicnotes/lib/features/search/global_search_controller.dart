import 'package:flutter/material.dart';

enum GlobalSearchScope { all, library, notes, content }

/// Owned by the shell so leaving search does not erase its query or position.
class GlobalSearchController extends ChangeNotifier {
  GlobalSearchController() {
    field.addListener(_queryChanged);
  }

  final field = TextEditingController();
  final focusNode = FocusNode(debugLabel: 'global-search');
  GlobalSearchScope _scope = GlobalSearchScope.all;
  int _bookPage = 0, _notePage = 0, _contentPage = 0;
  String _lastText = '';
  double scrollOffset = 0;

  String get query => field.text.trim();
  GlobalSearchScope get scope => _scope;
  int get bookPage => _bookPage;
  int get notePage => _notePage;
  int get contentPage => _contentPage;

  void _queryChanged() {
    if (_lastText == field.text) return;
    _lastText = field.text;
    _bookPage = _notePage = _contentPage = 0;
    scrollOffset = 0;
    notifyListeners();
  }

  void setScope(GlobalSearchScope scope) {
    if (_scope == scope) return;
    _scope = scope;
    scrollOffset = 0;
    notifyListeners();
  }

  void setBookPage(int page) {
    if (page < 0 || page == _bookPage) return;
    _bookPage = page;
    notifyListeners();
  }

  void setNotePage(int page) {
    if (page < 0 || page == _notePage) return;
    _notePage = page;
    notifyListeners();
  }

  void setContentPage(int page) {
    if (page < 0 || page == _contentPage) return;
    _contentPage = page;
    notifyListeners();
  }

  void clear() => field.clear();

  @override
  void dispose() {
    field.removeListener(_queryChanged);
    field.dispose();
    focusNode.dispose();
    super.dispose();
  }
}
