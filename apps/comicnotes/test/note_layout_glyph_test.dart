import 'package:comicnotes/features/notes/note_layout_glyph.dart';
import 'package:comicnotes/features/settings/app_preferences.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('each view has a distinct descriptive name', () {
    final names = NoteGalleryLayout.values.map(noteLayoutDescription).toList();
    expect(names.toSet(), hasLength(5));
    expect(noteLayoutDescription(NoteGalleryLayout.series), contains('同一作品'));
    expect(noteLayoutDescription(NoteGalleryLayout.list), contains('笔记文字'));
  });

  for (final dark in [false, true]) {
    for (final highContrast in [false, true]) {
      testWidgets(
        'all glyphs fit 16/20/28px with semantic labels ($dark, $highContrast)',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: dark ? CNTheme.dark() : CNTheme.light(),
              home: MediaQuery(
                data: MediaQueryData(highContrast: highContrast),
                child: Scaffold(
                  body: Column(
                    children: [
                      for (final size in [16.0, 20.0, 28.0])
                        Row(
                          children: [
                            for (final layout in NoteGalleryLayout.values)
                              NoteLayoutGlyph(
                                key: ValueKey((layout, size)),
                                layout: layout,
                                size: size,
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          for (final size in [16.0, 20.0, 28.0]) {
            for (final layout in NoteGalleryLayout.values) {
              final glyph = find.byKey(ValueKey((layout, size)));
              expect(tester.getSize(glyph), Size.square(size));
              expect(
                find.descendant(
                  of: glyph,
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is Semantics &&
                        w.properties.image == true &&
                        w.properties.label == noteLayoutDescription(layout),
                  ),
                ),
                findsOneWidget,
              );
            }
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
