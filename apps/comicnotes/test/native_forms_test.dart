import 'package:comicnotes/features/notes/note_editor.dart';
import 'package:comicnotes_annotations/comicnotes_annotations.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('comicnotes/forms');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });
  testWidgets(
    'macOS edits use AppKit and preserve source anchors; cancel returns no changes',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      Map<String, dynamic>? result = {
        'title': '雨夜中的告别',
        'body': '修改后的笔记',
        'tags': '构图，留白,构图',
        'reviewStatus': 'organized',
      };
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return result;
      });
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      final note = Annotation(
        id: 'note',
        documentId: 'doc',
        pageId: 'page',
        pageIndex: 7,
        kind: AnnotationKind.region,
        body: '原文',
        region: NormalizedRect(.1, .2, .8, .9),
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      );
      final edited = (await editNote(context, note))!;
      expect(calls.single.method, 'show');
      expect(calls.single.arguments['title'], '编辑笔记');
      final fields = (calls.single.arguments['fields'] as List).cast<Map>();
      expect(
        fields.singleWhere((field) => field['id'] == 'title')['value'],
        '',
      );
      expect(
        fields.singleWhere((field) => field['id'] == 'reviewStatus')['options'],
        [
          {'value': 'inbox', 'label': '待整理'},
          {'value': 'organized', 'label': '已整理'},
        ],
      );
      expect(edited.title, '雨夜中的告别');
      expect(edited.reviewStatus, AnnotationReviewStatus.organized);
      expect(edited.body, '修改后的笔记');
      expect(edited.tags, ['构图', '留白']);
      expect(edited.id, note.id);
      expect(edited.pageId, note.pageId);
      expect(edited.region!.toJson(), note.region!.toJson());
      result = null;
      expect(await editNote(context, note), isNull);
      expect(find.byType(AlertDialog), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'native confirmation uses destructive system button and cancellation is false',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      var result = 0;
      late MethodCall received;
      messenger.setMockMethodCallHandler(channel, (call) async {
        received = call;
        return result;
      });
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      Future<bool> confirm() => cnConfirm(
        context,
        title: '删除下载？',
        message: '保留笔记',
        confirm: '仅删除下载',
        destructive: true,
      );
      expect(await confirm(), isFalse);
      expect(received.method, 'alert');
      final actions = (received.arguments['actions'] as List).cast<Map>();
      expect(actions.first['cancel'], isTrue);
      expect(actions.last['label'], '仅删除下载');
      expect(actions.last['destructive'], isTrue);
      expect(actions.last['default'], isFalse);
      result = 1;
      expect(await confirm(), isTrue);
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
