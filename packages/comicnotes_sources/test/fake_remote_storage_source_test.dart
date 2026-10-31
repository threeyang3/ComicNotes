import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:test/test.dart';

void main() {
  test('supports short reads and exact reads', () async {
    final source = FakeRemoteStorageSource(maxBytesPerRead: 2);
    final locator = SourceLocator('/books/sample.cbz');
    source.addFile(locator, [1, 2, 3, 4, 5]);
    final data = await source.openRandomAccess(locator);
    addTearDown(data.close);

    expect(await data.read(0, 5), [1, 2]);
    expect(await data.readExact(0, 5), [1, 2, 3, 4, 5]);
    expect(source.requestCount, 4);
    expect(source.bytesRead, 7);
  });

  test('reports offline with a typed source error', () async {
    final source = FakeRemoteStorageSource(offline: true);
    final locator = SourceLocator('/books/sample.cbz');
    source.addFile(locator, [1, 2, 3]);

    await expectLater(
      source.openRandomAccess(locator),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.offline,
        ),
      ),
    );
  });

  test('observes cancellation during simulated latency', () async {
    final source = FakeRemoteStorageSource(
      latency: const Duration(milliseconds: 60),
    );
    final locator = SourceLocator('/books/sample.cbz');
    source.addFile(locator, [1, 2, 3]);
    final data = await source.openRandomAccess(locator);
    addTearDown(data.close);
    final cancellable = data as CancellableRandomAccessDataSource;
    final controller = CancellationController();

    final read = cancellable.readCancellable(
      0,
      3,
      cancellation: controller.token,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    controller.cancel();

    await expectLater(
      read,
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.cancelled,
        ),
      ),
    );
  });
}
