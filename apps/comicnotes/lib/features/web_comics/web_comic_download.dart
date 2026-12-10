import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'web_comic_document.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

typedef DownloadedWebPart = ({
  String source,
  String comic,
  String chapter,
  int chapterStart,
  int start,
  WebPageOrigin origin,
});

typedef ImportWebComic =
    Future<void> Function(
      String path,
      CancellationToken token,
      List<DownloadedWebPart> parts,
    );

class WebDownloadChapter {
  const WebDownloadChapter(this.id, this.title, {this.group = ''});
  final String? id;
  final String title, group;
}

typedef OpenDownloadChapter =
    Future<ComicDocument> Function(
      WebDownloadChapter chapter,
      CancellationToken token,
    );

String webDownloadFilename(String series, String title) {
  final name = String.fromCharCodes(
    '$series $title'
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), ' ')
        .trim()
        .runes
        .take(54),
  );
  return trf('漫画 {name}.cbz', {'name': name});
}

/// Each archive lives in a private staging directory until the normal library
/// importer has verified and copied it. Only one source page is held at a time.
Future<void> downloadWebComic({
  required String series,
  required String title,
  required List<WebDownloadChapter> chapters,
  required OpenDownloadChapter open,
  required ImportWebComic importFile,
  required CancellationToken token,
  required void Function(String chapter, int done, int total) onProgress,
  bool closeDocuments = true,
  Directory? temporaryParent,
}) async {
  if (chapters.isEmpty) throw FormatException(tr('请选择要下载的章节。'));
  token.throwIfCancelled();
  final dir = await (temporaryParent ?? Directory.systemTemp).createTemp(
    'manjian-web-download-',
  );
  try {
    final file = File(p.join(dir.path, webDownloadFilename(series, title)));
    final parts = <DownloadedWebPart>[];
    var count = 0;
    await _writeCbz(file.path, series, title, (addPage) async {
      bool? rightToLeft;
      for (final chapter in chapters) {
        token.throwIfCancelled();
        onProgress(chapter.title, 0, 0);
        final doc = await open(chapter, token);
        try {
          token.throwIfCancelled();
          if (doc.pageCount < 1) {
            throw FormatException(
              trf('「{title}」没有页图。', {'title': chapter.title}),
            );
          }
          if (doc is WebComicDocument) {
            var start = count;
            for (final origin in doc.pageOrigins) {
              parts.add((
                source: doc.source,
                comic: doc.comic,
                chapter: chapter.title,
                chapterStart: count,
                start: start,
                origin: origin,
              ));
              start += origin.pages;
            }
          }
          rightToLeft ??= doc.prefersRightToLeft;
          for (var i = 0; i < doc.pageCount; i++) {
            token.throwIfCancelled();
            onProgress(chapter.title, i, doc.pageCount);
            final bytes =
                await (doc.cancellablePageRead?.call(i, token) ??
                    doc.readPage(i));
            token.throwIfCancelled();
            await addPage(bytes, i == 0 ? chapter.title : null);
            count++;
          }
        } finally {
          if (closeDocuments) await doc.close();
        }
      }
      token.throwIfCancelled();
      return rightToLeft == true;
    });
    token.throwIfCancelled();
    onProgress(tr('正在加入本机书库'), count, count);
    await importFile(file.path, token, parts);
  } finally {
    await dir.delete(recursive: true);
  }
}

// Only one page is in transit. Each acknowledgement follows its CRC and
// synchronous ZIP write on the worker, providing backpressure to the network.
Future<void> _writeCbz(
  String path,
  String series,
  String title,
  Future<bool> Function(Future<void> Function(Uint8List, String?)) produce,
) async {
  final replies = ReceivePort(), exited = ReceivePort();
  final messages = StreamIterator<dynamic>(replies);
  SendPort? commands;
  Future<dynamic> receive() async {
    if (!await messages.moveNext() || messages.current == null) {
      throw StateError(tr('归档进程已结束。'));
    }
    final response = messages.current;
    if (response is FormatException) throw response;
    if (response is List) {
      throw FileSystemException(
        trf('无法写入归档：{first}', {'first': response.first}),
        path,
      );
    }
    return response;
  }

  Future<dynamic>? done;
  try {
    await Isolate.spawn(
      _archiveMain,
      (replies.sendPort, path, series, title),
      onExit: exited.sendPort,
      onError: replies.sendPort,
    );
    done = exited.first.then((_) => replies.sendPort.send(null));
    final sender = commands = await receive() as SendPort;
    final rightToLeft = await produce((bytes, bookmark) async {
      sender.send((TransferableTypedData.fromList([bytes]), bookmark));
      await receive();
    });
    sender.send((rightToLeft: rightToLeft));
    await receive();
  } finally {
    commands?.send(null);
    await done;
    await messages.cancel();
    replies.close();
    exited.close();
  }
}

void _archiveMain((SendPort, String, String, String) args) async {
  final (reply, path, series, title) = args;
  final commands = ReceivePort();
  final starts = <int, String>{};
  var count = 0;
  final output = OutputFileStream(path);
  try {
    final zip = ZipEncoder()..startEncode(output, modified: DateTime(2000));
    reply.send(commands.sendPort);
    await for (final message in commands) {
      if (message == null) return;
      if (message case (rightToLeft: final bool rightToLeft)) {
        _addComicInfo(
          zip,
          series,
          title,
          count,
          starts,
          rightToLeft: rightToLeft,
        );
        zip.endEncode();
        output.closeSync();
        reply.send(true);
        return;
      }
      final (transfer, bookmark) = message as (TransferableTypedData, String?);
      if (bookmark != null) starts[count] = bookmark;
      final bytes = transfer.materialize().asUint8List();
      final ext = switch (bytes) {
        [0xff, 0xd8, ...] => 'jpg',
        [0x89, 0x50, 0x4e, 0x47, ...] => 'png',
        [71, 73, 70, 56, ...] => 'gif',
        [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => 'webp',
        _ => throw FormatException(
          trf('第 {count} 页不是支持的图片。', {'count': count + 1}),
        ),
      };
      final entry = '${(++count).toString().padLeft(7, '0')}.$ext';
      zip.add(ArchiveFile.noCompress(entry, bytes.length, bytes));
      reply.send(true);
    }
  } on FormatException catch (e) {
    reply.send(e);
  } finally {
    commands.close();
    output.closeSync();
  }
}

void _addComicInfo(
  ZipEncoder zip,
  String series,
  String title,
  int count,
  Map<int, String> starts, {
  required bool rightToLeft,
}) {
  final b = XmlBuilder();
  b.element(
    'ComicInfo',
    nest: () {
      b.element('Series', nest: series);
      b.element('Title', nest: title);
      if (rightToLeft) b.element('Manga', nest: 'YesAndRightToLeft');
      b.element('PageCount', nest: count.toString());
      b.element(
        'Pages',
        nest: () {
          for (final entry in starts.entries) {
            b.element(
              'Page',
              attributes: {
                'Image': entry.key.toString(),
                'Bookmark': entry.value,
              },
            );
          }
        },
      );
    },
  );
  final data = utf8.encode(b.buildDocument().toXmlString());
  zip.add(ArchiveFile.noCompress('ComicInfo.xml', data.length, data));
}
