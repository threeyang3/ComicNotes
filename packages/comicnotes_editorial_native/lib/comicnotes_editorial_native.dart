import 'dart:convert';
import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/services.dart';

export 'src/native_translation.dart';
export 'src/native_epub.dart';

const _ocrEngines = {'apple-vision', 'ml-kit-text-recognition', 'windows-ocr'};

/// No platform initialization, image decode or worker is performed on creation.
/// Every operation is explicitly requested by the reader/editor.
class NativeEditorial {
  NativeEditorial({
    MethodChannel channel = const MethodChannel('comicnotes/editorial'),
  }) : _channel = channel;

  static const maximumInputBytes = 32 * 1024 * 1024;
  static int _sequence = 0;
  final MethodChannel _channel;
  String? _activeRequestId;
  String? _cancelledRequestId;

  String? get activeRequestId => _activeRequestId;
  bool get busy => _activeRequestId != null;

  Future<NativeEditorialCapabilities> capabilities() async {
    try {
      return NativeEditorialCapabilities.fromMap(
        _map(await _channel.invokeMethod<Object?>('capabilities')),
      );
    } on MissingPluginException {
      return const NativeEditorialCapabilities.unavailable();
    }
  }

  Future<String> installationId({String namespace = ''}) async {
    if (namespace.length > 4096 || namespace.contains('\u0000')) {
      throw FormatException(tr('本机编辑身份的命名空间无效。'));
    }
    final result = await _channel.invokeMethod<String>('installationId', {
      'namespace': namespace,
    });
    if (result == null || result.isEmpty || result.length > 128) {
      throw FormatException(tr('原生服务没有返回有效的本机编辑身份。'));
    }
    return result;
  }

  Future<OcrResult> recognize({
    required Uint8List bytes,
    required String language,
    int quarterTurns = 0,
    List<double> region = const [0, 0, 1, 1],
    String? requestId,
  }) async {
    if (bytes.isEmpty ||
        bytes.length > maximumInputBytes ||
        language.isEmpty ||
        language.length > 64 ||
        quarterTurns < 0 ||
        quarterTurns > 3) {
      throw FormatException(tr('OCR 图片、语言或旋转参数无效。'));
    }
    _box(region);
    final id = requestId ?? _newId();
    final result = OcrResult.fromMap(
      _map(
        await _task('recognize', {
          'bytes': bytes,
          'language': language,
          'quarterTurns': quarterTurns,
          'region': region,
        }, requestId: id),
      ),
    );
    if (result.requestId != id ||
        result.quarterTurns != quarterTurns ||
        result.languages.length != 1 ||
        result.languages.single != language) {
      throw FormatException(tr('识别结果与当前请求不一致，未采用。'));
    }
    return result;
  }

  /// Intent is recorded before sending the native message. Even a platform
  /// response already in transit cannot make a cancelled result visible again.
  Future<void> cancel([String? requestId]) async {
    final id = requestId ?? _activeRequestId;
    if (id == null || id != _activeRequestId) return;
    _cancelledRequestId = id;
    await _channel.invokeMethod<void>('cancel', {'requestId': id});
  }

  Future<String> fileDigest(String path) async {
    _path(path);
    final value = await _task('fileDigest', {'path': path});
    if (value is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
      throw FormatException(tr('文件摘要无效。'));
    }
    return value;
  }

  Future<StagedComicCopy> stageCBZ({
    required String source,
    required int pageCount,
    required Map<String, String?> fields,
    List<Map<String, Object?>>? chapters,
    String? requestId,
  }) async {
    _path(source);
    if (pageCount <= 0 ||
        pageCount > 1000000 ||
        fields.length > 32 ||
        (chapters?.length ?? 0) > 4096) {
      throw FormatException(tr('新副本的元数据或章节数量无效。'));
    }
    return _stage('stageCBZ', {
      'source': source,
      'pageCount': pageCount,
      'fields': fields,
      if (chapters != null) 'chapters': chapters,
    }, requestId: requestId);
  }

  Future<StagedComicCopy> stagePDF({
    required String source,
    required String sha256,
    required int pageCount,
    Map<String, String?> fields = const {},
    List<Map<String, Object?>>? chapters,
  }) {
    _path(source);
    const supported = {
      'title',
      'author',
      'description',
      'tags',
      'publisher',
      'language',
    };
    if (pageCount <= 0 ||
        pageCount > 1000000 ||
        (chapters?.length ?? 0) > 4096 ||
        (chapters == null && fields.isEmpty) ||
        !supported.containsAll(fields.keys) ||
        fields.values.any((value) => (value?.length ?? 0) > 16384) ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      throw FormatException(tr('PDF 页数、摘要、资料或章节无效。'));
    }
    return _stage('stagePDF', {
      'source': source,
      'sha256': sha256,
      'pageCount': pageCount,
      if (fields.isNotEmpty) 'fields': fields,
      if (chapters != null) 'chapters': chapters,
    });
  }

