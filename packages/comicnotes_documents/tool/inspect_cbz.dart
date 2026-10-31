import 'package:comicnotes_documents/comicnotes_documents.dart';
import 'package:comicnotes_core/comicnotes_core.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    throw ArgumentError('Usage: dart run tool/inspect_cbz.dart <file.cbz>');
  }
  final document = await CbzDocument.open(
    arguments.single,
    id: DocumentId(generateUuidV4()),
  );
  print('Pages: ${document.pages.length}');
  print('First: ${document.pages.first.name}');
  print('Last: ${document.pages.last.name}');
  final bytes = await document.readPage(0);
  print('First page bytes: ${bytes.length}');
}
