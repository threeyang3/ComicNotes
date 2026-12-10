import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart';

import 'note_export_service.dart';
import 'note_source_link.dart';
import 'note_sources.dart';

class EagleApiException implements Exception {
  const EagleApiException(this.message);
  final String message;
  @override
  String toString() => message;
}

class EagleFolder {
  const EagleFolder({required this.id, required this.name, required this.path});
  final String id, name, path;
}

class EagleConnection {
  const EagleConnection({
    required this.libraryName,
    required this.folders,
    this.libraryPath,
    this.usesModernApi = false,
  });
  final String libraryName;
  final String? libraryPath;
  final List<EagleFolder> folders;
  final bool usesModernApi;

  String get _identity =>
      libraryPath ??
      (folders.map((folder) => folder.id).toList()..sort()).join('\n');
}

/// Uses Eagle's built-in local Web API, not the optional MCP plugin server.
/// No application launch, library switching, or direct library-file writes.
class EagleClient {
  EagleClient({
    Uri? baseUri,
    HttpClient? httpClient,
    this.timeout = const Duration(seconds: 20),
  }) : baseUri = baseUri ?? Uri.parse('http://127.0.0.1:41595'),
       _http = httpClient ?? HttpClient() {
    if (this.baseUri.scheme != 'http' ||
        !const ['127.0.0.1', 'localhost', '::1'].contains(this.baseUri.host) ||
        this.baseUri.userInfo.isNotEmpty) {
      throw ArgumentError('Eagle API must use a local HTTP address');
    }
    _http.findProxy = (_) => 'DIRECT';
    _http.connectionTimeout = timeout;
  }

  final Uri baseUri;
  final Duration timeout;
  final HttpClient _http;

