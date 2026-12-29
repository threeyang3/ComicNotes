import 'dart:async';

import 'package:comicnotes/app/account_controller.dart';
import 'package:comicnotes/features/accounts/account_sheet.dart';
import 'package:comicnotes/features/accounts/cloud_account_form.dart';
import 'package:comicnotes/features/accounts/cloud_accounts.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_l10n/comicnotes_l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  (AccountController, SqliteSourceAccountStore) createAccounts() {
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
    return (accounts, records);
  }

  test('native account buttons update labels without changing action IDs', () {
    final original = AppLocale.current;
    addTearDown(() => AppLocale.current = original);
    final (accounts, _) = createAccounts();
    final draft = CloudAccountDraft(CloudSourceKind.quark)..edit(null);
    Object? cancelLabel() {
      final row = draft
          .nativeItems(accounts.cloud)
          .singleWhere((item) => item['type'] == 'buttonRow');
      final buttons = row['buttons'] as List<Map<String, Object?>>;
      return buttons.singleWhere(
        (item) => item['id'] == 'cloud:cancel',
      )['label'];
    }

    AppLocale.current = AppLanguage.ja;
    expect(cancelLabel(), 'キャンセル');
    AppLocale.current = AppLanguage.zh;
    expect(cancelLabel(), '取消');
  });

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
        final (accounts, records) = createAccounts();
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
        expect((await opened.future).arguments, {
          'language': 'zh',
          'confirmAccount': 'true',
        });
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
