import 'package:comicnotes_documents/comicnotes_documents.dart';

Future<void> main(List<String> arguments) async {
  if (arguments.length != 1) {
    throw ArgumentError('Usage: dart run tool/inspect_cbz.dart <file.cbz>');
  }
  final document = await CbzDocument.open(arguments.single);
  print('Pages: ${document.pages.length}');
  print('First: ${document.pages.first.name}');
  print('Last: ${document.pages.last.name}');
  final bytes = await document.readPage(0);
  print('First page bytes: ${bytes.length}');
}
