library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:crypto/crypto.dart';

part 'src/quark_api.dart';
part 'src/quark_locator.dart';
part 'src/quark_session.dart';
part 'src/quark_storage_source.dart';
part 'src/quark_transport.dart';

const _panHost = 'pan.quark.cn';
const _driveHost = 'drive-pc.quark.cn';
const _origin = 'https://pan.quark.cn';
const _userAgent = 'Manjian/Quark-Experimental';

const _badResponse = SourceException(
  kind: SourceErrorKind.protocol,
  message: '夸克网盘返回了无法识别的响应。',
  retryable: false,
);
const _disconnected = SourceException(
  kind: SourceErrorKind.cancelled,
  message: '夸克网盘连接已断开。',
  retryable: false,
);
const _reauth = SourceException(
  kind: SourceErrorKind.unauthorized,
  message: '夸克网盘登录已失效，请重新连接。',
  retryable: false,
);
const _missing = SourceException(
  kind: SourceErrorKind.notFound,
  message: '夸克网盘中的文件或目录已找不到。',
  retryable: false,
);
const _changed = SourceException(
  kind: SourceErrorKind.integrity,
  message: '夸克网盘文件内容与之前登记的版本不同。',
  retryable: false,
);
