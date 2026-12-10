import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Stable local identities only. No Eagle library, filesystem path, or token.
class NoteSourceLink {
  const NoteSourceLink({
    required this.documentId,
    required this.annotationId,
    required this.pageId,
  });
  final DocumentId documentId;
  final AnnotationId annotationId;
  final PageId pageId;

  factory NoteSourceLink.fromAnnotation(Annotation note) => NoteSourceLink(
    documentId: note.documentId,
    annotationId: note.id,
    pageId: note.pageId,
  );

  Uri get uri => Uri(
    scheme: 'manjian',
    host: 'note',
    queryParameters: {
      'v': '1',
      'document': documentId.value,
      'annotation': annotationId.value,
      'page': pageId.value,
    },
  );

  factory NoteSourceLink.parse(String raw) {
    final uri = Uri.tryParse(raw);
    const keys = {'v', 'document', 'annotation', 'page'};
    if (uri == null ||
        raw.length > 4096 ||
        uri.scheme != 'manjian' ||
        uri.host != 'note' ||
        uri.hasPort ||
        uri.userInfo.isNotEmpty ||
        uri.path.isNotEmpty ||
        uri.hasFragment ||
        uri.queryParametersAll.keys.toSet().difference(keys).isNotEmpty ||
        uri.queryParametersAll.length != keys.length ||
        uri.queryParametersAll.values.any((values) => values.length != 1) ||
        uri.queryParameters['v'] != '1') {
      throw FormatException(tr('无法识别的漫笺来源链接'));
    }
    String identity(String key) {
      final value = uri.queryParameters[key]!;
      if (value.trim().isEmpty ||
          value.runes.any((rune) => rune < 32 || rune == 127)) {
        throw FormatException(tr('来源链接缺少有效的定位信息'));
      }
      return value;
    }

    return NoteSourceLink(
      documentId: DocumentId(identity('document')),
      annotationId: AnnotationId(identity('annotation')),
      pageId: PageId(identity('page')),
    );
  }
}