  Future<StagedComicCopy> stageEPUB({
    required String source,
    required String sha256,
    required Map<String, Uint8List> updates,
  }) {
    _path(source);
    // A distinct anchor document for every chapter plus OPF, Nav and NCX.
    // Bound the channel payload to the same limits as writeEPUB in Swift.
    if (updates.isEmpty ||
        updates.length > 4099 ||
        updates.values.any((bytes) => bytes.length > 8 * 1024 * 1024) ||
        updates.values.fold<int>(0, (n, bytes) => n + bytes.length) >
            16 * 1024 * 1024 ||
        !RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256)) {
      throw FormatException(tr('EPUB 目录或文件摘要无效。'));
    }
    return _stage('stageEPUB', {
      'source': source,
      'sha256': sha256,
      'updates': updates,
    });
  }

  Future<StagedComicCopy> _stage(
    String method,
    Map<String, Object?> arguments, {
    String? requestId,
  }) async {
    final id = requestId ?? _newId();
    final result = StagedComicCopy.fromMap(
      _map(await _task(method, arguments, requestId: id)),
    );
    if (result.token != id) {
      // A mismatched token must never be offered for adoption or publication.
      await discard(result);
      throw FormatException(tr('导出副本与请求不一致，已放弃。'));
    }
    return result;
  }

  Future<void> discard(StagedComicCopy copy) =>
      _channel.invokeMethod<void>('discard', {'token': copy.token});

  Future<String?> publishCBZ(
    StagedComicCopy copy, {
    required String name,
  }) async {
    final value = await _task('publishCBZ', {
      'token': copy.token,
      'name': name,
    });
    if (value != null && value is! String) {
      throw FormatException(tr('导出结果无效。'));
    }
    return value as String?;
  }

  Future<String> publishCBZPair(
    StagedComicCopy copy, {
    required String directory,
    required String name,
    required String sidecar,
  }) => _publishPair(
    'cbz',
    copy,
    directory: directory,
    name: name,
    sidecar: sidecar,
  );

  Future<String> publishPDFPair(
    StagedComicCopy copy, {
    required String directory,
    required String name,
    required String sidecar,
  }) => _publishPair(
    'pdf',
    copy,
    directory: directory,
    name: name,
    sidecar: sidecar,
  );

  Future<String> publishEPUBPair(
    StagedComicCopy copy, {
    required String directory,
    required String name,
    required String sidecar,
  }) => _publishPair(
    'epub',
    copy,
    directory: directory,
    name: name,
    sidecar: sidecar,
  );

  Future<String> _publishPair(
    String format,
    StagedComicCopy copy, {
    required String directory,
    required String name,
    required String sidecar,
  }) async {
    _path(directory);
    if (name.isEmpty ||
        name.contains('/') ||
        !name.toLowerCase().endsWith('.$format') ||
        utf8.encode(name).length > 235 ||
        utf8.encode(sidecar).length > 1024 * 1024) {
      throw FormatException(tr('副本文件名或侧车大小无效。'));
    }
    final value = await _task(
      switch (format) {
        'pdf' => 'publishPDFPair',
        'epub' => 'publishEPUBPair',
        _ => 'publishCBZPair',
      },
      {
        'token': copy.token,
        'directory': directory,
        'name': name,
        'sidecar': sidecar,
      },
    );
    if (value is! String || value.isEmpty) {
      throw FormatException(tr('未能确认新文件和侧车已写入。'));
    }
    return value;
  }

  Future<String?> exportJSON(String text, {required String name}) async {
    if (utf8.encode(text).length > 8 * 1024 * 1024) {
      throw FormatException(tr('JSON 超过 8 MiB，请减少单次导出范围。'));
    }
    final value = await _task('exportJSON', {'text': text, 'name': name});
    if (value != null && value is! String) {
      throw FormatException(tr('导出结果无效。'));
    }
    return value as String?;
  }

  Future<Object?> _task(
    String method,
    Map<String, Object?> args, {
    String? requestId,
  }) async {
    if (_activeRequestId != null) {
      throw PlatformException(code: 'busy', message: tr('上一任务仍在释放资源，请稍后重试。'));
    }
    final id = requestId ?? _newId();
    if (id.isEmpty || id.length > 128 || id.contains('\u0000')) {
      throw FormatException(tr('请求标识无效。'));
    }
    _activeRequestId = id;
    _cancelledRequestId = null;
    try {
      final value = await _channel.invokeMethod<Object?>(method, {
        ...args,
        if (method == 'publishCBZ' || method == 'exportJSON')
          'panelTitle': tr('另存新副本（不会覆盖原文件）'),
        'requestId': id,
      });
      if (_cancelledRequestId == id &&
          !(const {
                'publishCBZPair',
                'publishPDFPair',
                'publishEPUBPair',
              }.contains(method) &&
              value is String)) {
        if (const {'stageCBZ', 'stagePDF', 'stageEPUB'}.contains(method) &&
            value is Map &&
            value['token'] is String) {
          await _channel.invokeMethod<void>('discard', {
            'token': value['token'],
          });
        }
        throw PlatformException(
          code: 'cancelled',
          message: tr('操作已取消，未采用任何结果。'),
        );
      }
      return value;
    } finally {
      if (_activeRequestId == id) _activeRequestId = null;
      if (_cancelledRequestId == id) _cancelledRequestId = null;
    }
  }

  static String _newId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${++_sequence}';
}

