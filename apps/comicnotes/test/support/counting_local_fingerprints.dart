import 'package:comicnotes_documents/comicnotes_documents.dart';

class CountingLocalFingerprints extends LocalFileFingerprintCache {
  CountingLocalFingerprints(super.directory);

  int hashes = 0;

  @override
  Future<String> sha256For(
    LocalFileDataSource source,
    Future<String> Function() compute,
  ) => super.sha256For(source, () {
    hashes++;
    return compute();
  });
}
