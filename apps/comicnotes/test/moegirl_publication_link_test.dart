import 'package:comicnotes/features/discovery/moegirl_publication_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only preserves normal official Moegirl article links', () {
    final article = Uri.https('zh.moegirl.org.cn', '/间谍过家家');
    expect(parseMoegirlPublicationLink(article.toString()), article);
    expect(
      parseMoegirlPublicationLink(
        'https://zh.moegirl.org.cn/zh-hans/间谍过家家#出版书籍',
      ),
      article.replace(fragment: '出版书籍'),
    );
    expect(
      parseMoegirlPublicationLink(
        'https://zh.moegirl.org.cn/index.php?title=间谍过家家',
      ),
      article,
    );
    expect(
      parseMoegirlPublicationLink('https://mzh.moegirl.org.cn/zh-hans/间谍过家家'),
      article.replace(host: 'mzh.moegirl.org.cn'),
    );
    for (final input in [
      'https://zh.moegirl.org.cn.example.org/间谍过家家',
      'https://mzh.moegirl.org.cn:8080/间谍过家家',
      'https://@zh.moegirl.org.cn/间谍过家家',
      'https://zh.moegirl.org.cn/api.php',
      'https://zh.moegirl.org.cn/Special:Random',
      'https://zh.moegirl.org.cn/间谍过家家?action=edit',
      'https://zh.moegirl.org.cn/',
    ]) {
      expect(parseMoegirlPublicationLink(input), isNull, reason: input);
    }
  });
}
