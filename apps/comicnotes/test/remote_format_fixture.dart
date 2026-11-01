import 'dart:convert';
import 'dart:typed_data';
import 'dart:math';
import 'package:archive/archive.dart';

List<int> epubFixture({
  bool text = false,
  String? imagePath,
  bool sequence = false,
}) {
  final files = <String, List<int>>{};
  void add(String path, String value) => files[path] = utf8.encode(value);
  add('mimetype', 'application/epub+zip');
  add(
    'META-INF/container.xml',
    '<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>',
  );
  add(
    'OPS/book.opf',
    '''<package><metadata><meta property="rendition:layout">pre-paginated</meta></metadata>
  <manifest>
  <item id="one" href="pages/one.xhtml" media-type="application/xhtml+xml"/>
  <item id="two" href="pages/two.xhtml" media-type="application/xhtml+xml"/>
  <item id="img1" href="images/a.jpg" media-type="image/jpeg"/>
  <item id="img2" href="images/z.jpg" media-type="image/jpeg"/>
  <item id="cover" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/>
  </manifest><spine page-progression-direction="rtl"><itemref idref="two"/><itemref idref="one"/></spine></package>''',
  );
  add(
    'OPS/pages/one.xhtml',
    '<html><body><img src="../images/a.jpg"/></body></html>',
  );
  add(
    'OPS/pages/two.xhtml',
    '<html><body>${text ? '<p>Do not lose this text</p>' : ''}<img src="${imagePath ?? '../images/z.jpg'}"/></body></html>',
  );
  if (sequence) {
    add(
      'OPS/pages/two.xhtml',
      '<html><body><p><img src="../images/z.jpg"/></p><p><img src="../images/a.jpg"/></p></body></html>',
    );
  }
  files['OPS/images/a.jpg'] = [10, 11];
  files['OPS/images/z.jpg'] = [20, 21];
  files['OPS/images/cover.jpg'] = [99, 98];
  // Unreferenced incompressible data proves indexing does not fetch the book.
  final random = Random(37);
  files['OPS/unused.bin'] = List.generate(
    2 * 1024 * 1024,
    (_) => random.nextInt(256),
  );
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  return ZipEncoder().encode(archive);
}

Uint8List mobiFixture({bool encrypted = false, bool text = false}) {
  final body = ascii.encode(
    '<html><body>${text ? 'text must not disappear' : ''}<img recindex="2"/><img recindex="1"/></body></html>',
  );
  final first = Uint8List(156);
  final view = ByteData.sublistView(first);
  view.setUint16(0, 1);
  view.setUint32(4, body.length);
  view.setUint16(8, 1);
  view.setUint16(12, encrypted ? 1 : 0);
  first.setRange(16, 20, ascii.encode('MOBI'));
  view.setUint32(20, 116);
  view.setUint32(28, 65001);
  view.setUint32(36, 6);
  view.setUint32(108, 2);
  view.setUint32(128, 64);
  first.setRange(132, 136, ascii.encode('EXTH'));
  view.setUint32(136, 24);
  view.setUint32(140, 1);
  view.setUint32(144, 201);
  view.setUint32(148, 12);
  view.setUint32(152, 2);
  final records = <List<int>>[
    first,
    body,
    [255, 216, 255, 1],
    [255, 216, 255, 2],
    [255, 216, 255, 3],
  ];
  final header = Uint8List(78 + records.length * 8);
  header.setRange(60, 68, ascii.encode('BOOKMOBI'));
  final h = ByteData.sublistView(header);
  h.setUint16(76, records.length);
  var offset = header.length;
  for (var i = 0; i < records.length; i++) {
    h.setUint32(78 + i * 8, offset);
    offset += records[i].length;
  }
  return Uint8List.fromList([
    ...header,
    for (final record in records) ...record,
  ]);
}
