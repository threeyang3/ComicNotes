import 'package:comicnotes_catalogs/comicnotes_catalogs.dart';
import 'package:test/test.dart';

void main() {
  test('isTrustedBaiduCdnUri only accepts safe HTTPS *.baidupcs.com URLs', () {
    expect(
      CatalogHttpClient.isTrustedBaiduCdnUri(
        Uri.parse('https://nd7.baidupcs.com/file/abc?expires=123&sign=xyz'),
      ),
      isTrue,
    );
    expect(
      CatalogHttpClient.isTrustedBaiduCdnUri(
        Uri.parse('https://bjbgp01.baidupcs.com/file/abc?fin=a.cbz'),
      ),
      isTrue,
    );
    expect(
      CatalogHttpClient.isTrustedBaiduCdnUri(
        Uri.parse('http://nd7.baidupcs.com/file/abc'),
      ),
      isFalse,
    );
    expect(
      CatalogHttpClient.isTrustedBaiduCdnUri(
        Uri.parse('https://nd7.baidupcs.com/file/abc?access_token=secret'),
      ),
      isFalse,
    );
    expect(
      CatalogHttpClient.isTrustedBaiduCdnUri(
        Uri.parse('https://evil.example.com/file/abc'),
      ),
      isFalse,
    );
    expect(
      CatalogHttpClient.isTrustedBaiduCdnUri(
        Uri.parse('https://a.b.baidupcs.com/file/abc'),
      ),
      isFalse,
    );
  });
}
