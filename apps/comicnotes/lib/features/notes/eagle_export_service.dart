import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'note_export_service.dart';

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
  });
  final String libraryName;
  final String? libraryPath;
  final List<EagleFolder> folders;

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
          throw const EagleApiException(
            'Eagle 接口暂不可用，请确认 Eagle 已打开资料库并更新到可用版本。',
          );
        }
        final value = jsonDecode(text);
        if (value is! Map || value['status'] != 'success') {
          throw const EagleApiException('Eagle 未确认导入成功，请在 Eagle 中检查后重试。');
        }
        return Map<String, dynamic>.from(value);
      })().timeout(timeout);
    } on SocketException {
      throw const EagleApiException('无法连接 Eagle。请先打开 Eagle 和目标资料库，然后重试。');
    } on TimeoutException {
      throw const EagleApiException('Eagle 响应超时。请检查已导入的项目后重试，已有条目会跳过。');
    } on FormatException {
      throw const EagleApiException('Eagle 返回了无法识别的结果，请更新 Eagle 后重试。');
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
      libraryName: data['name'] as String? ?? '当前 Eagle 资料库',
      libraryPath: data['path'] as String?,
      folders: List.unmodifiable(folders),
    );
  }

  Future<void> _assertTarget(EagleConnection target, String? folderId) async {
    final current = await _currentLibrary(
      requirePath: target.libraryPath != null,
    );
    if (current._identity != target._identity) {
      throw const EagleApiException('Eagle 当前资料库已变化，已停止导入。请重新选择目标。');
    }
    if (folderId != null &&
        !current.folders.any((folder) => folder.id == folderId)) {
      throw const EagleApiException('目标文件夹已不可用，请重新选择 Eagle 文件夹。');
    }
  }

  Future<List<Map<String, dynamic>>> _items(int offset) async {
    final response = await _request(
      '/api/item/list',
      query: {
        'ext': 'png',
        'limit': '200',
        'offset': '$offset',
        'orderBy': 'CREATEDATE',
      },
    );
    if (response['data'] is! List) {
      throw const EagleApiException('无法读取 Eagle 已有条目，未开始导入。');
    }
    return (response['data'] as List)
        .map((value) => Map<String, dynamic>.from(value as Map))
        .toList();
  }

  Future<void> _add(Map<String, Object?> data) async =>
      _request('/api/item/addFromPath', body: data);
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
  EagleExportService({required this.resolveImage, EagleClient? client})
    : client = client ?? EagleClient();
  final ResolveAnnotationImage resolveImage;
  final EagleClient client;
  Future<EagleConnection> connect() => client.connect();
  void close() => client.close();

  static String _key(Annotation note) => sha256
      .convert(utf8.encode(jsonEncode([note.documentId.value, note.id.value])))
      .toString();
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
    for (var offset = 0; ; offset += 200) {
      if (stop()) return result();
      final page = await client._items(offset);
      for (final item in page) {
        if (item['isDeleted'] == true) continue;
        final text = item['annotation'] as String? ?? '';
        present.addAll(_marker.allMatches(text).map((match) => match[1]!));
      }
      if (page.length < 200) break;
    }
    final staging = await Directory.systemTemp.createTemp('manjian-eagle-');
    try {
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
            final path = p.join(staging.path, '${_key(note)}.png');
            await File(path).writeAsBytes(pixels, flush: true);
            await client._assertTarget(target, folderId);
            if (stop()) break;
            final source =
                sourceTitles[note.documentId.value] ?? note.documentId.value;
            final page =
                resolved.provenance?['pageIndex'] as int? ?? note.pageIndex;
            final caption =
                '$source${page == null ? '' : ' · 第 ${page + 1} 页'}';
            final annotation = [
              if (note.body.trim().isNotEmpty) note.body,
              '出处：$caption',
              '文档 ID：${note.documentId.value}',
              '页面 ID：${note.pageId.value}',
              '笔记 ID：${note.id.value}',
              if (note.region != null)
                '选区：${jsonEncode(note.region!.toJson())}',
              if (resolved.warning != null) '图片说明：${resolved.warning}',
              '[manjian-note:${_key(note)}]',
            ].join('\n\n');
            await client._add({
              'path': path,
              'name': AnnotationExportService.filename(caption),
              'tags': note.tags,
              'annotation': annotation,
              'folderId': ?folderId,
            });
            imported++;
            present.add(_key(note));
          } on EagleApiException catch (error) {
            failures.add(EagleExportFailure(note.id.value, error.message));
            processed++;
            onProgress?.call(processed, notes.length);
            break;
          } catch (_) {
            failures.add(
              EagleExportFailure(note.id.value, '无法读取或准备这则笔记的截图，文字和原笔记未修改。'),
            );
          }
        }
        processed++;
        onProgress?.call(processed, notes.length);
      }
    } finally {
      await staging.delete(recursive: true);
    }
    return result();
  }
}
