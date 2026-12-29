import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_source_quark/comicnotes_source_quark.dart';
import '../../platform/ipad_original_files.dart';
import '../documents/document_capabilities.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';

bool isCatalogContentChanged(Object error) =>
    error is CatalogContentChangedException ||
    error is ComicDocumentFingerprintMismatch;

String sourceMessage(Object error) {
  if (error is CatalogException) return error.message;
  if (error is CatalogContentChangedException) return error.message;
  if (error is DocumentCapabilityException) return error.message;
  if (error is AccountException) {
    return switch (error.problem) {
      AccountProblem.needsReauth => tr('需要重新授权，请打开账号管理。'),
      AccountProblem.repairRequired => tr('无法确认续期结果，请在账号管理更新授权。'),
      AccountProblem.configurationRequired => tr('开发授权配置缺失，请检查启动配置。'),
      AccountProblem.locked => tr('Keychain 已锁定，请解锁后重试。'),
      AccountProblem.denied => tr('Keychain 或账号访问被拒绝，请检查账号状态。'),
      AccountProblem.offline => tr('网络离线，请重试。'),
      AccountProblem.timeout => tr('请求超时，请重试。'),
      AccountProblem.cancelled => tr('操作已取消。'),
      _ => tr('账号暂不可用，请打开账号管理处理。'),
    };
  }
  if (error is SourceException) {
    if (error.cause case final IPadOriginalFileException original) {
      return original.message;
    }
    if (identical(error, WebDavStorageSource.directoryLimit)) {
      return tr('坚果云目录达到单次读取上限，请拆分成子文件夹后重试。');
    }
    if (QuarkStorageSource.isOriginalDownloadTooLarge(error)) {
      return QuarkStorageSource.originalDownloadTooLarge.message;
    }
    return switch (error.kind) {
      SourceErrorKind.cancelled => tr('操作已取消，来源会话可能已改变。'),
      SourceErrorKind.offline => tr('网络离线，目录和资料保留，请重试。'),
      SourceErrorKind.timeout => tr('请求超时，请重试。'),
      SourceErrorKind.notFound => tr('文件或来源不存在，资料仍保留。'),
      SourceErrorKind.forbidden => tr('当前文件无访问权限。'),
      SourceErrorKind.originalUnavailable => tr('当前来源限制访问此文件的原件。'),
      SourceErrorKind.unauthorized => tr('需要重新授权，请打开账号管理。'),
      SourceErrorKind.integrity => tr('文件内容已改变或校验失败，原阅读记录仍保留。'),
      SourceErrorKind.rangeUnsupported => tr('此文件暂时无法在线读取。可从书库尝试下载整本后阅读。'),
      _ => tr('来源暂不可用或未能完整加载，请检查账号状态后重试。'),
    };
  }
  if (error is ComicDocumentFingerprintMismatch) {
    return tr('文件版本已改变，原资料保留，不能覆盖。');
  }
  if (error is ComicDocumentException) return tr('无法读取文档，文件可能损坏、格式不受支持或内容已改变。');
  if (error is RemoteImportException) {
    return switch (error.code) {
      'versionChanged' => tr('文件版本已改变，请刷新目录；原资料保留。'),
      'preparationChanged' => tr('当前阅读副本已改变，请重新打开；原资料保留。'),
      'ambiguous' => tr('资料库中有多个匹配，需人工处理，未修改资料。'),
      'seriesMissing' => tr('所选系列已不存在，请重新选择。'),
      'unsupported' => tr('请选择 CBZ、EPUB、MOBI 或 PDF。'),
      _ => tr('添加未完成，请检查输入后重试。'),
    };
  }
  return tr('操作未完成，请重试；资料未被自动删除。');
}
