import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_editorial_native/comicnotes_editorial_native.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../library/volume_display_name.dart';
import 'batch_chapter_scan.dart';
import 'batch_copy_plan_dialog.dart';
import 'chapter_alignment.dart';
import 'editorial_entry.dart';
import 'editorial_session.dart';

class BatchChapterReviewDialog extends StatefulWidget {
  const BatchChapterReviewDialog({
    super.key,
    required this.catalog,
    required this.ids,
    required this.openDocument,
    required this.native,
    required this.onSaved,
    this.chooseExportDirectory,
  });

  final SqliteLibraryCatalog catalog;
  final List<DocumentId> ids;
  final Future<ComicDocument> Function(DocumentId) openDocument;
  final NativeEditorial native;
  final VoidCallback onSaved;
  final Future<String?> Function()? chooseExportDirectory;

  @override
  State<BatchChapterReviewDialog> createState() => _BatchChapterReviewState();
}

class _ReviewRow {
  _ReviewRow(
    this.title, {
    this.printed,
    this.suggested,
    this.evidence,
    this.source,
    this.original,
  });

  String title;
  final int? printed, suggested;
  final String? evidence, source;
  final EditorialChapter? original;
  int? approved;
  bool ignored = false;
}

typedef _ReviewBase = ({String fingerprint, String revision});

class _ReviewVolume {
  _ReviewVolume(this.entry);
  final LibraryEntry entry;
  DocumentId get id => entry.document.id;
  String get label => [
    volumeDisplayName(entry, includeVolumeTitle: true),
    ?entry.edition,
  ].join(' · ');
  _ReviewBase? base;
  int? toc;
  final rows = <_ReviewRow>[];
  String? error, output, nativeDirectory;
  bool saved = false;
  int get approved =>
      rows.where((r) => r.approved != null && !r.ignored).length;
  int get pending => rows.where((r) => r.approved == null && !r.ignored).length;
  bool get ready => approved > 0 && pending == 0;
  bool get allowsSharedStarts =>
      entry.document.format == DocumentFormat.epub || nativeDirectory != null;
  bool get canConfirmAll {
    final retained = rows.where((row) => !row.ignored).toList();
    final pages = retained.map((row) => row.approved ?? row.suggested).toList();
    return pending > 0 &&
        !pages.contains(null) &&
        (allowsSharedStarts || pages.toSet().length == pages.length);
  }

  String get status => output != null
      ? tr('已导出')
      : saved
      ? tr('已保存')
      : pending > 0
      ? trf('{count} 项待核对', {'count': pending})
      : ready
      ? trf('{count} 项已核对', {'count': approved})
      : base == null
      ? tr('未扫描')
      : tr('无已核对章节');
}

class _BatchChapterReviewState extends State<BatchChapterReviewDialog> {
  late final List<_ReviewVolume> _volumes;
  List<String> _languages = const [];
  String? _language, _operation, _message;
  bool _cbzCopy = false, _pdfCopy = false, _epubCopy = false;
  int _current = 0;
  bool get _busy => _operation != null;
  _ReviewVolume get _volume => _volumes[_current];

  @override
  void initState() {
    super.initState();
    _volumes =
        [
          for (final id in widget.ids.toSet())
            if (widget.catalog.summaryForDocument(id) case final entry?)
              _ReviewVolume(entry),
        ]..sort(
          (a, b) => (a.entry.publication.number ?? 0).compareTo(
            b.entry.publication.number ?? 0,
          ),
        );
    _loadCapabilities();
  }

  Future<void> _loadCapabilities() async {
    try {
      final caps = await widget.native.capabilities();
      if (!mounted) return;
      setState(() {
        _cbzCopy = caps.cbzCopy;
        _pdfCopy = caps.pdfCopy;
        _epubCopy = caps.epubCopy;
        _languages = caps.languages;
        final edition = _volumes.firstOrNull?.entry.edition ?? '';
        final preferred =
            edition.contains('日版') // l10n-ignore
            ? 'ja'
            : edition.contains('台版') || // l10n-ignore
                  edition.contains('港版') // l10n-ignore
            ? 'zh-Hant'
            : 'zh-Hans';
        _language = _languages.contains(preferred)
            ? preferred
            : _languages.contains('zh-Hant')
            ? 'zh-Hant'
            : _languages.firstOrNull;
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _message = trf('暂时无法读取文字识别能力：{error}', {'error': error}),
        );
      }
    }
  }

