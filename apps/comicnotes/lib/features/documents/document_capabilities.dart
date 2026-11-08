import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';

/// The formats this app can prepare, read and download on the current device.
/// Keep unsupported synced entries in the catalog; only their local actions
/// are unavailable.
class DocumentCapabilities {
  const DocumentCapabilities._({required this.pdf});

  static const all = DocumentCapabilities._(pdf: true);
  static const ipad = DocumentCapabilities._(pdf: false);
  static const ipadPdfUnavailable = 'iPad 暂不支持 PDF 阅读和离线下载。';

  final bool pdf;

  bool supports(DocumentFormat format) => format != DocumentFormat.pdf || pdf;

  String? unavailableReason(DocumentFormat format) => supports(format)
      ? null
      : ipadPdfUnavailable;

  String get sourceDescription => pdf
      ? 'CBZ、图片 EPUB 按需读取；MOBI 打开需完整校验，PDF 首开需缓存整本。均可下载离线副本。'
      : 'CBZ、图片 EPUB 按需读取；MOBI 打开需完整校验。支持下载离线副本。$ipadPdfUnavailable';

  void requireSupported(DocumentFormat format) {
    final reason = unavailableReason(format);
    if (reason != null) throw DocumentCapabilityException(reason);
  }
}

class DocumentCapabilityException extends OfflineException {
  const DocumentCapabilityException(this.message)
    : super('formatUnavailableOnDevice');

  final String message;
}
