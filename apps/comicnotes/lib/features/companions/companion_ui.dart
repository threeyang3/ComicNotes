import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';

import 'bounded_companion_source.dart';

const companionProbeNotice = '仅比较大小、页面索引和前两页；不读取整本。';
const companionProbeDetails =
    '每个文件最多读取 8 MiB、文件体积的 25%、64 次请求。'
    '超限或不支持局部读取就停止，不回退整本下载。抽样相符不是整文件一致证明。'
    '修改时间和服务端修订用于防止核验期间换文件；跨位置的时间可以不同。';

String companionUserError(Object error) {
  if (error is CompanionProbeLimitException) return error.toString();
  if (error is SourceException) {
    if (error.kind == SourceErrorKind.rangeUnsupported) {
      return '来源不支持局部读取，已停止；不会改用整本下载。';
    }
    if (error.kind == SourceErrorKind.cancelled) return '已取消，已有数据保持不变。';
    return '来源操作未完成（${error.kind.name}）。请检查授权或网络后重新核对。';
  }
  if (error is StateError) return error.message.toString();
  if (error is FormatException) return error.message;
  return '操作未完成。未覆盖漫画或已有外挂资料；请检查位置权限后重试。';
}

String companionBytes(int bytes) => bytes >= 1024 * 1024
    ? '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MiB'
    : '${(bytes / 1024).toStringAsFixed(1)} KiB';

class CompanionPolicyNotice extends StatelessWidget {
  const CompanionPolicyNotice({super.key});

  @override
  Widget build(BuildContext context) => CNSurfaceCard(
    padding: EdgeInsets.zero,
    child: const ExpansionTile(
      dense: true,
      shape: Border(),
      collapsedShape: Border(),
      leading: CNSystemSymbol(
        'checkmark.shield',
        fallback: CupertinoIcons.checkmark_shield,
        size: 18,
      ),
      title: Text('有界抽样核验'),
      subtitle: Text(companionProbeNotice),
      childrenPadding: EdgeInsets.fromLTRB(16, 0, 16, 14),
      children: [Text(companionProbeDetails)],
    ),
  );
}
