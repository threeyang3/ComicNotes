import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:test/test.dart';

void main() {
  test('registers sources and rejects duplicate ids', () {
    const source = LocalStorageSource();
    final registry = SourceRegistry([source]);

    expect(registry.require(source.id), same(source));
    expect(() => registry.register(source), throwsStateError);
  });

  test('unknown sources return a typed unavailable error', () {
    final registry = SourceRegistry();

    expect(
      () => registry.require(const SourceId('missing')),
      throwsA(
        isA<SourceException>().having(
          (error) => error.kind,
          'kind',
          SourceErrorKind.unavailable,
        ),
      ),
    );
  });
}
