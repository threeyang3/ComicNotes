import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

import '../light_novel/light_novel_models.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// An exact-file reading target. The launcher still verifies the fingerprint
/// against the opened bytes, even when the catalogue has an expected version.
typedef VocabularySourceTarget = ({
  LibraryEntry entry,
  LightNovelTextAnchor anchor,
});

class VocabularySourceUnavailable implements Exception {
  const VocabularySourceUnavailable(this.message);
  final String message;
}

VocabularySourceTarget resolveVocabularyTextSource(
  LibraryCatalog catalog,
  VocabularyEntry vocabulary,
) {
  final source = vocabulary.textSource;
  final id = vocabulary.documentId;
  if (source == null || id == null) {
    throw VocabularySourceUnavailable(tr('此词条没有 EPUB 原文位置，释义和笔记仍然保留。'));
  }
  // Never substitute a same-title book, a different edition, or an alias. A
  // CFI only describes positions within the exact revision saved by the user.
  final entry = catalog.browseDocument(DocumentId(id));
  if (entry == null) {
    throw VocabularySourceUnavailable(tr('原书已不在当前资料库中，收藏的原文、释义和笔记仍然保留。'));
  }
  if (entry.document.format != DocumentFormat.epub ||
      (entry.document.fingerprint != null &&
          entry.document.fingerprint != source.fingerprint)) {
    throw VocabularySourceUnavailable(tr('原书版本已变化，未跳到其他版本。收藏的原文、释义和笔记仍然保留。'));
  }
  try {
    source.validate();
    return (
      entry: entry,
      anchor: LightNovelTextAnchor.fromJson({
        'documentId': id,
        ...source.toJson(),
      }),
    );
  } on ArgumentError {
    throw VocabularySourceUnavailable(tr('此词条的原文位置无效，释义和笔记仍然保留。'));
  } on FormatException {
    throw VocabularySourceUnavailable(tr('此词条的原文位置无效，释义和笔记仍然保留。'));
  }
}