  Future<Map<String, dynamic>> _request(
    String path, {
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    try {
      return await (() async {
        final uri = baseUri.replace(path: path, queryParameters: query);
        final request = await _http.openUrl(body == null ? 'GET' : 'POST', uri);
        request.followRedirects = false;
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        final text = await utf8.decoder.bind(response).join();
        if (response.statusCode != HttpStatus.ok) {
          throw EagleApiException(tr('Eagle 接口暂不可用，请确认 Eagle 已打开资料库并更新到可用版本。'));
        }
        final value = jsonDecode(text);
        if (value is! Map || value['status'] != 'success') {
          throw EagleApiException(tr('Eagle 未确认导入成功，请在 Eagle 中检查后重试。'));
        }
        return Map<String, dynamic>.from(value);
      })().timeout(timeout);
    } on SocketException {
      throw EagleApiException(tr('无法连接 Eagle。请先打开 Eagle 和目标资料库，然后重试。'));
    } on TimeoutException {
      throw EagleApiException(tr('Eagle 响应超时。请检查已导入的项目后重试，已有条目会跳过。'));
    } on FormatException {
      throw EagleApiException(tr('Eagle 返回了无法识别的结果，请更新 Eagle 后重试。'));
    }
  }

  Future<EagleConnection> connect() async {
    await _request('/api/application/info');
    return _currentLibrary();
  }

  Future<EagleConnection> _currentLibrary({bool requirePath = false}) async {
    Map<String, dynamic>? modern;
    try {
      final response = await _request('/api/v2/library/info');
      if (response['data'] case final Map data when data['path'] is String) {
        modern = Map<String, dynamic>.from(data);
      }
    } on EagleApiException {
      if (requirePath) rethrow;
      // V1 remains supported by older Eagle releases.
    }
    final response = modern == null
        ? await _request('/api/library/info')
        : null;
    final data = modern ?? Map<String, dynamic>.from(response!['data'] as Map);
    final folders = <EagleFolder>[];
    void visit(List<Object?> values, String parent) {
      for (final value in values) {
        if (value is! Map ||
            value['id'] is! String ||
            value['name'] is! String) {
          continue;
        }
        final name = value['name'] as String;
        final path = parent.isEmpty ? name : '$parent / $name';
        folders.add(
          EagleFolder(id: value['id'] as String, name: name, path: path),
        );
        visit((value['children'] as List?)?.cast<Object?>() ?? const [], path);
      }
    }

    visit((data['folders'] as List?)?.cast<Object?>() ?? const [], '');
    return EagleConnection(
      libraryName: data['name'] as String? ?? tr('当前 Eagle 资料库'),
      libraryPath: data['path'] as String?,
      folders: List.unmodifiable(folders),
      usesModernApi: modern != null,
    );
  }

  Future<void> _assertTarget(EagleConnection target, String? folderId) async {
    final current = await _currentLibrary(
      requirePath: target.libraryPath != null,
    );
    if (current._identity != target._identity) {
      throw EagleApiException(tr('Eagle 当前资料库已变化，已停止导入。请重新选择目标。'));
    }
    if (folderId != null &&
        !current.folders.any((folder) => folder.id == folderId)) {
      throw EagleApiException(tr('目标文件夹已不可用，请重新选择 Eagle 文件夹。'));
    }
  }

  Future<List<Map<String, dynamic>>> _items(
    EagleConnection target,
    int page, {
    String? keyword,
    String? annotation,
    String? id,
  }) async {
    final modern = target.usesModernApi;
    final response = await _request(
      modern ? '/api/v2/item/get' : '/api/item/list',
      query: {
        'ext': 'png',
        'limit': '200',
        // V1's offset is a page index; V2 uses a record offset.
        'offset': '${modern ? page * 200 : page}',
        if (!modern) 'orderBy': 'CREATEDATE',
        if (keyword != null && keyword.isNotEmpty) 'keyword': keyword,
        if (modern && annotation != null) 'annotation': annotation,
        if (modern && id != null) 'id': id,
      },
    );
    final data = modern && response['data'] is Map
        ? (response['data'] as Map)['data']
        : response['data'];
    if (data is! List) {
      throw EagleApiException(tr('无法读取 Eagle 已有条目，未开始导入。'));
    }
    return data
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList();
  }

  Future<String?> _add(
    EagleConnection target, {
    required Uint8List png,
    required String name,
    required List<String> tags,
    required String annotation,
    required String website,
    String? folderId,
  }) async {
    final dataUri = 'data:image/png;base64,${base64Encode(png)}';
    if (target.usesModernApi) {
      final response = await _request(
        '/api/v2/item/add',
        body: {
          'base64': dataUri,
          'name': name,
          'tags': tags,
          'annotation': annotation,
          'website': website,
          if (folderId != null) 'folders': [folderId],
        },
      );
      final data = response['data'];
      if (data is! Map ||
          data['id'] is! String ||
          (data['id'] as String).isEmpty) {
        throw EagleApiException(tr('Eagle 已受理，但未返回可验证的条目标识。请检查 Eagle 后重试。'));
      }
      return data['id'] as String;
    }
    await _request(
      '/api/item/addFromURL',
      body: {
        'url': dataUri,
        'name': name,
        'tags': tags,
        'annotation': annotation,
        'website': website,
        'folderId': ?folderId,
      },
    );
    return null;
  }

  void close() => _http.close(force: true);
}

class EagleExportFailure {
  const EagleExportFailure(this.annotationId, this.message);
  final String annotationId, message;
}

class EagleExportResult {
  const EagleExportResult({
    required this.imported,
    required this.alreadyPresent,
    required this.skippedBookmarks,
    required this.remaining,
    required this.failures,
    required this.cancelled,
  });
  final int imported, alreadyPresent, skippedBookmarks, remaining;
  final List<EagleExportFailure> failures;
  final bool cancelled;
  bool get complete => !cancelled && remaining == 0 && failures.isEmpty;
}

/// Explicit one-way import. Existing Eagle items are skipped, so external
/// annotations and tags are never silently overwritten by another export.
class EagleExportService {
  EagleExportService({
    required this.resolveImage,
    EagleClient? client,
    this.confirmationTimeout = const Duration(seconds: 20),
    this.confirmationInterval = const Duration(milliseconds: 250),
  }) : client = client ?? EagleClient();
  final ResolveAnnotationImage resolveImage;
  final EagleClient client;
  final Duration confirmationTimeout, confirmationInterval;
  static final _activeLibraries = <(int, String)>{};

