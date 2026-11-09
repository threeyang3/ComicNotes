import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _items = [
  DropdownMenuItem(value: 'A', child: Text('Alpha')),
  DropdownMenuItem(value: 'B', child: Text('Beta')),
];

Widget _app(Widget child) => MaterialApp(
  theme: CNTheme.light(),
  home: Scaffold(
    body: Center(child: SizedBox(width: 300, child: child)),
  ),
);

void main() {
  final platforms = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.linux,
  });

  testWidgets(
    'parent changes A to B to null with the same key update display and saved value',
    (tester) async {
      final initial = ValueNotifier<String?>('A');
      addTearDown(initial.dispose);
      final form = GlobalKey<FormState>();
      final changes = <String?>[];
      String? saved;
      await tester.pumpWidget(
        _app(
          ValueListenableBuilder<String?>(
            valueListenable: initial,
            builder: (context, value, _) => Form(
              key: form,
              child: CNDropdownButtonFormField<String>(
                key: const ValueKey('work'),
                initialValue: value,
                items: _items,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Work',
                  hintText: 'Choose a work',
                ),
                validator: (value) => value == null ? 'Work is required' : null,
                onSaved: (value) => saved = value,
                onChanged: changes.add,
              ),
            ),
          ),
        ),
      );
      expect(
        find.byWidgetPredicate((widget) => widget is FormField<String>),
        findsOneWidget,
      );
      expect(find.text('Alpha').hitTestable(), findsOneWidget);
      form.currentState!.save();
      expect(saved, 'A');

      initial.value = 'B';
      await tester.pumpAndSettle();
      expect(find.text('Beta').hitTestable(), findsOneWidget);
      form.currentState!.save();
      expect(saved, 'B');

      initial.value = null;
      await tester.pumpAndSettle();
      expect(find.text('Choose a work'), findsOneWidget);
      form.currentState!.save();
      expect(saved, isNull);
      expect(changes, isEmpty);
      expect(form.currentState!.validate(), isFalse);
      await tester.pump();
      expect(find.text('Work is required'), findsOneWidget);
    },
    variant: platforms,
  );

  testWidgets(
    'disabled fields keep a selected value and show disabledHint only when empty',
    (tester) async {
      final initial = ValueNotifier<String?>('A');
      addTearDown(initial.dispose);
      await tester.pumpWidget(
        _app(
          ValueListenableBuilder<String?>(
            valueListenable: initial,
            builder: (context, value, _) => CNDropdownButtonFormField<String>(
              initialValue: value,
              items: _items,
              isExpanded: true,
              decoration: const InputDecoration(hintText: 'Choose a work'),
              disabledHint: const Text('Unavailable'),
              onChanged: null,
            ),
          ),
        ),
      );
      expect(find.text('Alpha'), findsOneWidget);
      expect(find.text('Unavailable'), findsNothing);

      initial.value = null;
      await tester.pumpAndSettle();
      expect(find.text('Unavailable'), findsOneWidget);
    },
    variant: platforms,
  );

  testWidgets(
    'selection and Form reset notify once each and reset clears validation',
    (tester) async {
      const menu = MethodChannel('comicnotes/context-menu');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        menu,
        (_) async => 1,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          menu,
          null,
        ),
      );
      final form = GlobalKey<FormState>();
      final changes = <String?>[];
      String? stored = 'A';
      await tester.pumpWidget(
        _app(
          Form(
            key: form,
            child: CNDropdownButtonFormField<String>(
              initialValue: 'A',
              items: _items,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Work'),
              validator: (value) => value == 'B' ? 'Beta is unavailable' : null,
              onChanged: (value) {
                stored = value;
                changes.add(value);
              },
            ),
          ),
        ),
      );
      await tester.tap(find.byType(CNDropdownButton<String>));
      await tester.pumpAndSettle();
      if (defaultTargetPlatform != TargetPlatform.macOS) {
        await tester.tap(find.text('Beta').last);
        await tester.pumpAndSettle();
      }
      expect(find.text('Beta').hitTestable(), findsOneWidget);
      expect(stored, 'B');
      expect(changes, ['B']);
      expect(form.currentState!.validate(), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('Beta is unavailable'), findsOneWidget);

      form.currentState!.reset();
      await tester.pumpAndSettle();
      expect(find.text('Alpha').hitTestable(), findsOneWidget);
      expect(stored, 'A');
      expect(changes, ['B', 'A']);
      expect(find.text('Beta is unavailable'), findsNothing);
      expect(form.currentState!.validate(), isTrue);
      expect(
        find.byWidgetPredicate((widget) => widget is FormField<String>),
        findsOneWidget,
      );
    },
    variant: platforms,
  );
}
