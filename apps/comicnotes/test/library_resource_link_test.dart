import 'package:comicnotes/features/library/library_resource_link.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('external URLs use stable series and document identities', () {
    const series = SeriesResourceLink(SeriesId('作品 [1] &?'));
    const document = DocumentResourceLink(DocumentId('版本#1+2'));

    expect(series.uri.host, 'series');
    expect(series.uri.queryParameters, {
      'v': '1',
      'series': series.seriesId.value,
    });
    expect(document.uri.host, 'document');
    expect(document.uri.queryParameters, {
      'v': '1',
      'document': document.documentId.value,
      'open': 'start',
    });
    expect(
      (LibraryResourceLink.parse(series.uri.toString()) as SeriesResourceLink)
          .seriesId,
      series.seriesId,
    );
    expect(
      (LibraryResourceLink.parse(document.uri.toString())
              as DocumentResourceLink)
          .documentId,
      document.documentId,
    );
  });

  test('Markdown treats the supplied title as one literal link label', () {
    const series = SeriesResourceLink(SeriesId('series-a'));
    expect(
      series.markdown('作品 [特别篇] \\ *漫画*\r\n详情 &copy;'),
      r'[作品 \[特别篇\] \\ \*漫画\* 详情 \&copy;](<manjian://series?v=1&series=series-a>)',
    );
  });

  test('external resource URLs reject malformed or extra inputs', () {
    for (final raw in [
      'https://series?v=1&series=s',
      'manjian://series?v=2&series=s',
      'manjian://series?v=1&series=',
      'manjian://series?v=1&series=+++',
      'manjian://series?v=1&series=%0A',
      'manjian://series?v=1&series=%FF',
      'manjian://series?v=1&series=%ZZ',
      'manjian://series?v=1&series=s&%73eries=another',
      'manjian://series?v=1&series=s&',
      'manjian://series?v=1&series=s#fragment',
      'manjian://series?v=1&series=s&path=/tmp/same-title.cbz',
      'manjian://series/s?v=1&series=s',
      'manjian://@series?v=1&series=s',
      'manjian://series:0?v=1&series=s',
      'manjian://document?v=1&document=d',
      'manjian://document?v=1&document=d&open=resume',
      'manjian://document?v=1&document=d&open=start&open=start',
      'manjian://document?v=1&series=d&open=start',
      'manjian://note?v=1&document=d&annotation=n&page=p',
    ]) {
      expect(
        () => LibraryResourceLink.parse(raw),
        throwsFormatException,
        reason: raw,
      );
    }
  });
}
