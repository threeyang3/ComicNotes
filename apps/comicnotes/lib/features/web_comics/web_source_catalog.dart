import 'dart:convert';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:crypto/crypto.dart' show sha256;

import 'imported_web_source.dart';
import 'mangadex_source.dart';
import 'publisher_source.dart';
import 'web_comic_http.dart';
import 'web_source_session.dart';

enum BuiltInWebSource {
  comicEssay(
    'kadokawa_comic_essay',
    'コミックエッセイ劇場', // l10n-ignore
    '日文原版 · KADOKAWA',
    browseCatalog: true,
    rightToLeft: true,
  ),
  twi4(
    'seikaisha_twi4',
    'ツイ４（星海社）', // l10n-ignore
    '日文原版 · 四格漫画',
    browseCatalog: true,
    rightToLeft: true,
  ),
  mangaDex('manga_dex', 'MangaDex', '多语言漫画 · 可选择译本', browseCatalog: true);

  const BuiltInWebSource(
    this.id,
    this.title,
    this._description, {
    this.browseCatalog = false,
    this.rightToLeft = false,
  });
  final String id, title, _description;
  String get description => tr(_description);
  final bool browseCatalog, rightToLeft;

  static BuiltInWebSource? forId(String id) =>
      values.where((site) => site.id == id).firstOrNull;

  WebSourceSession open({WebComicHttp? http}) => switch (this) {
    mangaDex => MangaDexSource(http: http),
    twi4 => PublisherSource.twi4(id, title, http: http),
    comicEssay => PublisherSource.comicEssay(id, title, http: http),
  };
}

// Only the old, automatically downloaded catalog is retired. A user may
// have installed a different provider under the same key. Do not delete it
// or change the key used by history, favorites, archives and settings.
BuiltInWebSource? replacementForScript(String sha256Hex) => switch (sha256Hex) {
  'c8beb84262da8fa3922ff0392fc2f79f03ee36ae08933d10571172ef6c8ce21d' =>
    BuiltInWebSource.mangaDex,
  _ => null,
};

String sourceScriptDigest(String script) =>
    sha256.convert(utf8.encode(script)).toString();

Future<WebSourceSession> openWebSource(String id, {String? script}) async {
  final preset = script == null
      ? BuiltInWebSource.forId(id)
      : replacementForScript(sourceScriptDigest(script));
  if (preset != null && preset.id == id) return preset.open();
  if (script == null || preset != null) {
    throw FormatException(tr('书源标识与本地记录不一致。'));
  }
  final source = await ImportedWebSource.open(script);
  if (source.metadata['key'] != id) {
    source.close();
    throw FormatException(tr('书源标识与本地记录不一致。'));
  }
  return source;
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

Future<String> downloadSourceScript(WebComicHttp http, String url) async {
  final response = await http.read(url, limit: maxSourceScriptBytes);
  if (response.status != 200) {
    throw FormatException(
      trf('下载书源失败（HTTP {status}）。', {'status': response.status}),
    );
  }
  return utf8.decode(response.bytes);
}