  Future<EagleConnection> connect() => client.connect();
  void close() => client.close();

  static String _key(Annotation note) =>
      _identity(note.documentId.value, note.id.value);

  static String _identity(String documentId, String noteId) =>
      sha256.convert(utf8.encode(jsonEncode([documentId, noteId]))).toString();

  static final _marker = RegExp(
    r'^\[manjian-note:([a-f0-9]{64})\]$',
    multiLine: true,
  );

  Future<EagleExportResult> export({
    required List<Annotation> annotations,
    required EagleConnection target,
    String? folderId,
    Map<String, String> sourceTitles = const {},
    bool Function()? isCancelled,
    void Function(int completed, int total)? onProgress,
  }) async {
    final destination = (client.baseUri.port, target._identity);
    if (!_activeLibraries.add(destination)) {
      throw EagleApiException(tr('此 Eagle 资料库正在导入，请等待当前导入结束。'));
    }
    try {
      return await _export(
        annotations: annotations,
        target: target,
        folderId: folderId,
        sourceTitles: sourceTitles,
        isCancelled: isCancelled,
        onProgress: onProgress,
      );
    } finally {
      _activeLibraries.remove(destination);
    }
  }

  Future<EagleExportResult> _export({
    required List<Annotation> annotations,
    required EagleConnection target,
    required String? folderId,
    required Map<String, String> sourceTitles,
    required bool Function()? isCancelled,
    required void Function(int completed, int total)? onProgress,
  }) async {
    final notes = List<Annotation>.unmodifiable(annotations);
    if (notes.map((note) => note.id).toSet().length != notes.length) {
      throw ArgumentError('Duplicate annotation identity');
    }
    var imported = 0, alreadyPresent = 0, skippedBookmarks = 0, processed = 0;
    var cancelled = false;
    final failures = <EagleExportFailure>[];
    EagleExportResult result() => EagleExportResult(
      imported: imported,
      alreadyPresent: alreadyPresent,
      skippedBookmarks: skippedBookmarks,
      remaining: notes.length - processed,
      failures: List.unmodifiable(failures),
      cancelled: cancelled,
    );
    bool stop() {
      cancelled = isCancelled?.call() ?? false;
      return cancelled;
    }

    if (stop()) return result();
    final imageNotes = notes
        .where((note) => note.kind != AnnotationKind.bookmark)
        .toList();
    if (imageNotes.isEmpty) {
      return EagleExportResult(
        imported: 0,
        alreadyPresent: 0,
        skippedBookmarks: notes.length,
        remaining: 0,
        failures: const [],
        cancelled: false,
      );
    }
    await client._assertTarget(target, folderId);
    final present = <String>{};
    for (var pageIndex = 0; ; pageIndex++) {
      if (stop()) return result();
      final page = await client._items(target, pageIndex);
      for (final item in page) {
        if (item['isDeleted'] == true) continue;
        final text = item['annotation'] as String? ?? '';
        final markers = _marker.allMatches(text).map((match) => match[1]!);
        if (markers.isNotEmpty) {
          present.addAll(markers);
        } else if (item['url'] ?? item['website'] case final String url
            when url.startsWith('manjian://note?')) {
          // Eagle users can rewrite the entire caption while retaining Source.
          try {
            final link = NoteSourceLink.parse(url);
            present.add(
              _identity(link.documentId.value, link.annotationId.value),
            );
          } on FormatException {
            // An unrelated or incomplete source link is not an export receipt.
          }
        }
      }
      if (page.length < 200) break;
    }
    for (final note in notes) {
      if (stop()) break;
      if (note.kind == AnnotationKind.bookmark) {
        skippedBookmarks++;
      } else if (present.contains(_key(note))) {
        alreadyPresent++;
      } else {
        try {
          final resolved = await resolveImage(note);
          if (stop()) break;
          final pixels = await cropAnnotationImage(note, resolved);
          if (stop()) break;
          await client._assertTarget(target, folderId);
          if (stop()) break;
          final source =
              sourceTitles[note.documentId.value] ?? note.documentId.value;
          final page =
              resolved.provenance?['pageIndex'] as int? ?? note.pageIndex;
          final caption = page == null
              ? source
              : trf('{source} · 第 {page} 页', {
                  'source': source,
                  'page': page + 1,
                });
          final sourceLink = NoteSourceLink.fromAnnotation(note).uri.toString();
          final annotation = [
            if (note.body.trim().isNotEmpty) note.body,
            trf('出处：{caption}', {'caption': caption}),
            trf('回到原作：{link}', {'link': sourceLink}),
            trf('文档 ID：{id}', {'id': note.documentId.value}),
            trf('页面 ID：{id}', {'id': note.pageId.value}),
            trf('笔记 ID：{id}', {'id': note.id.value}),
            if (note.region != null)
              trf('选区：{region}', {'region': jsonEncode(note.region!.toJson())}),
            if (note.point case final point?)
              trf('点批注（页面归一化坐标）：{coordinates}', {
                'coordinates': notePointCoordinates(point),
              }),
            if (resolved.warning != null)
              trf('图片说明：{warning}', {'warning': resolved.warning}),
            '[manjian-note:${_key(note)}]',
          ].join('\n\n');
          final name = AnnotationExportService.filename(caption);
          final id = await client._add(
            target,
            png: pixels,
            name: name,
            tags: note.tags,
            annotation: annotation,
            website: sourceLink,
            folderId: folderId,
          );
          // Cancellation stops subsequent writes. Confirm this accepted item
          // first so an immediate retry can see it before sending another.
          await _waitForImport(
            target,
            note,
            pixels,
            name: name,
            id: id,
            folderId: folderId,
          );
          imported++;
          present.add(_key(note));
        } on EagleApiException catch (error) {
          failures.add(EagleExportFailure(note.id.value, error.message));
          processed++;
          onProgress?.call(processed, notes.length);
          break;
        } catch (_) {
          failures.add(
            EagleExportFailure(note.id.value, tr('无法读取或准备这则笔记的截图，文字和原笔记未修改。')),
          );
        }
      }
      processed++;
      onProgress?.call(processed, notes.length);
    }
    stop();
    return result();
  }

