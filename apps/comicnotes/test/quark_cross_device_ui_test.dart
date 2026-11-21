import 'dart:async';

import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes/features/accounts/account_sheet.dart';
import 'package:comicnotes/features/accounts/cloud_accounts.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      '$platform exposes Quark login and portable source guidance',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.physicalSize = const Size(1100, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final database = sqlite3.openInMemory();
        addTearDown(database.dispose);
        final records = SqliteSourceAccountStore(database);
        final accounts = AccountController(
          records: records,
          credentials: const KeychainCredentialStore(),
          registry: SourceRegistry(),
          debug: false,
        );
        addTearDown(accounts.dispose);
        const channel = MethodChannel('comicnotes/platform');
        final messenger = tester.binding.defaultBinaryMessenger;
        final opened = Completer<MethodCall>();
        final closed = Completer<bool>();
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'openQuarkAuthorization') {
            opened.complete(call);
            return closed.future;
          }
          throw MissingPluginException();
        });
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

        expect(CloudSourceKind.quark.available, isTrue);
        await tester.pumpWidget(
          MaterialApp(
            home: AccountSheet(model: accounts, cloud: accounts.cloud),
          ),
        );
        final tab = find.byKey(const ValueKey('account-tab-quark'));
        await tester.ensureVisible(tab);
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(find.text('每台设备独立登录'), findsOneWidget);
        await tester.tap(find.text('添加账号'));
        await tester.pumpAndSettle();
        expect(find.textContaining('同一个坚果云同步目录，并登录同一个夸克账号'), findsOneWidget);
        final pin = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == '6 位数字连接密码（选填）',
        );
        await tester.enterText(pin, '246801');
        final connect = find.widgetWithText(FilledButton, '同意并打开夸克登录页');
        await tester.ensureVisible(connect);
        await tester.tap(connect);
        await tester.pump();
        expect((await opened.future).arguments, {'confirmAccount': 'true'});
        closed.complete(false);
        await tester.pumpAndSettle();
        expect(records.all(), isEmpty);
        expect(accounts.cloud.busy, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      },
      skip: !quarkEnabled,
    );
  }
}
