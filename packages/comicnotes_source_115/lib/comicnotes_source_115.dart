library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'src/pan115_api.dart';
part 'src/pan115_credentials.dart';
part 'src/pan115_http.dart';
part 'src/pan115_storage_source.dart';

final class Pan115Locator {
  const Pan115Locator._();

  static final root = directory('0');
  static const _filePrefix = '115:file/';
  static const _directoryPrefix = '115:directory/';

  static SourceLocator file(String id) => _encode(_filePrefix, id);
  static SourceLocator directory(String id) => _encode(_directoryPrefix, id);
  static String? fileId(SourceLocator locator) => _decode(_filePrefix, locator);
  static String? directoryId(SourceLocator locator) =>
      _decode(_directoryPrefix, locator);

  static SourceLocator _encode(String prefix, String id) {
    if (_id(id) == null || (id == '0' && prefix == _filePrefix)) {
      throw ArgumentError('Invalid 115 identity');
    }
    return SourceLocator('$prefix$id');
  }

  static String? _decode(String prefix, SourceLocator locator) {
    if (!locator.value.startsWith(prefix)) return null;
    final id = _id(locator.value.substring(prefix.length));
    return id == '0' && prefix == _filePrefix ? null : id;
  }
}

final _decimalId = RegExp(r'^(?:0|[1-9][0-9]{0,19})$');
String? _id(Object? value) {
  final text = value is int ? value.toString() : value;
  return text is String && _decimalId.hasMatch(text) ? text : null;
}

SourceException get _protocol => SourceException(
  kind: SourceErrorKind.protocol,
  message: tr('115 返回了无法使用的数据。'),
  retryable: false,
);
SourceException get _changed => SourceException(
  kind: SourceErrorKind.integrity,
  message: tr('115 文件内容已变化或校验失败。'),
  retryable: false,
);
SourceException get _notFound => SourceException(
  kind: SourceErrorKind.notFound,
  message: tr('115 文件或目录不存在。'),
  retryable: false,
);
SourceException get _forbidden => SourceException(
  kind: SourceErrorKind.forbidden,
  message: tr('当前 115 授权无权访问此文件或目录。'),
  retryable: false,
);
SourceException get _originalUnavailable => SourceException(
  kind: SourceErrorKind.originalUnavailable,
  message: tr('115 暂时不允许访问此文件的原件。'),
  retryable: false,
);
SourceException get _unauthorized => SourceException(
  kind: SourceErrorKind.unauthorized,
  message: tr('115 账号需要更新授权。'),
  retryable: false,
);
SourceException get _unavailable => SourceException(
  kind: SourceErrorKind.unavailable,
  message: tr('115 服务暂时不可用，请稍后重试。'),
  retryable: true,
);
SourceException get _timeout => SourceException(
  kind: SourceErrorKind.timeout,
  message: tr('等待 115 响应超时。'),
  retryable: true,
);
SourceException get _offline => SourceException(
  kind: SourceErrorKind.offline,
  message: tr('无法连接 115 服务，请检查网络。'),
  retryable: true,
);
