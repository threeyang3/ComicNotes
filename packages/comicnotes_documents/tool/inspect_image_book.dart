import 'dart:convert';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) throw ArgumentError('Pass a local EPUB or MOBI path');
  final ComicDocument book = args.single.toLowerCase().endsWith('.mobi')
      ? await MobiComicDocument.openSource(
          await LocalFileDataSource.open(args.single),
          id: const DocumentId('inspection'),
        )
      : await EpubComicDocument.openSource(
          await LocalFileDataSource.open(args.single),
          id: const DocumentId('inspection'),
        );
  try {
    var total = 0;
    for (var page = 0; page < book.pageCount; page++) {
      total += (await book.readPage(page)).length;
    }
    print(
      jsonEncode({
        'pages': book.pageCount,
        'rightToLeft': book.prefersRightToLeft,
        'coverBytes': (await book.coverBytes()).length,
        'verifiedPageBytes': total,
      }),
    );
  } finally {
    await book.close();
  }
}
