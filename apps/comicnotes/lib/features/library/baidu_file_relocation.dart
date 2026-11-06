import 'dart:async';
import 'dart:math' as math;

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../settings/remote_folder_picker.dart';
import '../sources/source_errors.dart';
import '../sources/sources_controller.dart';

bool canRelocateMissingBaidu(
  LibraryEntry entry,
  LibraryCatalog catalog,
  SourcesController? sources,
) {
  final replica = entry.replica;
  if (catalog is! SqliteLibraryCatalog ||
      sources == null ||
      replica == null ||
      replica.kind != DocumentReplicaKind.remote ||
      !sources.registry.contains(replica.sourceId)) {
    return false;
  }
  final source = sources.registry.require(replica.sourceId);
  return (source is SessionStorageSource ? source.inner : source)
      is BaiduNetdiskStorageSource;
}

/// Returns null if this failure is unrelated to a missing Baidu file.
Future<bool?> offerBaiduFileRelocation(
  BuildContext context, {
  required LibraryEntry entry,
  required SqliteLibraryCatalog catalog,
  required SourcesController sources,
  required Object error,
  required bool Function() isCurrent,
}) async {
  if (error is! SourceException ||
      error.kind != SourceErrorKind.notFound ||
      !canRelocateMissingBaidu(entry, catalog, sources)) {
    return null;
  }
  final previous = entry.replica!;
  final binding = SourceBinding(
    sources.registry,
    sources.registry.require(previous.sourceId),
  );
  // A missing local copy or an error from another replica must not offer
  // to change a Baidu location that still points to an existing file.
  if (previous.availability != DocumentAvailability.missing) {
    try {
      await binding.source.stat(previous.locator);
      return null;
    } on SourceException catch (error) {
      if (error.kind != SourceErrorKind.notFound) return null;
    }
  }
  if (!context.mounted || !isCurrent()) return false;
  final document = entry.document;
  if (!_canVerify(document)) {
    await showDialog<void>(
      context: context,
      builder: (context) => CNDialog(
        title: const Text('找不到百度网盘原文件'),
        content: const Text('这条书库记录缺少可核对的原文件版本，暂时无法恢复阅读。原有阅读记录和笔记仍保留。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('完成'),
          ),
        ],
      ),
    );
    return false;
  }
  final choose = await showDialog<bool>(
    context: context,
    builder: (context) => CNDialog(
      title: const Text('找不到百度网盘原文件'),
      content: const Text('如果漫画移到了别处，请选择它现在所在的文件夹。核对原文件后即可继续阅读。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('选择新文件夹…'),
        ),
      ],
    ),
  );
  if (choose != true || !context.mounted || !isCurrent()) return false;

  final folder = await chooseRemoteFolder(
    context,
    sources: sources,
    title: '选择漫画所在文件夹',
    provider: '百度网盘',
    accepts: (sourceId) => sourceId == previous.sourceId,
  );
  if (folder == null || !context.mounted || !isCurrent()) return false;
  if (!identical(folder.binding.source, binding.source)) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('百度网盘连接已更新，请重试。')));
    return false;
  }
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => _BaiduRelocationDialog(
          folder: folder,
          document: document,
          onSelect: (file, cancellation) => relocateBaiduFile(
            catalog: catalog,
            inspector: sources.importer.inspector,
            binding: folder.binding,
            original: entry,
            file: file,
            cancellation: cancellation,
            isCurrent: isCurrent,
          ),
        ),
      ) ??
      false;
}

bool _canVerify(Document document) => canSyncReadingProgress((
  format: document.format.name,
  fingerprint: document.fingerprint ?? '',
  pageCount: document.pageCount,
));

/// Compare the actual candidate to the original before moving its replica.
Future<bool> relocateBaiduFile({
  required SqliteLibraryCatalog catalog,
  required DocumentInspector inspector,
  required SourceBinding binding,
  required LibraryEntry original,
  required SourceEntry file,
  required CancellationToken cancellation,
  required bool Function() isCurrent,
}) async {
  final document = original.document;
  final previous = original.replica;
  if (!isCurrent() ||
      !_canVerify(document) ||
      previous == null ||
      previous.kind != DocumentReplicaKind.remote ||
      previous.sourceId != binding.source.id ||
      file.kind != SourceEntryKind.file ||
      remoteDocumentFormat(file.name) != document.format) {
    return false;
  }
  binding.check(cancellation);
  final before = await binding.source.stat(
    file.locator,
    cancellation: cancellation,
  );
  binding.check(cancellation);
  if (before.kind != SourceEntryKind.file ||
      (file.size != null && before.size != file.size) ||
      (file.revision != null && before.revision != file.revision)) {
    return false;
  }
  final source = await binding.source.openRandomAccess(
    file.locator,
    cancellation: cancellation,
  );
  final bool matches;
  if (document.format == DocumentFormat.pdf) {
    try {
      // The PDF reader can reuse its cache given a known hash. Hash the
      // selected source directly so a cached copy cannot validate another file.
      final digest = await sha256.bind(_fileChunks(source, cancellation)).first;
      matches = document.fingerprint == 'pdf-sha256:$digest';
    } finally {
      await source.close();
    }
  } else {
    final candidate = await inspector.inspect(
      id: document.id,
      format: document.format,
      source: CachedRandomAccessDataSource(source),
    );
    try {
      matches =
          candidate.fingerprint == document.fingerprint &&
          candidate.pageCount == document.pageCount;
    } finally {
      await candidate.close();
    }
  }
  if (!matches) return false;
  binding.check(cancellation);
  final after = await binding.source.stat(
    file.locator,
    cancellation: cancellation,
  );
  binding.check(cancellation);
  return isCurrent() &&
      after.kind == SourceEntryKind.file &&
      before.revision == after.revision &&
      before.size == after.size &&
      catalog.relocateBaiduReplica(
        previous: previous,
        verified: document,
        location: file.locator,
        size: after.size,
        revision: after.revision,
      );
}

