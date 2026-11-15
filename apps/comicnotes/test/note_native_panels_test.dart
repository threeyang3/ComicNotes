import 'dart:async';

import 'package:comicnotes/features/notes/note_native_panels.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const panelChannel = MethodChannel('comicnotes/panel');
  const formsChannel = MethodChannel('comicnotes/forms');
  late Completer<String?> closed;
  late List<MethodCall> calls;
  late List<MethodCall> forms;
  Map<String, Object?>? formResult;

  setUp(() {
    closed = Completer<String?>();
    calls = [];
    forms = [];
    formResult = null;
    messenger.setMockMethodCallHandler(panelChannel, (call) async {
      calls.add(call);
      return call.method == 'show' ? closed.future : null;
    });
    messenger.setMockMethodCallHandler(formsChannel, (call) async {
      forms.add(call);
      return formResult;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(panelChannel, null);
    messenger.setMockMethodCallHandler(formsChannel, null);
  });

  Future<void> action(String id, [Object? value]) async {
    final reply = Completer<void>();
    // ignore: deprecated_member_use
    messenger.handlePlatformMessage(
      'comicnotes/panel',
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('action', {'id': id, 'value': value}),
      ),
      (bytes) {
        try {
          const StandardMethodCodec().decodeEnvelope(bytes!);
          reply.complete();
        } catch (error, stack) {
          reply.completeError(error, stack);
        }
      },
    );
    await reply.future;
  }

  List<Map<dynamic, dynamic>> items() =>
      (calls.last.arguments['items'] as List).cast<Map>();
  Map<dynamic, dynamic> item(String id) =>
      items().singleWhere((item) => item['id'] == id);

  const sources = [
    NoteFilterSource(
      id: 'a',
      title: '第一卷',
      pages: [
        NoteFilterPage(id: 'a-0', label: '第 1 页'),
        NoteFilterPage(id: 'a-9', label: '第 10 页'),
      ],
    ),
    NoteFilterSource(
      id: 'b',
      title: '第二卷',
      pages: [NoteFilterPage(id: 'b-7', label: '第 8 页')],
    ),
  ];

  test(
    'native filters update one sheet and keep pages scoped to the source',
    () async {
      final changes = <NoteFilterValues>[];
      final result = showNativeNoteFilters(
        values: const NoteFilterValues(
          scope: 'page',
          reference: 'a',
          page: 'a-9',
          tags: ['留白'],
          reviewStatus: 'inbox',
        ),
        sources: sources,
        recentTags: const [],
        onChanged: changes.add,
        onClear: () => fail('unexpected reset'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls.single.arguments['title'], '筛选笔记');
      expect(calls.single.arguments['glassBackground'], isTrue);
      expect(item('page')['value'], 'a-9');
      await action('reference', 'b');
      expect(changes.single.reference, 'b');
      expect(changes.single.page, 'b-7');
      expect(changes.single.tags, ['留白']);
      expect(changes.single.reviewStatus, 'inbox');
      expect(item('page')['value'], 'b-7');
      expect(item('page')['options'], [
        {'value': 'b-7', 'label': '第 8 页'},
      ]);
      await action('scope', 'series');
      expect(changes.last.scope, 'series');
      expect(changes.last.reference, 'b');
      expect(items().where((item) => item['id'] == 'page'), isEmpty);
      await action('kind', 'region');
      await action('sort', 'readingOrder');
      await action('tagMatch', 'any');
      await action('reviewStatus', 'organized');
      expect(changes.last.kind, 'region');
      expect(changes.last.sort, 'readingOrder');
      expect(changes.last.tagMatch, 'any');
      expect(changes.last.reviewStatus, 'organized');
      expect(item('reviewStatus')['value'], 'organized');
      expect(calls.where((call) => call.method == 'show'), hasLength(1));
      closed.complete(null);
      await result;
    },
  );

  test(
    'filter tag cancellation keeps values and reset delegates search clear',
    () async {
      var resets = 0;
      final changes = <NoteFilterValues>[];
      const original = NoteFilterValues(
        scope: 'volume',
        kind: 'region',
        sort: 'readingOrder',
        tagMatch: 'any',
        reference: 'a',
        page: 'a-9',
        tags: ['原有'],
        reviewStatus: 'organized',
      );
      final result = showNativeNoteFilters(
        values: original,
        sources: sources,
        recentTags: const ['构图', '留白'],
        onChanged: changes.add,
        onClear: () => resets++,
      );
      await Future<void>.delayed(Duration.zero);
      await action('tags');
      expect(changes, isEmpty);
      final field = (forms.single.arguments['fields'] as List).single as Map;
      expect(field['type'], 'tags');
      expect(field['value'], '原有');
      expect(field['suggestions'], ['构图', '留白']);
      formResult = {'tags': '构图，留白, 构图'};
      await action('tags');
      expect(changes.single.tags, ['构图', '留白']);
      expect(changes.single.reviewStatus, 'organized');
      expect(original.tags, ['原有']);
      await action('clear');
      expect(resets, 1);
      expect(changes, hasLength(1));
      expect(item('scope')['value'], 'all');
      expect(item('kind')['value'], 'all');
      expect(item('sort')['value'], 'updatedAt');
      expect(item('tagMatch')['value'], 'all');
      expect(item('reviewStatus')['value'], 'all');
      expect(items().any((item) => item['label'] == '未限定标签'), isTrue);
      closed.complete(null);
      await result;
    },
  );

  test(
    'batch tag sheets preserve cancellation and distinguish replacement',
    () async {
      expect(
        await showNativeBatchNoteTags(
          operation: NoteTagOperation.add,
          count: 3,
          recentTags: const ['构图'],
        ),
        isNull,
      );
      expect(forms.single.arguments['title'], '添加标签');
      expect(forms.single.arguments['message'], contains('3 则笔记'));
      expect(forms.single.arguments['message'], contains('原有标签会保留'));
      formResult = {'tags': '构图，留白,构图'};
      expect(
        await showNativeBatchNoteTags(
          operation: NoteTagOperation.remove,
          count: 3,
          recentTags: const ['构图'],
        ),
        ['构图', '留白'],
      );
      expect(forms.last.arguments['title'], '移除标签');
      expect(forms.last.arguments['destructive'], isFalse);
      formResult = {'tags': ''};
      expect(
        await showNativeBatchNoteTags(
          operation: NoteTagOperation.replace,
          count: 3,
          recentTags: const [],
        ),
        isEmpty,
      );
      expect(forms.last.arguments['destructive'], isTrue);
      expect(forms.last.arguments['message'], contains('留空将清空标签'));
      final field = (forms.last.arguments['fields'] as List).single as Map;
      expect(field['type'], 'tags');
    },
  );
}