  Future<T> _withSession<T>(
    _ReviewVolume volume,
    Future<T> Function(EditorialSession session) operation,
  ) async {
    final entry = widget.catalog.browseDocument(volume.id);
    if (entry == null) throw StateError(tr('该卷已从书库移除。'));
    final path = await editorialLocalPath(entry);
    if (path == null) throw StateError(tr('请先下载这一卷到本机。'));
    final document = await widget.openDocument(volume.id);
    try {
      final session = EditorialSession(
        catalog: widget.catalog,
        document: document,
        native: widget.native,
        localPath: path,
      );
      if (!session.canAnchorPages) throw StateError(tr('缺少可核对的实际文件页。'));
      return await operation(session);
    } finally {
      await document.close();
    }
  }

  _ReviewBase _baseOf(EditorialSession session) => (
    fingerprint: session.document.fingerprint,
    revision: session.state.revision,
  );

  void _checkBase(_ReviewVolume volume, EditorialSession session) {
    if (volume.base != _baseOf(session)) {
      throw StateError(tr('这一卷的文件或目录已改变，请重新扫描后核对。'));
    }
  }

  Future<void> _run(
    String label,
    List<_ReviewVolume> volumes,
    Future<void> Function(_ReviewVolume volume) run,
  ) async {
    if (_busy || volumes.isEmpty) return;
    var done = 0;
    var failed = 0;
    setState(() => _message = null);
    try {
      for (final (index, volume) in volumes.indexed) {
        if (!mounted) break;
        setState(() {
          _operation =
              '$label ${index + 1}/${volumes.length} · ${volume.label}';
          volume.error = null;
        });
        try {
          await run(volume);
          done++;
        } catch (error) {
          volume.error = error is StateError
              ? error.message.toString()
              : '$error';
          failed++;
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _operation = null;
          _message = failed == 0
              ? trf('{label}：完成 {done} 卷', {'label': label, 'done': done})
              : trf('{label}：完成 {done} 卷，失败 {failed} 卷（详情见各卷）', {
                  'label': label,
                  'done': done,
                  'failed': failed,
                });
        });
      }
    }
  }

  bool _canScan(_ReviewVolume volume) => const {
    DocumentFormat.cbz,
    DocumentFormat.pdf,
    DocumentFormat.epub,
  }.contains(volume.entry.document.format);

  Future<void> _scan(
    _ReviewVolume volume, {
    int? toc,
    bool preferNative = true,
  }) async {
    await _withSession(volume, (session) async {
      final result = await scanBatchChapterDirectory(
        session,
        ocrLanguage: _language,
        toc: toc,
        tryFileDirectory: preferNative,
      );
      volume.base = _baseOf(session);
      volume.toc = result.toc;
      volume.nativeDirectory = result.nativeDirectory;
      volume.rows
        ..clear()
        ..addAll([
          for (final row in result.rows)
            _ReviewRow(
              row.title,
              printed: row.printed,
              suggested: row.suggested,
              evidence: row.evidence,
              source: row.source,
              original: row.original,
            ),
        ]);
      volume.saved = false;
      volume.output = null;
      if (volume.rows.isEmpty) {
        volume.error = toc == null
            ? tr('前十页未找到可用目录。可选其他目录页，或手动添加。')
            : tr('这页未识别到带印刷页码的章节。可手动添加。');
      }
    });
  }

  Future<void> _scanUnreviewed() => _run(
    tr('识别目录'),
    _volumes
        .where((v) => _canScan(v) && v.base == null && v.rows.isEmpty)
        .toList(),
    _scan,
  );

  Future<void> _chooseToc(_ReviewVolume volume) async {
    if (volume.rows.isNotEmpty && !await _confirmRescan()) return;
    if (!mounted) return;
    await _openPicker(volume, toc: true);
  }

  Future<bool> _confirmRescan() => cnConfirm(
    context,
    title: tr('重新识别这一卷？'),
    message: tr('本轮候选和页码确认会重新生成，已保存到书库或已导出的成品不会改变。'),
    confirm: tr('继续'),
  );

  Future<void> _rescan(_ReviewVolume volume) async {
    if (volume.rows.isNotEmpty && !await _confirmRescan()) return;
    if (mounted) {
      await _run(tr('重新识别目录'), [volume], (v) => _scan(v, preferNative: false));
    }
  }

  Future<void> _openPicker(
    _ReviewVolume volume, {
    _ReviewRow? row,
    bool toc = false,
  }) async {
    if (_busy || (toc && _language == null)) return;
    setState(() => _operation = trf('打开 {label}', {'label': volume.label}));
    ({int index, String title})? choice;
    try {
      await _withSession(volume, (session) async {
        if (!toc && volume.base != null) _checkBase(volume, session);
        if (!mounted) return;
        final document = session.document;
        final index = toc
            ? volume.toc ?? 1
            : row?.approved ??
                  row?.suggested ??
                  (row?.printed == null
                      ? (volume.toc ?? 0) + 1
                      : row!.printed! - 1);
        choice = await showDialog<({int index, String title})>(
          context: context,
          builder: (_) => _ChapterPagePicker(
            document: document,
            initialPage: index.clamp(0, document.pageCount - 1),
            title: row?.title,
            printed: row?.printed,
            toc: toc,
          ),
        );
        if (choice == null || toc) return;
        volume.base ??= _baseOf(session);
        final target = row ?? _ReviewRow(choice!.title);
        target
          ..title = choice!.title
          ..approved = choice!.index
          ..ignored = false;
        if (row == null) volume.rows.add(target);
        volume.saved = false;
        volume.output = null;
        volume.error = null;
      });
    } catch (error) {
      volume.error = error is StateError ? error.message.toString() : '$error';
    } finally {
      if (mounted) setState(() => _operation = null);
    }
    if (mounted && toc && choice != null) {
      await _run(tr('识别所选目录页'), [volume], (v) => _scan(v, toc: choice!.index));
    }
  }

  void _stage(_ReviewVolume volume, EditorialSession session) {
    _checkBase(volume, session);
    final retained = {
      for (final row in volume.rows)
        if (!row.ignored && row.approved != null) row.original?.id,
    };
    EditorialChapter reviewedRow(_ReviewRow row) {
      final original = row.original;
      if (original != null) {
        final page = session.document.pageAt(row.approved!);
        return original.copyWith(
          title: row.title,
          pageIndex: page.index,
          pageId: page.id.value,
          resource: page.sourceName,
          clearParent: !retained.contains(original.parentId),
        );
      }
      return anchoredBatchChapter(
        session.document,
        row.title,
        row.approved!,
        printedPage: row.printed,
        evidence: row.approved == row.suggested ? row.evidence : null,
        source: row.approved == row.suggested ? row.source : null,
      );
    }

    final approved = [
      for (final row in volume.rows)
        if (!row.ignored && row.approved != null) reviewedRow(row),
    ];
    if (!volume.allowsSharedStarts &&
        approved.map((row) => row.pageIndex).toSet().length !=
            approved.length) {
      throw StateError(tr('有多个章节指向同一文件页，请先核对起始页。'));
    }
    final reviewed =
        volume.nativeDirectory != null ||
            volume.entry.document.format == DocumentFormat.epub
        ? approved
        : applyReviewedToc(session.history.current.chapters, approved);
    // Keep the original order for distinct titles that begin on the same page.
    final ordered = reviewed.indexed.toList()
      ..sort((a, b) {
        final pageOrder = a.$2.pageIndex.compareTo(b.$2.pageIndex);
        return pageOrder != 0 ? pageOrder : a.$1.compareTo(b.$1);
      });
    session.replaceChapters(ordered.map((item) => item.$2).toList());
  }

  Future<void> _save() => _run(
    tr('保存到书库'),
    _volumes.where((v) => v.ready && !v.saved).toList(),
    (v) => _withSession(v, (s) async {
      _stage(v, s);
      await s.save();
      v.base = _baseOf(s);
      v.saved = true;
      widget.onSaved();
    }),
  );

  bool _canExport(_ReviewVolume v) => switch (v.entry.document.format) {
    DocumentFormat.cbz => _cbzCopy,
    DocumentFormat.pdf => _pdfCopy,
    DocumentFormat.epub => _epubCopy,
    _ => false,
  };

  List<_ReviewVolume> get _exportable => _volumes
      .where((v) => v.ready && v.output == null && _canExport(v))
      .toList();

  String _exportFormat(Iterable<_ReviewVolume> volumes) {
    final formats = volumes.map((v) => v.entry.document.format).toSet();
    if (formats.length != 1) return tr('文件');
    return formats.single.name.toUpperCase();
  }

  Future<String?> _chooseDirectory(String label) async {
    setState(() => _operation = tr('选择成品文件夹'));
    try {
      return await (widget.chooseExportDirectory?.call() ??
          getDirectoryPath(confirmButtonText: label));
    } catch (error) {
      if (mounted) {
        setState(() => _message = trf('无法选择文件夹：{error}', {'error': error}));
      }
      return null;
    } finally {
      if (mounted) setState(() => _operation = null);
    }
  }

  Future<void> _plan() async {
    final directory = await _chooseDirectory(tr('选择计划与成品文件夹'));
    if (directory == null || !mounted) return;
    final selected = {for (final v in _volumes.where(_canExport)) v.id: v};
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BatchCopyPlanDialog(
        directory: directory,
        labels: {for (final v in selected.values) v.id: v.label},
        preview: (id, action) {
          final volume = selected[id]!;
          if (!volume.ready && volume.rows.isNotEmpty) {
            throw StateError(tr('请先核对这一卷的目录。'));
          }
          return _withSession(volume, (session) async {
            if (volume.ready && !volume.saved) _stage(volume, session);
            await action(session);
          });
        },
        execute: (id, action) => _withSession(selected[id]!, action),
        onExported: (id, name) {
          if (mounted) setState(() => selected[id]!.output = name);
        },
      ),
    );
  }

  Future<void> _export() async {
    final targets = _exportable;
    final label = trf('导出 {format} 与侧车', {'format': _exportFormat(targets)});
    final directory = await _chooseDirectory(label);
    if (directory == null || !mounted) return;
    await _run(
      label,
      targets,
      (v) => _withSession(v, (s) async {
        _stage(v, s);
        v.output = await s.publishCopyPair(directory);
      }),
    );
  }

  void _confirmSuggestions(_ReviewVolume volume) {
    for (final row in volume.rows) {
      if (!row.ignored && row.approved == null) row.approved = row.suggested;
    }
    volume.saved = false;
    volume.output = null;
  }

  void _confirmAllAligned() => setState(() {
    final aligned = _volumes.where((volume) => volume.canConfirmAll).toList();
    for (final volume in aligned) {
      _confirmSuggestions(volume);
    }
    _message = trf('已确认 {count} 卷的全部对齐项', {'count': aligned.length});
  });

  @override
  Widget build(BuildContext context) {
    if (_volumes.isEmpty) {
      return CNDialog(
        title: Text(tr('批量审核目录')),
        content: Text(tr('所选卷册已不可用。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr('关闭')),
          ),
        ],
      );
    }
    final volume = _volume;
    final style = Theme.of(context).textTheme.bodySmall;
    final savable = _volumes.where((v) => v.ready && !v.saved).length;
    final exportable = _exportable;
    return PopScope(
      canPop: !_busy,
      child: CNDialog(
        title: Text(tr('批量审核目录')),
        maxWidth: 780,
        scrollable: false,
        content: SizedBox(
          width: 720,
          height: 485,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                children: [
                  if (_languages.isNotEmpty)
                    CNDropdownButton<String>(
                      value: _language,
                      hint: Text(tr('目录识别语言')),
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _language = value),
                      items: [
                        for (final lang in _languages)
                          DropdownMenuItem(
                            value: lang,
                            child: Text(switch (lang) {
                              'zh-Hant' => tr('繁体中文'),
                              'zh-Hans' => tr('简体中文'),
                              'ja' => tr('日语'),
                              _ => lang,
                            }),
                          ),
                      ],
                    ),
                  OutlinedButton.icon(
                    onPressed:
                        _busy ||
                            !_volumes.any(
                              (v) =>
                                  _canScan(v) &&
                                  v.base == null &&
                                  v.rows.isEmpty,
                            )
                        ? null
                        : _scanUnreviewed,
                    icon: const Icon(CupertinoIcons.search, size: 16),
                    label: Text(tr('扫描未审核卷')),
                  ),
                  TextButton(
                    onPressed: !_busy && _volumes.any((v) => v.canConfirmAll)
                        ? _confirmAllAligned
                        : null,
                    child: Text(tr('确认全部已对齐卷')),
                  ),
                ],
              ),
              if (_operation != null) ...[
                const LinearProgressIndicator(),
                Text(
                  _operation!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ] else if (_message != null)
                Text(_message!, style: style),
              CNDropdownButton<int>(
                key: const ValueKey('chapter-review-volume'),
                value: _current,
                isExpanded: true,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _current = value!),
                items: [
                  for (final (index, v) in _volumes.indexed)
                    DropdownMenuItem(
                      value: index,
                      child: Text('${v.label} · ${v.status}'),
                    ),
                ],
              ),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (volume.nativeDirectory case final label?)
                    Text(label, style: style),
                  if (volume.toc case final toc?)
                    Text(
                      trf('目录：文件第 {page} 页', {'page': toc + 1}),
                      style: style,
                    ),
                  TextButton(
                    onPressed: _busy || _language == null
                        ? null
                        : () => _chooseToc(volume),
                    child: Text(tr('选择目录页…')),
                  ),
                  if (volume.base != null || volume.error != null)
                    TextButton(
                      onPressed: _busy || _language == null
                          ? null
                          : () => _rescan(volume),
                      child: Text(tr('重扫本卷')),
                    ),
                  TextButton(
                    onPressed: _busy ? null : () => _openPicker(volume),
                    child: Text(tr('手动添加章节…')),
                  ),
                  TextButton(
                    onPressed:
                        _busy ||
                            !volume.rows.any(
                              (r) =>
                                  !r.ignored &&
                                  r.approved == null &&
                                  r.suggested != null,
                            )
                        ? null
                        : () => setState(() => _confirmSuggestions(volume)),
                    child: Text(tr('确认本卷可对齐项')),
                  ),
                ],
              ),
              if (volume.error case final error?)
                Text(
                  error,
                  style: style?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              const Divider(height: 8),
              Expanded(
                child: volume.rows.isEmpty
                    ? Center(child: Text(tr('扫描目录后，在这里核对章节和实际文件页。')))
                    : ListView.builder(
                        key: ValueKey(volume.id),
                        itemCount: volume.rows.length,
                        itemBuilder: (context, index) => _row(volume, index),
                      ),
              ),
              Text(tr('只有该卷的所有保留章节均已确认，才能保存或导出。'), style: style),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : _close, child: Text(tr('关闭'))),
          if (_volumes.any(_canExport))
            TextButton(
              onPressed: _busy ? null : _plan,
              child: Text(tr('整理计划…')),
            ),
          TextButton(
            onPressed: _busy || savable == 0 ? null : _save,
            child: Text(trf('保存已核对的 {count} 卷', {'count': savable})),
          ),
          FilledButton(
            onPressed: _busy || exportable.isEmpty ? null : _export,
            child: Text(
              trf('导出 {count} 卷 {format} 与侧车', {
                'count': exportable.length,
                'format': _exportFormat(exportable),
              }),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _close() async {
    if (_volumes.any((v) => v.approved > 0 && !v.saved && v.output == null)) {
      final confirmed = await cnConfirm(
        context,
        title: tr('关闭本次审核？'),
        message: tr('尚未保存或导出的核对结果会丢失。'),
        confirm: tr('关闭审核'),
      );
      if (!confirmed || !mounted) return;
    }
    if (mounted) Navigator.pop(context);
  }

  Widget _row(_ReviewVolume volume, int index) {
    final row = volume.rows[index];
    final label = [
      if (row.printed case final printed?)
        trf('印刷第 {page} 页', {'page': printed}),
      if (row.ignored)
        tr('已排除')
      else if (row.approved case final page?)
        trf('已确认文件第 {page} 页', {'page': page + 1})
      else if (row.suggested case final page?)
        trf('建议文件第 {page} 页 · {evidence}', {
          'page': page + 1,
          'evidence': row.evidence ?? '',
        })
      else
        tr('起始页待核对'),
    ].join(' · ');
    return ListTile(
      key: ValueKey('chapter-review-row-$index'),
      dense: true,
      title: Text(
        row.original?.copyWith(title: row.title).displayTitle ?? row.title,
      ),
      contentPadding: EdgeInsetsDirectional.only(
        start: row.original?.parentId == null ? 16 : 34,
        end: 16,
      ),
      subtitle: Text(label),
      onTap: _busy || row.ignored ? null : () => _openPicker(volume, row: row),
      trailing: IconButton(
        tooltip: row.ignored ? tr('恢复候选') : tr('排除这项候选'),
        onPressed: _busy
            ? null
            : () => setState(() {
                row.ignored = !row.ignored;
                volume.saved = false;
                volume.output = null;
              }),
        icon: Icon(
          row.ignored
              ? CupertinoIcons.arrow_uturn_left
              : CupertinoIcons.minus_circle,
          size: 17,
        ),
      ),
    );
  }
}

class _ChapterPagePicker extends StatefulWidget {
  const _ChapterPagePicker({
    required this.document,
    required this.initialPage,
    required this.title,
    required this.printed,
    required this.toc,
  });
  final ComicDocument document;
  final int initialPage;
  final String? title;
  final int? printed;
  final bool toc;

  @override
  State<_ChapterPagePicker> createState() => _ChapterPagePickerState();
}

class _ChapterPagePickerState extends State<_ChapterPagePicker> {
  late int _index = widget.initialPage;
  late final _page = TextEditingController(text: '${_index + 1}');
  late final _title = TextEditingController(text: widget.title);
  late Future<Uint8List> _image;
  bool _viewed = false;

  @override
  void initState() {
    super.initState();
    _image = _read(_index);
  }

  Future<Uint8List> _read(int index) async {
    final bytes = await widget.document.readPage(index);
    if (mounted && _index == index) setState(() => _viewed = true);
    return bytes;
  }

  int? get _typedIndex {
    final value = int.tryParse(_page.text.trim());
    if (value == null || value < 1 || value > widget.document.pageCount) {
      return null;
    }
    return value - 1;
  }

  void _view(int index) => setState(() {
    if (index != _index) {
      _index = index;
      _viewed = false;
      _image = _read(index);
    }
    _page.text = '${index + 1}';
  });

  @override
  void dispose() {
    _page.dispose();
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CNDialog(
    title: Text(widget.toc ? tr('选择目录所在的文件页') : tr('核对章节起始页')),
    maxWidth: 620,
    scrollable: false,
    content: SizedBox(
      height: 510,
      child: Column(
        children: [
          if (!widget.toc)
            TextField(
              key: const ValueKey('chapter-review-title'),
              controller: _title,
              maxLength: 240,
              decoration: InputDecoration(
                labelText: tr('章节名'),
                counterText: '',
              ),
              onChanged: (_) => setState(() {}),
            ),
          if (widget.printed case final printed?)
            Text(trf('印刷第 {page} 页。请以画面中的实际话首为准。', {'page': printed})),
          Expanded(
            child: FutureBuilder<Uint8List>(
              future: _image,
              builder: (context, state) {
                if (state.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (!state.hasData) {
                  return Center(child: Text(tr('无法预览这一页。')));
                }
                return InteractiveViewer(
                  key: ValueKey(_index),
                  child: Center(
                    child: Image.memory(
                      state.data!,
                      fit: BoxFit.contain,
                      cacheHeight: 1800,
                    ),
                  ),
                );
              },
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: tr('上一文件页'),
                onPressed: _index == 0 ? null : () => _view(_index - 1),
                icon: const Icon(CupertinoIcons.chevron_left),
              ),
              SizedBox(
                width: 88,
                child: TextField(
                  key: const ValueKey('chapter-review-page'),
                  controller: _page,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('文件页')),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) {
                    if (_typedIndex case final index?) _view(index);
                  },
                ),
              ),
              IconButton(
                tooltip: tr('下一文件页'),
                onPressed: _index + 1 >= widget.document.pageCount
                    ? null
                    : () => _view(_index + 1),
                icon: const Icon(CupertinoIcons.chevron_right),
              ),
              TextButton(
                onPressed: _typedIndex == null || _typedIndex == _index
                    ? null
                    : () => _view(_typedIndex!),
                child: Text(tr('预览')),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('取消')),
      ),
      FilledButton(
        onPressed:
            !_viewed ||
                _typedIndex != _index ||
                (!widget.toc && _title.text.trim().isEmpty)
            ? null
            : () => Navigator.pop(context, (
                index: _index,
                title: _title.text.trim(),
              )),
        child: Text(widget.toc ? tr('识别这一页') : tr('确认起始页')),
      ),
    ],
  );
}