final class NativeEditorialCapabilities {
  const NativeEditorialCapabilities({
    required this.available,
    required this.languages,
    required this.cbzCopy,
    this.pdfCopy = false,
    this.epubCopy = false,
    this.engine = 'apple-vision',
    required this.revision,
    this.maximumInputBytes = NativeEditorial.maximumInputBytes,
    this.maximumEdge = 2400,
    this.configurationVersion = 1,
    this.maximumRegionEdge = 2400,
  });
  const NativeEditorialCapabilities.unavailable()
    : available = false,
      languages = const [],
      cbzCopy = false,
      pdfCopy = false,
      epubCopy = false,
      engine = 'apple-vision',
      revision = 0,
      maximumInputBytes = NativeEditorial.maximumInputBytes,
      maximumEdge = 2400,
      configurationVersion = 1,
      maximumRegionEdge = 2400;

  final bool available, cbzCopy, pdfCopy, epubCopy;
  final List<String> languages;
  final String engine;
  final int revision, maximumInputBytes, maximumEdge;
  final int configurationVersion, maximumRegionEdge;

  factory NativeEditorialCapabilities.fromMap(Map<String, Object?> value) {
    if (value['version'] != 1 ||
        value['available'] is! bool ||
        value['cbzCopy'] is! bool) {
      throw FormatException(tr('不支持的原生能力协议。'));
    }
    final languages = _strings(value['languages'], maximum: 128);
    final available = value['available'] as bool;
    final engine = value['engine'];
    if (available &&
        (!_ocrEngines.contains(engine) ||
            value['onDevice'] != true ||
            languages.isEmpty)) {
      throw FormatException(tr('OCR 能力信息不完整。'));
    }
    return NativeEditorialCapabilities(
      available: available,
      languages: languages,
      cbzCopy: value['cbzCopy'] as bool,
      pdfCopy: value['pdfCopy'] == true,
      epubCopy: value['epubCopy'] == true,
      engine: available ? engine as String : 'apple-vision',
      revision: available ? _integer(value['revision'], min: 1) : 0,
      maximumInputBytes: value['maximumInputBytes'] == null
          ? NativeEditorial.maximumInputBytes
          : _integer(
              value['maximumInputBytes'],
              min: 1,
              max: NativeEditorial.maximumInputBytes,
            ),
      maximumEdge: value['maximumEdge'] == null
          ? 2400
          : _integer(value['maximumEdge'], min: 1, max: 4096),
      configurationVersion: value['configurationVersion'] == null
          ? 1
          : _integer(value['configurationVersion'], min: 1, max: 2),
      maximumRegionEdge: value['maximumRegionEdge'] == null
          ? 2400
          : _integer(value['maximumRegionEdge'], min: 1, max: 4096),
    );
  }
}

final class OcrResult {
  OcrResult({
    required this.requestId,
    required this.revision,
    this.engine = 'apple-vision',
    this.configurationVersion = 1,
    required this.quarterTurns,
    required this.pixelWidth,
    required this.pixelHeight,
    required List<String> languages,
    required List<double> region,
    required List<OcrLine> lines,
  }) : languages = List.unmodifiable(languages),
       region = List.unmodifiable(region),
       lines = List.unmodifiable(lines);

  final String requestId;
  final String engine;
  final int revision, quarterTurns, pixelWidth, pixelHeight;
  final int configurationVersion;
  final List<String> languages;
  final List<double> region;
  final List<OcrLine> lines;
  String get text => lines.map((line) => line.text).join('\n');

