import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter/widgets.dart';

import 'privacy_space_controller.dart';

class PrivacySpaceScope extends InheritedNotifier<PrivacySpaceController> {
  const PrivacySpaceScope({
    super.key,
    required PrivacySpaceController privacy,
    required this.catalog,
    required super.child,
  }) : super(notifier: privacy);

  final LibraryCatalog catalog;
  PrivacySpaceController get privacy => notifier!;

  static PrivacySpaceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PrivacySpaceScope>();

  bool isPublicDocument(String? documentId) {
    if (privacy.unavailable) return false;
    if (documentId == null || privacy.hiddenSeriesIds.isEmpty) return true;
    final id = DocumentId(documentId);
    final alias = catalog.resolveDocumentAlias(id);
    final entry =
        catalog.browseDocument(id) ??
        (alias == null ? null : catalog.browseDocument(alias));
    return entry == null || !privacy.isPrivate(entry.series.id);
  }
}
