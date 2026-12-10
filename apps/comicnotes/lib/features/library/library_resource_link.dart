import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

sealed class LibraryResourceLink {
  const LibraryResourceLink();

  static final _prefix = RegExp(
    r'^manjian://(?:series|document)\?',
    caseSensitive: false,
  );
  static final _invalidEscape = RegExp(r'%(?![0-9a-fA-F]{2})');
  static final _lineBreak = RegExp(r'\r\n?|\n');
  static final _markdownPunctuation = RegExp(r'[\\`*_[\]<>#&~|]');

  Uri get uri;

  String markdown(String label) {
    final escaped = label
        .replaceAll(_lineBreak, ' ')
        .replaceAllMapped(_markdownPunctuation, (match) => '\\${match[0]}');
    return '[$escaped](<$uri>)';
  }

  factory LibraryResourceLink.parse(String raw) {
    final invalid = FormatException(tr('无法识别的漫笺资源链接'));
    if (raw.length > 4096 ||
        !_prefix.hasMatch(raw) ||
        _invalidEscape.hasMatch(raw)) {
      throw invalid;
    }

    final uri = Uri.parse(raw);
    final isSeries = uri.host == 'series';
    final query = uri.queryParametersAll;
    final expectedCount = isSeries ? 2 : 3;
    if (uri.hasFragment ||
        query.length != expectedCount ||
        uri.query.split('&').length != expectedCount ||
        query.values.any((values) => values.length != 1) ||
        query['v']?.single != '1' ||
        (!isSeries && query['open']?.single != 'start')) {
      throw invalid;
    }

    final identity = query[isSeries ? 'series' : 'document']?.single;
    if (identity == null ||
        identity.trim().isEmpty ||
        identity.runes.any((rune) => rune < 32 || rune == 127)) {
      throw invalid;
    }
    return isSeries
        ? SeriesResourceLink(SeriesId(identity))
        : DocumentResourceLink(DocumentId(identity));
  }
}

final class SeriesResourceLink extends LibraryResourceLink {
  const SeriesResourceLink(this.seriesId);

  final SeriesId seriesId;

  @override
  Uri get uri => Uri(
    scheme: 'manjian',
    host: 'series',
    queryParameters: {'v': '1', 'series': seriesId.value},
  );
}

final class DocumentResourceLink extends LibraryResourceLink {
  const DocumentResourceLink(this.documentId);

  final DocumentId documentId;

  @override
  Uri get uri => Uri(
    scheme: 'manjian',
    host: 'document',
    queryParameters: {'v': '1', 'document': documentId.value, 'open': 'start'},
  );
}

Future<void> copyLibraryResourceLink(
  BuildContext context,
  LibraryResourceLink link, {
  String? markdownLabel,
}) async {
  final text = markdownLabel == null
      ? link.uri.toString()
      : link.markdown(markdownLabel);
  CNNotice notice;
  try {
    await Clipboard.setData(ClipboardData(text: text));
    notice = CNNotice(
      title: markdownLabel == null ? tr('已复制链接') : tr('已复制 Markdown 链接'),
      kind: CNNoticeKind.success,
    );
  } catch (_) {
    notice = CNNotice(title: tr('复制链接失败，请重试。'), kind: CNNoticeKind.error);
  }
  if (!context.mounted) return;
  cnShowNotice(context, notice, replaceCurrent: true);
}