Stream<List<int>> _fileChunks(
  RandomAccessDataSource source,
  CancellationToken cancellation,
) async* {
  final size = await source.length();
  for (var offset = 0; offset < size;) {
    cancellation.throwIfCancelled();
    final length = math.min(512 * 1024, size - offset);
    final bytes = await source.readExact(
      offset,
      length,
      cancellation: cancellation,
    );
    yield bytes;
    offset += bytes.length;
  }
}

class _BaiduRelocationDialog extends StatefulWidget {
  const _BaiduRelocationDialog({
    required this.folder,
    required this.document,
    required this.onSelect,
  });

  final RemoteFolder folder;
  final Document document;
  final Future<bool> Function(SourceEntry, CancellationToken) onSelect;

  @override
  State<_BaiduRelocationDialog> createState() => _BaiduRelocationDialogState();
}

class _BaiduRelocationDialogState extends State<_BaiduRelocationDialog> {
  final _lifetime = CancellationController();
  List<SourceEntry>? _files;
  String? _error;
  bool _verifying = false;

  @override
  void initState() {
    super.initState();
    unawaited(_list());
  }

  Future<void> _list() async {
    try {
      final files = await const BrowseDirectory().execute(
        widget.folder.binding,
        widget.folder.folder.locator,
        cancellation: _lifetime.token,
      );
      if (!mounted) return;
      final compatible = [
        for (final file in files)
          if (file.kind == SourceEntryKind.file &&
              remoteDocumentFormat(file.name) == widget.document.format)
            file,
      ];
      setState(() => _files = compatible);
      final originalName = widget.document.title;
      final sameName = compatible.where(
        (file) => p.basenameWithoutExtension(file.name) == originalName,
      );
      if (sameName.singleOrNull case final file?) unawaited(_select(file));
    } catch (error) {
      if (!mounted || _lifetime.token.isCancelled) return;
      setState(() {
        _files = const [];
        _error = sourceMessage(error);
      });
    }
  }

  Future<void> _select(SourceEntry file) async {
    if (_verifying) return;
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final verified = await widget.onSelect(file, _lifetime.token);
      if (!mounted || _lifetime.token.isCancelled) return;
      if (verified) {
        Navigator.pop(context, true);
        return;
      }
      setState(() => _error = '无法确认所选文件与原作一致，原来的书库记录已保留。');
    } catch (error) {
      if (!mounted || _lifetime.token.isCancelled) return;
      setState(() => _error = sourceMessage(error));
    } finally {
      if (mounted && !_lifetime.token.isCancelled) {
        setState(() => _verifying = false);
      }
    }
  }

  @override
  void dispose() {
    _lifetime.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _lifetime.cancel();
    },
    child: CNDialog(
      title: const Text('选择原漫画文件'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.folder.displayPath),
            const SizedBox(height: 8),
            if (_files == null || _verifying) ...[
              const LinearProgressIndicator(),
              Text(_verifying ? '正在核对原文件…' : '正在读取文件夹…'),
            ],
            if (_error case final error?) Text(error),
            if (_files?.isEmpty == true && _error == null)
              const Text('此文件夹没有相同格式的漫画。'),
            if (_files?.isNotEmpty == true)
              SizedBox(
                height: math.min(_files!.length * 48.0, 240),
                child: ListView.builder(
                  primary: false,
                  itemCount: _files!.length,
                  itemExtent: 48,
                  itemBuilder: (context, index) {
                    final file = _files![index];
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.description_outlined),
                      title: Text(
                        file.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      enabled: !_verifying,
                      onTap: () => _select(file),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            _lifetime.cancel();
            Navigator.pop(context);
          },
          child: const Text('取消'),
        ),
      ],
    ),
  );
}
