import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

import 'bounded_companion_source.dart';
import 'companion_codec.dart';
import 'companion_identity.dart';
import 'companion_storage.dart';

/// Inspection has no publication, database, UI or full-download responsibility.
/// The byte guard is below the archive parser and is shared by index and pages.
final class CompanionFileProbe {
  const CompanionFileProbe({required this.factory, required this.storage});

  static const maximumPageBytes = 16 * 1024 * 1024;
  final DocumentFactory factory;
  final CompanionStorage storage;

  Future<CompanionProbeResult> inspect({
    required SourceRegistry registry,
    required CompanionTarget target,
    required Document document,
    required List<DocumentPage> pages,
    required CancellationToken cancellation,
    void Function(String)? onProgress,
  }) async {
    if (document.isReflowableEpub) {
      throw StateError(tr('文字 EPUB 使用文字位置；外挂资料的前两页核验暂仅支持图片漫画。'));
    }
    if (!const {
      DocumentFormat.cbz,
      DocumentFormat.epub,
    }.contains(document.format)) {
      throw StateError(tr('此格式暂不支持有界前两页核验；已停止，不会读取整本。'));
    }
    if (!target.source.capabilities.randomAccess) {
      throw StateError(tr('此来源不支持局部读取，未启动下载。'));
    }
    final binding = SourceBinding(registry, target.source);
    binding.check(cancellation);
    final location = await storage.locate(target, cancellation);
    binding.check(cancellation);
    final size = location.bookStat.size;
    if (size == null || size <= 0) throw StateError(tr('无法确定文件大小，未读取漫画。'));
    final raw = await target.source.openRandomAccess(
      target.locator,
      cancellation: cancellation,
    );
    final budget = CompanionProbeBudget(size);
    final input = BoundedCompanionSource(raw, budget, cancellation);
    ComicDocument? opened;
    try {
      if (raw is CachedRandomAccessDataSource) {
        throw StateError(tr('核验不能使用会额外预取的来源，未读取漫画。'));
      }
      if (raw is VersionedRandomAccessDataSource) await raw.contentRevision();
      binding.check(cancellation);
      if (await raw.length() != size) throw StateError(tr('漫画大小已变化，请重新核对。'));
      onProgress?.call(tr('正在读取目录索引；不会下载整本…'));
      opened = await factory.open(
        document: document,
        source: input,
        pageMap: pages,
      );
      binding.check(cancellation);
      final mapDigest = companionDigest(companionPageMap(opened.documentPages));
      if (opened.fingerprint != document.fingerprint ||
          opened.pageCount != document.pageCount ||
          mapDigest != companionDigest(companionPageMap(pages))) {
        throw StateError(tr('页面索引与已有漫画不一致，未关联。'));
      }
      final pageDigests = <String>[];
      final count = opened.pageCount < 2 ? opened.pageCount : 2;
      for (var index = 0; index < count; index++) {
        binding.check(cancellation);
        if (opened.pageAt(index).size > maximumPageBytes) {
          throw StateError(tr('抽样页面过大，已停止；不会扩大读取范围。'));
        }
        onProgress?.call(
          trf('正在核对前两页 · {current}/{total}', {
            'current': index + 1,
            'total': count,
          }),
        );
        final bytes = await opened.readPage(index);
        binding.check(cancellation);
        if (bytes.length > maximumPageBytes) {
          throw StateError(tr('抽样页面超过解码上限。'));
        }
        pageDigests.add(sha256.convert(bytes).toString());
      }
      final after = await storage.locate(target, cancellation);
      binding.check(cancellation);
      if (after.stamp != location.stamp || after.path != location.path) {
        throw StateError(tr('漫画的大小、修订或修改时间在核验期间变化。'));
      }
      return CompanionProbeResult(
        location,
        CompanionIdentity(
          format: document.format.name,
          fingerprint: opened.fingerprint,
          pageCount: opened.pageCount,
          pageMapDigest: mapDigest,
          fileSize: size,
          firstPageDigests: pageDigests,
        ),
        reservedBytes: budget.reservedBytes,
        requests: budget.requests,
      );
    } catch (_) {
      if (budget.exhausted) throw const CompanionProbeLimitException();
      rethrow;
    } finally {
      try {
        await opened?.close();
      } finally {
        await input.close();
      }
    }
  }
}

final class CompanionProbeResult {
  const CompanionProbeResult(
    this.location,
    this.identity, {
    required this.reservedBytes,
    required this.requests,
  });
  final CompanionLocation location;
  final CompanionIdentity identity;
  final int reservedBytes, requests;
}
