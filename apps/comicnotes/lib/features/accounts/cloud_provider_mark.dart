import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

/// The same service artwork is used in the macOS account panel.
class CloudProviderMark extends StatelessWidget {
  const CloudProviderMark({
    super.key,
    required this.providerId,
    this.size = 22,
  });

  final String? providerId;
  final double size;

  @override
  Widget build(BuildContext context) {
    final Widget mark;
    switch (providerId) {
      case 'baidu' || 'nutstore' || 'onedrive' || 'quark' || '115':
        mark = ClipRRect(
          borderRadius: BorderRadius.circular(size / 4),
          child: Image.asset(
            'assets/cloud_providers/$providerId.png',
            width: size,
            height: size,
          ),
        );
      case 'webdav':
        mark = Icon(CupertinoIcons.tray_full, size: size * .82);
      default:
        mark = Icon(CupertinoIcons.cloud, size: size * .82);
    }
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: Center(child: mark),
      ),
    );
  }
}
