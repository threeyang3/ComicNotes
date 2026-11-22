import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';

Uint8List remoteArchive({
  int count = 12,
  bool badImage = false,
  bool empty = false,
  bool wideFirstPage = false,
  String? comicInfo,
}) {
  final zip = Archive();
  if (comicInfo != null) {
    zip.addFile(
      ArchiveFile.bytes(
        'ComicInfo.xml',
        Uint8List.fromList(utf8.encode(comicInfo)),
      ),
    );
  }
  final random = Random(42);
  for (var i = 0; i < count; i++) {
    final image = img.Image(
      width: i == 0 && wideFirstPage ? 512 : 256,
      height: 256,
    );
    for (final pixel in image) {
      pixel.setRgb(
        random.nextInt(256),
        random.nextInt(256),
        random.nextInt(256),
      );
    }
    final bytes = badImage ? [1, 2, 3] : img.encodePng(image);
    zip.addFile(
      ArchiveFile.bytes(
        empty ? 'text$i.txt' : 'page${i.toString().padLeft(2, '0')}.png',
        bytes,
      ),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(zip));
}

Future<void> checkImage(Uint8List bytes) async {
  final image = img.decodeImage(bytes);
  if (image == null || image.width != 256 || image.height != 256) {
    throw const ComicDocumentException('Invalid synthetic image');
  }
}

final candidate = SourceEntry(
  locator: SourceLocator('opaque-file'),
  name: 'Volume.cbz',
  kind: SourceEntryKind.file,
);
final childDirectory = SourceEntry(
  locator: SourceLocator('opaque-child'),
  name: 'Folder',
  kind: SourceEntryKind.directory,
);

class RemoteFixture implements StorageSource {
  RemoteFixture(this.bytes, {this.id = const SourceId('account-A')});
  Uint8List bytes;
  @override
  final SourceId id;
  @override
  String get displayName => 'Synthetic account';
  @override
  SourceCapabilities get capabilities =>
      const SourceCapabilities(browse: true, stat: true, randomAccess: true);
  final directories = <SourceLocator, List<SourceEntry>>{
    SourceLocator('opaque-root'): [childDirectory],
    childDirectory.locator: [candidate],
  };
  Future<List<SourceEntry>> Function(SourceLocator)? listOverride;
  Future<void> Function()? beforeStat;
  final statOverrides = <SourceLocator, SourceStat>{};
  Future<void> Function()? beforeOpen;
  Future<void> Function()? beforeRead;
  Object? readError, closeError;
  String revision = 'v1';
  int lists = 0, opens = 0, closes = 0, reads = 0, transferred = 0, stats = 0;
  final listed = <SourceLocator>[];
  @override
  Future<List<SourceEntry>> list(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    lists++;
    listed.add(locator);
    return listOverride != null
        ? listOverride!(locator)
        : directories[locator] ?? [];
  }

  @override
  Future<SourceStat> stat(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    stats++;
    await beforeStat?.call();
    return statOverrides[locator] ??
        SourceStat(
          locator: locator,
          kind: SourceEntryKind.file,
          size: bytes.length,
          revision: revision,
        );
  }

  @override
  Future<RandomAccessDataSource> openRandomAccess(
    SourceLocator locator, {
    CancellationToken? cancellation,
  }) async {
    opens++;
    await beforeOpen?.call();
    return _Bytes(this);
  }
}

class _Bytes implements RandomAccessDataSource {
  _Bytes(this.owner);
  final RemoteFixture owner;
  bool closed = false;
  @override
  String get identifier => 'synthetic';
  @override
  bool get supportsRandomAccess => true;
  @override
  Future<int> length() async => owner.bytes.length;
  @override
  Future<Uint8List> read(int offset, int maxLength) async {
    await owner.beforeRead?.call();
    if (owner.readError != null) throw owner.readError!;
    if (closed) throw StateError('read after close');
    final result = Uint8List.sublistView(
      owner.bytes,
      offset,
      min(offset + maxLength, owner.bytes.length),
    );
    owner.reads++;
    owner.transferred += result.length;
    return result;
  }

  @override
  Future<void> close() async {
    owner.closes++;
    if (closed) throw StateError('double close');
    closed = true;
    if (owner.closeError != null) throw owner.closeError!;
  }
}
