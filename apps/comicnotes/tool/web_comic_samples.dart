import 'dart:convert';
import 'dart:io';

import 'package:comicnotes/features/web_comics/official_comic_site.dart';
import 'package:comicnotes/features/web_comics/web_source_catalog.dart';
import 'package:flutter_test/flutter_test.dart' show fail;

// Website manifests come from the visible DOM. Keep CDN URLs in the
// environment, out of source control and diagnostic output.
Iterable<OfficialComicSite> websiteSamples() {
  const filter = String.fromEnvironment('MANJIAN_WEB_SITE');
  return OfficialComicSite.values.where(
    (site) =>
        filter == site.name ||
        (filter.isEmpty && Platform.environment.containsKey(_imageKey(site))),
  );
}

String _imageKey(OfficialComicSite site) =>
    const String.fromEnvironment('MANJIAN_WEB_SITE').isEmpty
    ? 'MANJIAN_WEB_IMAGES_${site.name}'
    : 'MANJIAN_WEB_IMAGES';

List<String> websiteFirstImages(OfficialComicSite site) {
  final urls = const LineSplitter().convert(
    Platform.environment[_imageKey(site)] ?? '',
  );
  if (urls.length != 3 ||
      urls.toSet().length != 3 ||
      !urls.every(site.isPageImage)) {
    fail('Expected three distinct public first images for ${site.name}.');
  }
  return urls;
}

typedef WebComicSample = ({
  BuiltInWebSource site,
  String id,
  String title,
  String query,
  String first,
  String second,
  String third,
});

Iterable<WebComicSample> nativeSamples() {
  const filter = String.fromEnvironment('MANJIAN_WEB_SITE');
  const samples = [
    (
      site: BuiltInWebSource.twi4,
      title: '徒然チルドレン',
      id: 'tsuredure',
      query: '徒然チルドレン',
      first: '0001',
      second: '0002',
      third: '0003',
    ),
    (
      site: BuiltInWebSource.comicEssay,
      title: '猫に沼って出られない',
      id: 'a1112',
      query: '猫に沼って出られない',
      first: 'entry-55781',
      second: 'entry-55782',
      third: 'entry-55903',
    ),
    (
      site: BuiltInWebSource.mangaDex,
      title: 'Wonder Cat Kyuu-chan',
      id: '5b2c7a03-ca53-43f0-abc8-031c0c136ae6',
      query: 'Kyuu-chan',
      first: 'a14ca32f-3bb6-4e39-ac03-ff4fa0bbf22e',
      second: '54a3d81c-b8f0-47d1-87c7-2dd84fd6190c',
      third: '6981a51e-caff-491f-9255-2de38ae4b000',
    ),
  ];
  if (filter.isNotEmpty && !samples.any((s) => s.site.name == filter)) {
    throw ArgumentError.value(filter, 'MANJIAN_WEB_SITE');
  }
  return samples.where((s) => filter.isEmpty || filter == s.site.name);
}
