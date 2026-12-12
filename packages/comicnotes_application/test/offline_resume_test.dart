import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_application/src/offline_resume.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

void main() {
  const stage = 'staging/00000000-0000-4000-8000-000000000001.part';
  const blockSize = 64 * 1024;
  final now = DateTime.utc(2026, 1, 1);
  final bytes = Uint8List.fromList(
    List.generate(blockSize * 2 + 13, (i) => i % 251),
  );
  final checkpoint = OfflineResumeCheckpoint(
    binding: OfflineResumeCheckpoint.digest('source'),
    representation: OfflineResumeCheckpoint.digest('version'),
    size: bytes.length,
    blockSize: blockSize,
    written: 0,
    chain: OfflineResumeCheckpoint.initialChain,
    updatedAt: now,
  );

  test(
    'chunked checkpoint hashing matches v1 including the final short block',
    () async {
      var saved = checkpoint;
      var chain = checkpoint.chain;
      for (var start = 0; start < bytes.length; start += blockSize) {
        final block = Uint8List.sublistView(
          bytes,
          start,
          (start + blockSize).clamp(0, bytes.length),
        );
        chain = sha256.convert([...utf8.encode(chain), ...block]).toString();
        saved = saved.append(block, now);
        expect(saved.chain, chain);
        expect(OfflineResumeCheckpoint.decode(saved.encode()).chain, chain);
      }

      final root = await Directory.systemTemp.createTemp('resume-checkpoint-');
      addTearDown(() => root.delete(recursive: true));
      final files = OfflineFiles(await root.resolveSymbolicLinks());
      final writer = await files.create(stage);
      try {
        await writer.write(bytes);
        await writer.flush();
      } finally {
        await writer.close();
      }
      final token = CancellationController();
      final lengths = <int>[];
      Future<bool> verify() => saved.verifyPrefix(
        files,
        stage,
        cancellation: token.token,
        onBytes: (chunk) => lengths.add(chunk.length),
      );
      expect(await verify(), isTrue);
      expect(lengths, [blockSize, blockSize, 13]);
      final file = File(await files.path(stage));
      await file.writeAsBytes(Uint8List.fromList(bytes)..[blockSize] ^= 1);
      expect(await verify(), isFalse);
      await file.writeAsBytes(
        Uint8List.sublistView(bytes, 0, bytes.length - 1),
      );
      await expectLater(verify(), throwsFormatException);
    },
  );
}
