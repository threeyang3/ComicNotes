import 'dart:io';

import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';

Future<XFile?> pickArtworkFile(String confirmButtonText) async {
  if (Platform.isAndroid) {
    try {
      final bytes = await const MethodChannel(
        'comicnotes/file-access',
      ).invokeMethod<Uint8List>('pickArtwork');
      return bytes == null ? null : XFile.fromData(bytes);
    } on PlatformException catch (error) {
      if (error.code == 'image_too_large') {
        throw FormatException(tr('请选取不超过 40 MB 的图片。'));
      }
      rethrow;
    }
  }
  return openFile(
    confirmButtonText: confirmButtonText,
    acceptedTypeGroups: [
      XTypeGroup(
        label: tr('图片'),
        uniformTypeIdentifiers: const [
          'public.png',
          'public.jpeg',
          'org.webmproject.webp',
        ],
        extensions: const ['png', 'jpg', 'jpeg', 'webp'],
      ),
    ],
  );
}
