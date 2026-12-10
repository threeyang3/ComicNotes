import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart' show rootBundle;

import 'web_comic_http.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

const twi4Asset = 'assets/web_comics/twi4.js';
const mangaDexSourceUrl =
    'https://raw.githubusercontent.com/venera-app/venera-configs/a04e05591f7832f7166d6660546613c114d6738a/manga_dex.js';

const comicEssayAsset = 'assets/web_comics/comic_essay.js';

enum BuiltInWebSource {
  comicEssay(
    'kadokawa_comic_essay',
    'コミックエッセイ劇場', // l10n-ignore
    '日文原版 · KADOKAWA',
    comicEssayAsset,
    browseCatalog: true,
    rightToLeft: true,
  ),
  twi4(
    'seikaisha_twi4',
    'ツイ４（星海社）', // l10n-ignore
    '日文原版 · 四格漫画',
    twi4Asset,
    browseCatalog: true,
    rightToLeft: true,
  ),
  mangaDex(
    'manga_dex',
    'MangaDex',
    '多语言漫画 · 可选择译本',
    mangaDexSourceUrl,
    digest: 'c8beb84262da8fa3922ff0392fc2f79f03ee36ae08933d10571172ef6c8ce21d',
  );

  const BuiltInWebSource(
    this.id,
    this.title,
    this._description,
    this.location, {
    this.digest,
    this.browseCatalog = false,
    this.rightToLeft = false,
  });
  final String id, title, _description, location;
  String get description => tr(_description);
  final String? digest;
  final bool browseCatalog, rightToLeft;

  static BuiltInWebSource? forId(String id) =>
      values.where((site) => site.id == id).firstOrNull;

  bool get needsDownload => digest != null;
  Future<String> loadScript(WebComicHttp http) => needsDownload
      ? downloadSourceScript(http, location, expectedDigest: digest)
      : rootBundle.loadString(location);
}

const maxSourceScriptBytes = 1024 * 1024;

final _kana = RegExp(r'[ぁ-ゖァ-ヺ]');

bool webComicReadsRightToLeft(
  String source,
  String title, {
  String? originalLanguage,
}) {
  if (BuiltInWebSource.forId(source)?.rightToLeft == true) return true;
  final language = originalLanguage
      ?.trim()
      .toLowerCase()
      .split(RegExp('[-_]'))
      .first;
  if (language != null && language.isNotEmpty) {
    return language == 'ja' || language == 'jpn';
  }
  return _kana.hasMatch(title);
}

Future<String> downloadSourceScript(
  WebComicHttp http,
  String url, {
  String? expectedDigest,
}) async {
  final response = await http.read(url, limit: maxSourceScriptBytes);
  if (response.status != 200) {
    throw FormatException(
      trf('下载书源失败（HTTP {status}）。', {'status': response.status}),
    );
  }
  if (expectedDigest != null &&
      sha256.convert(response.bytes).toString() != expectedDigest) {
    throw FormatException(tr('书源脚本校验失败，请稍后重试。'));
  }
  return utf8.decode(response.bytes);
}
