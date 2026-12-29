library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

part 'src/quark_api.dart';
part 'src/quark_locator.dart';
part 'src/quark_session.dart';
part 'src/quark_storage_source.dart';
part 'src/quark_transport.dart';

const _panHost = 'pan.quark.cn';
const _driveHost = 'drive-pc.quark.cn';
const _origin = 'https://pan.quark.cn';
const _userAgent = 'Manjian/Quark-Experimental';

SourceException get _badResponse => SourceException(
  kind: SourceErrorKind.protocol,
  message: tr('夸克网盘返回了无法识别的响应。'),
  retryable: false,
);
SourceException get _disconnected => SourceException(
  kind: SourceErrorKind.cancelled,
  message: tr('夸克网盘连接已断开。'),
  retryable: false,
);
SourceException get _reauth => SourceException(
  kind: SourceErrorKind.unauthorized,
  message: tr('夸克网盘登录已失效，请重新连接。'),
  retryable: false,
);
SourceException get _missing => SourceException(
  kind: SourceErrorKind.notFound,
  message: tr('夸克网盘中的文件或目录已找不到。'),
  retryable: false,
);
SourceException get _changed => SourceException(
  kind: SourceErrorKind.integrity,
  message: tr('夸克网盘文件内容与之前登记的版本不同。'),
  retryable: false,
);
