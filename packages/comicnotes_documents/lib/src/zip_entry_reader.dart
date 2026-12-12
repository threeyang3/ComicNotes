part of 'cbz_document.dart';

Future<Uint8List> _readZipEntry(
  RandomAccessDataSource source,
  _ZipEntry entry, {
  CancellationToken? closing,
  CancellationToken? cancellation,
}) async {
  void Function()? release;
  try {
    if ((entry.flags & 1) != 0) {
      throw const ComicDocumentException(
        'Encrypted CBZ entries are unsupported',
      );
    }
    final expanded = entry.compressionMethod == 8 ? entry.uncompressedSize : 0;
    // One input buffer and its transfer to a worker may coexist with the
    // output. Include read-ahead and bounded partial-read scratch as well.
    final prefixBytes = math.min(
      CbzDocument._maxEntryPrefixRead,
      30 + entry.nameByteLength + entry.compressedSize,
    );
    release = await CbzDocument._zipBuffers.acquire(
      2 * entry.compressedSize +
          expanded +
          prefixBytes +
          math.min(CbzDocument._maxEntrySuffixRead, entry.compressedSize),
      cancellation: cancellation,
      closing: closing,
    );
    cancellation?.throwIfCancelled();
    closing?.throwIfCancelled();
    final Uint8List? prefix;
    if (source is CachedRandomAccessDataSource) {
      // The central filename length is only a hint. The actual local header
      // decides the payload offset, and local extra fields may differ.
      final hint = 30 + entry.nameByteLength + entry.compressedSize;
      // Coalesce the header and up to 2 MiB of known entry data. Typical
      // high-resolution pages can fit here without a second network read.
      final batchBlocks = math.min(
        CbzDocument._maxEntryPrefixRead ~/ source.blockSize,
        source.maxCachedBytes ~/ source.blockSize,
      );
      final batchLength =
          batchBlocks * source.blockSize -
          entry.localHeaderOffset % source.blockSize;
      prefix = await source.readCancellable(
        entry.localHeaderOffset,
        math.min(hint, math.max(30, batchLength)),
        cancellation: cancellation,
        maxBlocksPerBatch: math.max(1, batchBlocks),
      );
    } else {
      prefix = null;
    }
    final localHeader =
        prefix ??
        await CbzDocument._readExact(
          source,
          entry.localHeaderOffset,
          30,
          cancellation: cancellation,
        );
    if (localHeader.length < 30) {
      throw const ComicDocumentException('Unexpected end of CBZ file');
    }
    if (CbzDocument._u32(localHeader, 0) !=
        CbzDocument._localFileHeaderSignature) {
      throw const ComicDocumentException('Invalid CBZ local file header');
    }
    final nameLength = CbzDocument._u16(localHeader, 26);
    final extraLength = CbzDocument._u16(localHeader, 28);
    final compressed = await _readEntryPayload(
      source,
      entry,
      30 + nameLength + extraLength,
      prefix,
      cancellation: cancellation,
    );
    cancellation?.throwIfCancelled();
    if (math.max(entry.compressedSize, entry.uncompressedSize) <
        CbzDocument._largeEntrySize) {
      return _decodeZipEntry(compressed, entry);
    }
    final finish = await CbzDocument._zipWorkers.acquire(
      1,
      cancellation: cancellation,
      closing: closing,
    );
    try {
      cancellation?.throwIfCancelled();
      closing?.throwIfCancelled();
      final bytes = await _decodeOnWorker(
        TransferableTypedData.fromList([compressed]),
        entry,
      );
      cancellation?.throwIfCancelled();
      return bytes;
    } finally {
      finish();
    }
  } on SourceException {
    rethrow;
  } on ComicDocumentException {
    rethrow;
  } catch (error) {
    throw ComicDocumentException('Could not read page ${entry.name}: $error');
  } finally {
    release?.call();
  }
}

// Isolate.run transfers the result on exit. Wrapping it in another
// TransferableTypedData would copy the entire expanded page first.
Future<Uint8List> _decodeOnWorker(
  TransferableTypedData input,
  _ZipEntry entry,
) => Isolate.run(
  () => _decodeZipEntry(input.materialize().asUint8List(), entry),
  debugName: 'ZIP inflate and CRC',
);

Uint8List _decodeZipEntry(Uint8List compressed, _ZipEntry entry) {
  final bytes = switch (entry.compressionMethod) {
    0 => compressed,
    8 => _inflateZipEntry(compressed, entry.uncompressedSize),
    _ => throw ComicDocumentException(
      'Unsupported ZIP compression method ${entry.compressionMethod}',
    ),
  };
  if (bytes.isEmpty) {
    throw ComicDocumentException('Page ${entry.name} is empty');
  }
  if (bytes.length != entry.uncompressedSize) {
    throw ComicDocumentException('Page ${entry.name} has an invalid size');
  }
  if (getCrc32(bytes) != entry.crc32) {
    throw ComicDocumentException('Page ${entry.name} failed CRC validation');
  }
  return bytes;
}

Uint8List _inflateZipEntry(Uint8List compressed, int size) {
  // Decode into one bounded destination using the platform zlib. Checking
  // every output chunk preserves the ZIP-size limit without growing an
  // intermediate output stream or copying its completed page buffer.
  final output = _ZipInflateOutput(size);
  ZLibDecoder(raw: true).startChunkedConversion(output)
    ..add(compressed)
    ..close();
  return output.bytes;
}

Future<Uint8List> _readEntryPayload(
  RandomAccessDataSource source,
  _ZipEntry entry,
  int payloadOffset,
  Uint8List? prefix, {
  CancellationToken? cancellation,
}) async {
  final available = prefix == null
      ? 0
      : math.max(0, prefix.length - payloadOffset);
  if (available == 0 &&
      entry.compressedSize <= CbzDocument._maxEntryPrefixRead) {
    return CbzDocument._readExact(
      source,
      entry.localHeaderOffset + payloadOffset,
      entry.compressedSize,
      cancellation: cancellation,
    );
  }
  if (prefix != null && entry.compressedSize <= available) {
    return Uint8List.sublistView(
      prefix,
      payloadOffset,
      payloadOffset + entry.compressedSize,
    );
  }

  final result = Uint8List(entry.compressedSize);
  if (available > 0) result.setRange(0, available, prefix!, payloadOffset);
  var written = available;
  while (written < entry.compressedSize) {
    // Do not retain an entire large suffix beside the assembled page. Each
    // temporary buffer remains at most one existing default cache batch.
    final count = math.min(
      CbzDocument._maxEntrySuffixRead,
      entry.compressedSize - written,
    );
    final suffix = await CbzDocument._readExact(
      source,
      entry.localHeaderOffset + payloadOffset + written,
      count,
      cancellation: cancellation,
    );
    result.setRange(written, written + count, suffix);
    written += count;
  }
  return result;
}

class _ZipInflateOutput extends ByteConversionSink {
  _ZipInflateOutput(int size) : bytes = Uint8List(size);

  final Uint8List bytes;
  int _written = 0;

  @override
  void add(List<int> chunk) {
    if (chunk.length > bytes.length - _written) {
      throw const ComicDocumentException('ZIP page exceeds its declared size');
    }
    bytes.setRange(_written, _written + chunk.length, chunk);
    _written += chunk.length;
  }

  @override
  void close() {
    if (_written != bytes.length) {
      throw const ComicDocumentException('ZIP page has an invalid size');
    }
  }
}