  Future<void> _waitForImport(
    EagleConnection target,
    Annotation note,
    Uint8List png, {
    required String name,
    String? id,
    String? folderId,
  }) async {
    final header = ByteData.sublistView(png);
    final width = header.getUint32(16, Endian.big);
    final height = header.getUint32(20, Endian.big);
    final key = _key(note);
    // Eagle sanitizes '%' and entity-like angle brackets in V1 names. A short
    // prefix avoids its 128-code-unit name truncation while narrowing the scan.
    final keyword = String.fromCharCodes(
      name
          .replaceAll('%', '')
          .replaceAll('&lt;', '')
          .replaceAll('&gt;', '')
          .runes
          .take(32),
    );
    final deadline = DateTime.now().add(confirmationTimeout);
    while (true) {
      await client._assertTarget(target, folderId);
      for (var pageIndex = 0; ; pageIndex++) {
        final page = await client._items(
          target,
          pageIndex,
          keyword: target.usesModernApi ? null : keyword,
          annotation: '[manjian-note:$key]',
          id: id,
        );
        for (final item in page) {
          if (item['isDeleted'] == true) continue;
          final matchesIdentity = _marker
              .allMatches(item['annotation'] as String? ?? '')
              .any((match) => match[1] == key);
          if (matchesIdentity &&
              (item['ext'] as String?)?.toLowerCase() == 'png' &&
              item['width'] == width &&
              item['height'] == height) {
            return;
          }
        }
        if (page.length < 200 || id != null) break;
      }
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        throw EagleApiException(
          tr('Eagle 已受理图片，但尚未确认导入完成。已停止后续导入，请在 Eagle 中检查后重试。'),
        );
      }
      await Future<void>.delayed(
        remaining < confirmationInterval ? remaining : confirmationInterval,
      );
    }
  }
}
