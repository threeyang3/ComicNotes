import 'package:comicnotes_source_baidu/src/baidu_read_budget.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test(
    'C12 nested retry layers share one total request and refresh budget',
    () async {
      await BaiduReadBudget.run(() async {
        final budget = BaiduReadBudget.current!;
        budget.refresh();
        await BaiduReadBudget.run(() async {
          expect(BaiduReadBudget.current, same(budget));
          expect(budget.refresh, throwsA(isA<SourceException>()));
          budget.link();
          expect(budget.link, throwsA(isA<SourceException>()));
          for (var i = 0; i < 5; i++) {
            budget.request();
          }
          expect(budget.request, throwsA(isA<SourceException>()));
        });
      });
      expect(BaiduReadBudget.current, isNull);
    },
  );
}
