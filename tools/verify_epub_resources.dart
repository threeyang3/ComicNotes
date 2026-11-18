// Run from the repository root with an authorized EPUB path. The source book
// stays outside the repository; a temporary copy is removed after validation.
// Output contains structure counts only, never chapter text or embedded assets.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:xml/xml.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    stderr.writeln(
      'Usage: dart run tools/verify_epub_resources.dart <book.epub>',
    );
    exitCode = 64;
    return;
  }
  final workspace = await Directory.systemTemp.createTemp('epub-resources-');
  ComicDocument? document;
  Future<void>? cleaning;
  Future<void> cleanup() => cleaning ??= () async {
    try {
      await document?.close();
    } finally {
      if (await workspace.exists()) await workspace.delete(recursive: true);
    }
  }();

  final signals = <StreamSubscription<ProcessSignal>>[];
  if (!Platform.isWindows) {
    for (final (signal, code) in [
      (ProcessSignal.sigint, 130),
      (ProcessSignal.sigterm, 143),
    ]) {
      signals.add(
        signal.watch().listen((_) async {
          try {
            await cleanup();
          } finally {
            exit(code);
          }
        }),
      );
    }
  }

  try {
    final local = await File(
      arguments.single,
    ).copy('${workspace.path}/book.epub');
    final source = _CountingSource(await LocalFileDataSource.open(local.path));
    final opened = await EpubDocument.openSource(
      source,
      id: const DocumentId('epub-resource-verification'),
    );
    document = opened;
    final openReadBytes = source.bytesRead;
    final publication = opened.epubPublication;
    if (publication == null) {
      stdout.writeln(
        jsonEncode({'documentKind': 'image', 'pages': opened.pageCount}),
      );
      exitCode = 1;
      return;
    }
    final package = XmlDocument.parse(
      utf8.decode(
        (await opened.readEpubResource(publication.packagePath)).bytes,
      ),
    );
    final manifest = package.descendants.whereType<XmlElement>().firstWhere(
      (element) => element.name.local == 'manifest',
    );
    final declaredTypes = SplayTreeMap<String, int>();
    final servedTypes = SplayTreeMap<String, int>();
    final failuresByType = SplayTreeMap<String, int>();
    var resources = 0, successes = 0, maximumResourceBytes = 0;
    var noterefs = 0, footnotes = 0, duokanLinks = 0, duplicateIdChapters = 0;
    for (final item in manifest.childElements.where(
      (element) => element.name.local == 'item',
    )) {
      resources++;
      final declared = item.getAttribute('media-type') ?? '';
      declaredTypes.update(declared, (count) => count + 1, ifAbsent: () => 1);
      try {
        final path = Uri(
          path: publication.packagePath,
        ).resolve(item.getAttribute('href') ?? '').pathSegments.join('/');
        final resource = await opened.readEpubResource(path);
        servedTypes.update(
          resource.mediaType,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
        if (resource.bytes.length > maximumResourceBytes) {
          maximumResourceBytes = resource.bytes.length;
        }
        if (resource.mediaType != 'application/xhtml+xml') {
          successes++;
          continue;
        }
        final chapter = XmlDocument.parse(utf8.decode(resource.bytes));
        final ids = <String, int>{};
        for (final element in chapter.descendants.whereType<XmlElement>()) {
          final types =
              (element.getAttribute(
                        'type',
                        namespace: 'http://www.idpf.org/2007/ops',
                      ) ??
                      '')
                  .split(RegExp(r'\s+'));
          if (types.contains('noteref')) noterefs++;
          if (types.contains('footnote')) footnotes++;
          if ((element.getAttribute('class') ?? '')
              .split(RegExp(r'\s+'))
              .contains('duokan-footnote')) {
            duokanLinks++;
          }
          final id = element.getAttribute('id');
          if (id != null)
            ids.update(id, (count) => count + 1, ifAbsent: () => 1);
        }
        if (ids.values.any((count) => count > 1)) duplicateIdChapters++;
        successes++;
      } catch (_) {
        failuresByType.update(
          declared,
          (count) => count + 1,
          ifAbsent: () => 1,
        );
      }
    }
    final cover = await opened.coverBytes();
    stdout.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'documentKind': 'reflowable-text',
        'epubVersion': package.rootElement.getAttribute('version'),
        'archiveBytes': await local.length(),
        'bytesReadToOpen': openReadBytes,
        'spineItems': publication.spine.length,
        'navigationItems': publication.navigation.length,
        'manifestResources': resources,
        'resourcesReadSuccessfully': successes,
        'resourceReadFailures': failuresByType.values.fold<int>(
          0,
          (sum, count) => sum + count,
        ),
        'declaredMediaTypes': declaredTypes,
        'servedMediaTypes': servedTypes,
        'failuresByDeclaredMediaType': failuresByType,
        'maximumResourceBytes': maximumResourceBytes,
        'coverBytes': cover.length,
        'footnoteReferences': noterefs,
        'footnotes': footnotes,
        'duokanFootnoteLinks': duokanLinks,
        'chaptersWithDuplicateIds': duplicateIdChapters,
      }),
    );
    if (failuresByType.isNotEmpty) exitCode = 1;
  } catch (error) {
    // Errors may contain a book path or chapter text; report only the category.
    stdout.writeln(
      jsonEncode({'fatalErrorType': error.runtimeType.toString()}),
    );
    exitCode = 1;
  } finally {
    for (final signal in signals) {
      await signal.cancel();
    }
    await cleanup();
  }
}

final class _CountingSource implements RandomAccessDataSource {
  _CountingSource(this.inner);
  final RandomAccessDataSource inner;
  int bytesRead = 0;
  @override
  String get identifier => inner.identifier;
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() => inner.length();
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    final bytes = await inner.read(offset, maxLength);
    bytesRead += bytes.length;
    return bytes;
  }

  @override
  Future<void> close() => inner.close();
}
