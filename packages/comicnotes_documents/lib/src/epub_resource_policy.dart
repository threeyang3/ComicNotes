part of 'epub_document.dart';

void _checkEpubResourcePath(String path) {
  // No URI decoding here: the native resource bridge decodes path segments once.
  // Exact manifest matching below also prevents aliases into another resource.
  if (path.isEmpty ||
      path.length > 4096 ||
      path.startsWith('/') ||
      path.contains('\\') ||
      path.runes.any((r) => r < 32 || r == 127) ||
      path
          .split('/')
          .any((part) => part.isEmpty || part == '.' || part == '..')) {
    throw const ComicDocumentException('EPUB 资源路径无效。');
  }
}

Future<XmlDocument> _textEpubXml(
  ZipResourceArchive archive,
  String path,
) async => _parseTextEpubXml(await archive.read(path, maxBytes: _epubXmlLimit));

XmlDocument _parseTextEpubXml(Uint8List bytes) {
  final String text;
  final littleEndian =
      bytes.length >= 2 &&
      (bytes[0] == 0xff && bytes[1] == 0xfe ||
          bytes[0] == 0x3c && bytes[1] == 0);
  final bigEndian =
      bytes.length >= 2 &&
      (bytes[0] == 0xfe && bytes[1] == 0xff ||
          bytes[0] == 0 && bytes[1] == 0x3c);
  if (littleEndian || bigEndian) {
    if (bytes.length.isOdd) throw const FormatException('Invalid UTF-16 XML');
    final data = ByteData.sublistView(bytes);
    final offset = bytes[0] == 0xff || bytes[0] == 0xfe ? 2 : 0;
    text = String.fromCharCodes([
      for (var index = offset; index < bytes.length; index += 2)
        data.getUint16(index, littleEndian ? Endian.little : Endian.big),
    ]);
  } else {
    text = utf8.decode(bytes);
  }
  // EPUB is UTF-8/UTF-16 XML. Reject custom entity declarations rather than
  // allowing unbounded expansion or external DTD resolution in later engines.
  if (RegExp(r'<!ENTITY\b', caseSensitive: false).hasMatch(text)) {
    throw const ComicDocumentException('EPUB 使用了不支持的自定义 XML 实体。');
  }
  return XmlDocument.parse(
    text,
    entityMapping: const XmlDefaultEntityMapping.html5(),
  );
}

Uint8List _sanitizeEpubMarkup(Uint8List bytes, {required bool svg}) {
  final xml = _parseTextEpubXml(bytes);
  const forbiddenElements = {
    'script',
    'iframe',
    'frame',
    'frameset',
    'object',
    'embed',
    'base',
    'form',
    'input',
    'button',
    'textarea',
    'select',
    'foreignObject',
  };
  for (final element in xml.descendants.whereType<XmlElement>().toList()) {
    final tag = element.name.local;
    if (forbiddenElements.contains(tag) ||
        tag.toLowerCase() == 'script' ||
        tag == 'meta' && element.getAttribute('http-equiv') != null) {
      element.parent?.children.remove(element);
      continue;
    }
    element.attributes.removeWhere((attribute) {
      final name = attribute.name.local.toLowerCase();
      if (name.startsWith('on') || name == 'srcdoc' || name == 'autofocus')
        return true;
      if (!{
        'href',
        'src',
        'action',
        'formaction',
        'poster',
        'data',
      }.contains(name))
        return false;
      final value = attribute.value.trim().replaceAll(
        RegExp(r'[\x00-\x20]'),
        '',
      );
      final uri = Uri.tryParse(value);
      if (uri == null || uri.hasAuthority || uri.path.startsWith('/'))
        return true;
      // Only inert embedded images/fonts may use data URLs; navigable data
      // documents and scripts are rejected even inside a sandboxed iframe.
      if (uri.scheme == 'data') {
        return !{'src', 'href'}.contains(name) ||
            !RegExp(
              r'^data:(image/(?:png|jpeg|gif|webp)|font/(?:ttf|otf|woff2?));',
              caseSensitive: false,
            ).hasMatch(value);
      }
      return uri.hasScheme;
    });
  }
  // Strip DTD declarations before handing content to a browser XML parser.
  xml.children.removeWhere((node) => node is XmlDoctype);
  if (!svg) {
    final html = xml.rootElement;
    var head = html.childElements
        .where((e) => e.name.local == 'head')
        .firstOrNull;
    if (head == null) {
      head = XmlElement(XmlName('head', html.name.prefix));
      html.children.insert(0, head);
    }
    final csp = XmlElement(XmlName('meta', head.name.prefix), [
      XmlAttribute(XmlName('http-equiv'), 'Content-Security-Policy'),
      XmlAttribute(
        XmlName('content'),
        "default-src 'none'; script-src 'none'; connect-src 'none'; "
        "img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
        "font-src 'self' data:; media-src 'none'; object-src 'none'; "
        "frame-src 'none'; form-action 'none'; base-uri 'self'",
      ),
    ]);
    head.children.insert(0, csp);
  }
  return _encodeTextEpubXml(xml);
}

Uint8List _encodeTextEpubXml(XmlDocument xml) {
  // All served markup is UTF-8, regardless of the archived XML encoding.
  xml.children.removeWhere(
    (node) => node is XmlDoctype || node is XmlDeclaration,
  );
  return Uint8List.fromList(utf8.encode(xml.toXmlString()));
}
