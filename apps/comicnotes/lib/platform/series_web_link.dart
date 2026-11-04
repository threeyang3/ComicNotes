import 'package:flutter/services.dart';

import '../features/library/series_related_links_store.dart';

Future<bool> openSeriesWebLink(String url) async {
  final raw = url.trim();
  if (parseSeriesWebUrl(raw) == null) return false;
  try {
    return await const MethodChannel(
          'comicnotes/platform',
        ).invokeMethod<bool>('openSeriesWebLink', {'url': raw}) ??
        false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
