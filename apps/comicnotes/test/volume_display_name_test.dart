import 'package:comicnotes/features/library/volume_display_name.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'legacy generic captions take the matching file subtitle without tags',
    () {
      const filename = '海贼王 第001卷 ROMANCE DAWN-冒險的黎明-[黑白单页].pdf';
      expect(
        _label('第1集', originalFilename: filename, fullTitle: filename),
        '第 1 卷 · ROMANCE DAWN-冒險的黎明-',
      );
      expect(
        _label('台版 · 第 ００１ 集', originalFilename: filename),
        '第 1 卷 · ROMANCE DAWN-冒險的黎明-',
      );
    },
  );

  test('an existing specific title takes precedence and has one prefix', () {
    expect(
      _label('第92集 花魁小紫登場', number: 92, originalFilename: '海贼王 第092卷 其他名稱.pdf'),
      '第 92 卷 · 花魁小紫登場',
    );
    expect(_label('自己的卷名'), '第 1 卷 · 自己的卷名');
    expect(_label('第 1 卷 · 追尋第2集 的回憶'), '第 1 卷 · 追尋第2集 的回憶');
  });

  test(
    'verified full names and legacy document titles can supply a subtitle',
    () {
      expect(
        _label(
          '第1集',
          originalFilename: '海贼王 第002卷 錯誤卷冊.pdf',
          fullTitle: '海贼王 第001卷 · 離開故鄉.pdf',
        ),
        '第 1 卷 · 離開故鄉',
      );
      expect(_label('第1集', documentTitle: '海贼王 第001卷 · 初次冒險'), '第 1 卷 · 初次冒險');
    },
  );

  test('number-only or mismatched evidence does not add a subtitle', () {
    expect(_label('第1集', originalFilename: '海贼王 第001卷-[黑白单页].pdf'), '第 1 卷');
    expect(_label('第 1 卷 · 第1集'), '第 1 卷');
    expect(_label('ONE PIECE 1'), '第 1 卷');
    expect(_label('第1集', fullTitle: '海贼王 第002卷 冒險.pdf'), '第 1 卷');
    expect(_label('第1集', documentTitle: '冒險'), '第 1 卷');
  });

  test(
    'the selected file edition and explicitly saved display name are kept',
    () {
      expect(
        _label(
          '第1集',
          originalFilename: '海贼王 第001卷 · 冒險的黎明 [台版].pdf',
          fullTitle: '海贼王 第001卷 · 冒险的黎明.pdf',
        ),
        '第 1 卷 · 冒險的黎明',
      );
      expect(
        _label(
          '自己的完整卷名',
          hasDisplayTitle: true,
          originalFilename: '海贼王 第001卷 冒險的黎明.pdf',
          includeSeries: true,
        ),
        '海贼王 · 自己的完整卷名',
      );
    },
  );
}

const _seriesId = SeriesId('test-series');

String _label(
  String title, {
  int number = 1,
  bool hasDisplayTitle = false,
  bool includeSeries = false,
  String? originalFilename,
  String? fullTitle,
  String? documentTitle,
}) => volumeDisplayName(
  LibraryEntry(
    series: Series(id: _seriesId, title: '海贼王', originalTitle: 'ONE PIECE'),
    publication: Publication(
      id: const PublicationId('test-volume'),
      seriesId: _seriesId,
      title: title,
      fullTitle: fullTitle,
      number: number,
      hasDisplayTitle: hasDisplayTitle,
    ),
    document: Document(
      id: const DocumentId('test-document'),
      format: DocumentFormat.pdf,
      pageCount: 12,
      title: documentTitle,
      originalFilename: originalFilename,
    ),
  ),
  includeSeries: includeSeries,
  includeVolumeTitle: true,
);
