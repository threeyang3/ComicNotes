import 'dart:io';

import 'package:comicnotes_ipad/comicnotes_ipad.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

bool get usesAndroidDocuments => !kIsWeb && Platform.isAndroid;

bool get usesMobileFileTransfer =>
    usesAndroidDocuments ||
    (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

const androidFileTransfer = IPadFileTransfer(
  channel: MethodChannel('comicnotes/android-files'),
);

IPadFileTransfer get mobileFileTransfer =>
    usesAndroidDocuments ? androidFileTransfer : const IPadFileTransfer();

Future<Directory> createMobileTransferStage(String prefix) async {
  final directory = usesAndroidDocuments
      ? await getTemporaryDirectory()
      : Directory.systemTemp;
  return directory.createTemp(prefix);
}