  factory OcrResult.fromMap(Map<String, Object?> value) {
    final rawLines = value['lines'];
    if (value['version'] != 1 ||
        !_ocrEngines.contains(value['engine']) ||
        value['coordinateSpace'] != 'normalized-top-left-displayed-page' ||
        value['requestId'] is! String ||
        (value['requestId'] as String).length > 128 ||
        rawLines is! List ||
        rawLines.length > 4096) {
      throw FormatException(tr('不支持或损坏的 OCR 结果。'));
    }
    final configurationVersion = value['configurationVersion'] == null
        ? 1
        : _integer(value['configurationVersion'], min: 1, max: 2);
    final maximumEdge = configurationVersion == 2 ? 4096 : 2400;
    return OcrResult(
      requestId: value['requestId'] as String,
      engine: value['engine'] as String,
      revision: _integer(value['revision'], min: 1),
      configurationVersion: configurationVersion,
      quarterTurns: _integer(value['quarterTurns'], max: 3),
      pixelWidth: _integer(value['pixelWidth'], min: 1, max: maximumEdge),
      pixelHeight: _integer(value['pixelHeight'], min: 1, max: maximumEdge),
      languages: _strings(value['languages'], maximum: 1),
      region: _box(value['region']),
      lines: [
        for (final line in rawLines)
          OcrLine.fromMap(
            _map(line),
            windows: value['engine'] == 'windows-ocr',
          ),
      ],
    );
  }
}

// Windows OCR separates individual CJK characters with ASCII spaces even when
// they are part of the same word. Keep phrase and Latin word separators.
final _eastAsianWordGap = RegExp(
  r'(?<=[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}]) '
  r'(?=[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}])',
  unicode: true,
);

final class OcrLine {
  OcrLine({
    required this.text,
    required this.confidence,
    required List<double> box,
  }) : box = List.unmodifiable(box);
  final String text;
  final double? confidence;

  /// Normalized x/y/width/height from the displayed full-page top left.
  final List<double> box;

  factory OcrLine.fromMap(Map<String, Object?> value, {bool windows = false}) {
    final text = value['text'], confidence = value['confidence'];
    if (text is! String ||
        text.length > 16384 ||
        (!(windows && confidence == null) &&
            (confidence is! num ||
                !confidence.isFinite ||
                confidence < 0 ||
                confidence > 1))) {
      throw FormatException(tr('OCR 文字或置信度无效。'));
    }
    return OcrLine(
      text: windows ? text.replaceAll(_eastAsianWordGap, '') : text,
      confidence: (confidence as num?)?.toDouble(),
      box: _box(value['box']),
    );
  }
}

final class StagedComicCopy {
  const StagedComicCopy({
    required this.token,
    required this.path,
    required this.sourceBytes,
    required this.outputBytes,
    required this.preservedPrefixBytes,
  });
  final String token, path;
  final int sourceBytes, outputBytes, preservedPrefixBytes;
  factory StagedComicCopy.fromMap(Map<String, Object?> value) {
    final token = value['token'], path = value['path'];
    if (token is! String ||
        token.isEmpty ||
        token.length > 128 ||
        path is! String) {
      throw FormatException(tr('暂存副本信息无效。'));
    }
    _path(path);
    return StagedComicCopy(
      token: token,
      path: path,
      sourceBytes: _integer(value['sourceBytes'], min: 1),
      outputBytes: _integer(value['outputBytes'], min: 1),
      preservedPrefixBytes: _integer(value['preservedPrefixBytes']),
    );
  }
}

Map<String, Object?> _map(Object? value) {
  if (value is! Map || value.keys.any((key) => key is! String)) {
    throw FormatException(tr('原生服务返回的结构无效。'));
  }
  return Map<String, Object?>.from(value);
}

int _integer(Object? value, {int min = 0, int max = 9007199254740991}) {
  if (value is! int || value < min || value > max) {
    throw FormatException(tr('原生服务返回的整数无效。'));
  }
  return value;
}

List<String> _strings(Object? value, {required int maximum}) {
  if (value is! List ||
      value.length > maximum ||
      value.any(
        (item) => item is! String || item.isEmpty || item.length > 128,
      )) {
    throw FormatException(tr('原生服务返回的语言无效。'));
  }
  return List<String>.unmodifiable(value);
}

List<double> _box(Object? value) {
  if (value is! List ||
      value.length != 4 ||
      value.any((item) => item is! num || !item.isFinite)) {
    throw FormatException(tr('选区或文字边框无效。'));
  }
  final numbers = value.cast<num>().map((item) => item.toDouble()).toList();
  if (numbers[0] < 0 ||
      numbers[1] < 0 ||
      numbers[2] <= 0 ||
      numbers[3] <= 0 ||
      numbers[0] + numbers[2] > 1.000001 ||
      numbers[1] + numbers[3] > 1.000001) {
    throw FormatException(tr('选区或文字边框超出当前页面。'));
  }
  return List.unmodifiable(numbers);
}

void _path(String value) {
  if ((!value.startsWith('/') &&
          !(Platform.isWindows && File(value).isAbsolute)) ||
      value.contains('\u0000') ||
      value.length > 32768) {
    throw FormatException(tr('需要有效的本地文件绝对路径。'));
  }
}
