import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

/// Reading and offline download capabilities for the installed host.
class DocumentCapabilities {
  const DocumentCapabilities._({required this.pdf});
  static const all = DocumentCapabilities._(pdf: true);
  static const withoutPdf = DocumentCapabilities._(pdf: false);
  static String get pdfUnavailable => tr('当前设备不支持 PDF 阅读和离线下载。');
  final bool pdf;

  bool supports(DocumentFormat format) => format != DocumentFormat.pdf || pdf;
  String? unavailableReason(DocumentFormat format) =>
      supports(format) ? null : pdfUnavailable;
  String get sourceDescription => pdf
      ? tr(
          'CBZ、EPUB 和新入库的 PDF 可分段读取；文字 EPUB 按章节加载。MOBI 和旧版 PDF 可能需要整本缓存。均可下载离线副本。',
        )
      : trf('CBZ、EPUB 按需读取；MOBI 打开需完整校验。支持下载离线副本。{pdfUnavailable}', {
          'pdfUnavailable': pdfUnavailable,
        });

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
