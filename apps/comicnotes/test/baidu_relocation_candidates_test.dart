import 'package:comicnotes/features/discovery/discovery_store.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('uses only plausible Baidu files in the original account index', () {
    final database = sqlite3.openInMemory();
    final catalog = SqliteLibraryCatalog(database);
    addTearDown(catalog.close);
    final store = DiscoveryStore(database);
    const account = SourceId('baidu-a');
    final primary = store.add(account.value, 'dir:/漫画', '漫画');
    final overlap = store.add(account.value, 'dir:/漫画/存档', '存档');
    final other = store.add('baidu-b', 'dir:/漫画', '另一个账号');
    final old = BaiduLocator.file('11');
    final file = BaiduLocator.file('22');
    final renamed = BaiduLocator.file('33');
    final document = Document(
      id: const DocumentId('existing'),
      format: DocumentFormat.cbz,
      title: '手动修改后的书名',
      pageCount: 2,
    );

    void index(
      ComicRoot root,
      SourceLocator locator,
      String name, {
      String state = 'pending',
      int? size,
      String? revision,
      String lastSeenAt = '2026-11-07T00:00:00Z',
    }) {
      store.saveItem(root.id, {
        'locator': locator.value,
        'name': name,
        'parent': '/漫画',
        'state': state,
        'size': size,
        'revision': revision,
        'lastSeenAt': lastSeenAt,
      });
    }

    index(primary, old, '原文件.cbz', state: 'missing', size: 100);
    index(primary, file, '原文件.CBZ', size: 90);
    index(
      overlap,
      file,
      '旧名字.cbz',
      size: 100,
      lastSeenAt: '2026-11-06T00:00:00Z',
    );
    index(primary, renamed, '改名.cbz', size: 100, revision: 'stale');
    index(primary, BaiduLocator.file('44'), '原文件.pdf', size: 100);
    index(primary, BaiduLocator.file('55'), '无关.cbz', size: 200);
    index(primary, BaiduLocator.file('66'), '原文件.cbz', state: 'missing');
    index(primary, BaiduLocator.file('77'), '原文件.cbz', state: 'excluded');
    index(primary, SourceLocator('file:not-a-baidu-id'), '原文件.cbz');
    index(other, BaiduLocator.file('88'), '原文件.cbz', size: 100);

    final candidates = store.baiduRelocationCandidates(account, old, document);
    expect(candidates.map((candidate) => candidate.locator), [file, renamed]);
    expect(candidates.first.name, '原文件.CBZ');
    expect(candidates.first.path, '/漫画/原文件.CBZ');
    expect(candidates.last.size, isNull);
    expect(candidates.last.revision, isNull);
  });
}
