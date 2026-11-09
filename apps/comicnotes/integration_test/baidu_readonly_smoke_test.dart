// Explicitly authorized, opt-in native smoke. Never part of automatic CI.
// Credentials live in private workspace input, never in defines or logs.
import 'dart:convert';
import 'dart:io';
import 'package:comicnotes/app/app_dependencies.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes/platform/keychain_credential_store.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:comicnotes_source_baidu/comicnotes_source_baidu.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:flutter/material.dart';
import 'package:comicnotes_design/comicnotes_design.dart';
import 'package:comicnotes_reader/comicnotes_reader.dart';
import 'package:comicnotes/features/sources/sources_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/acceptance_workspace.dart';

const _authProfile = 'f3d-readonly-smoke';

Future<Map<String, dynamic>> readBaiduSmokeInput(File input) async {
  try {
    return jsonDecode(await input.readAsString()) as Map<String, dynamic>;
  } on FormatException {
    throw const FormatException('Invalid Baidu smoke input JSON');
  }
}

Future<void> _deleteTestCredentials(
  File database,
  KeychainCredentialStore secure,
) async {
  if (!await database.exists()) return;
  final db = sqlite3.open(database.path, mode: OpenMode.readOnly);
  try {
    // A stopped first phase may have created the file without its schema.
    if (db
        .select(
          "SELECT 1 FROM sqlite_schema WHERE type='table' AND name='source_accounts'",
        )
        .isEmpty) {
      return;
    }
    for (final row in db.select(
      'SELECT credential_ref FROM source_accounts WHERE provider=? AND auth_profile_id=?',
      ['baidu', _authProfile],
    )) {
      final reference = row['credential_ref'] as String;
      if (reference.startsWith('comicnotes/baidu/$_authProfile/')) {
        await secure.delete(reference);
      }
    }
  } finally {
    db.dispose();
  }
}

class Meter implements BaiduHttpTransport, BaiduDownloadHttpTransport {
  final inner = HttpBaiduHttpTransport();
  int bytes = 0, ranges = 0, jsonRequests = 0;
  int downloadBytes = 0, downloads = 0;
  int ceiling = 8 * 1024 * 1024;
  @override
  Future<BaiduHttpResponse> getJson(
    Uri uri, {
    Map<String, String> headers = const {},
    CancellationToken? cancellation,
  }) {
    jsonRequests++;
    return inner.getJson(uri, headers: headers, cancellation: cancellation);
  }

  @override
  Future<BaiduHttpResponse> getRange(
    Uri uri, {
    required Map<String, String> headers,
    required int maxBytes,
    CancellationToken? cancellation,
  }) async {
    // Reserve before network access, including failures. Never fetch the book.
    if (maxBytes > ceiling) throw StateError('Smoke byte budget reached');
    ceiling -= maxBytes;
    final response = await inner.getRange(
      uri,
      headers: headers,
      maxBytes: maxBytes,
      cancellation: cancellation,
    );
    bytes += response.body.length;
    ranges++;
    expect(response.statusCode, 206);
    return response;
  }

  @override
  Stream<List<int>> streamDownload(
    Uri uri, {
    required int expectedLength,
    CancellationToken? cancellation,
  }) async* {
    if (expectedLength > ceiling) throw StateError('Smoke byte budget reached');
    ceiling -= expectedLength;
    downloads++;
    await for (final chunk in inner.streamDownload(
      uri,
      expectedLength: expectedLength,
      cancellation: cancellation,
    )) {
      downloadBytes += chunk.length;
      yield chunk;
    }
  }

  Map<String, int> snapshot() => {
    'range_bytes': bytes,
    'range_requests': ranges,
    'json_requests': jsonRequests,
    'download_bytes': downloadBytes,
    'download_requests': downloads,
  };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const phase = String.fromEnvironment('F3D_REAL_PHASE');
  testWidgets(
    'authorized real read-only Baidu smoke',
    (tester) async {
      expect(['import', 'restart', 'cleanup'], contains(phase));
      final root = await acceptanceWorkspace();
      final input = File('${root.path}/input.json');
      final database = File('${root.path}/library.sqlite');
      const secure = KeychainCredentialStore();
      if (phase == 'cleanup') {
        try {
          await _deleteTestCredentials(database, secure);
        } finally {
          if (await input.exists()) await input.delete();
        }
        return;
      }
      final db = sqlite3.open(
        database.path,
        mode: phase == 'import' ? OpenMode.readWriteCreate : OpenMode.readWrite,
      );
      final catalog = SqliteLibraryCatalog(db);
      final records = SqliteSourceAccountStore(db);
      final registry = SourceRegistry();
      final meter = Meter();
      final adapters = <BaiduNetdiskStorageSource>[];
      addTearDown(() {
        meter.inner.dispose();
        for (final a in adapters) {
          a.dispose();
        }
        db.dispose();
      });
      final accounts = SourceAccounts(
        records: records,
        credentials: secure,
        registry: registry,
        factory: (record, bundle, session, save, repair) {
          // Reuse an already-authorized access token. This smoke does not rotate
          // tokens or claim coverage of the production OAuth refresh exchange.
          final source = BaiduNetdiskStorageSource(
            id: record.id,
            credentials: StaticBaiduCredentialProvider(bundle.accessToken),
            transport: meter,
          );
          adapters.add(source);
          return AccountRuntime(
            SessionStorageSource(source, session),
            source.dispose,
          );
        },
      );
      final reportFile = File('${root.path}/$phase.json');
      final report = <String, Object?>{'phase': phase, 'pid': pid};
      try {
        final config = await readBaiduSmokeInput(input);
        final size = config['size'] as int;
        if (phase == 'import') {
          expect(records.all(), isEmpty);
          final token = config['token'] as Map<String, dynamic>;
          final response = await meter.getJson(
            Uri.https('pan.baidu.com', '/rest/2.0/xpan/nas', {
              'method': 'uinfo',
              'access_token': token['access_token'] as String,
            }),
          );
          final Map<String, dynamic> identity;
          try {
            identity =
                jsonDecode(utf8.decode(response.body)) as Map<String, dynamic>;
          } on FormatException {
            throw const FormatException('Invalid Baidu identity response');
          }
          expect(identity['errno'] as int?, 0);
          final now = DateTime.now().toUtc();
          await accounts.connect(
            provider: 'baidu',
            name: 'Read-only smoke',
            bundle: CredentialBundle(
              accessToken: token['access_token'] as String,
              refreshToken: token['refresh_token'] as String,
              receivedAt: now,
              expiresAt: now.add(const Duration(minutes: 30)),
              scope: 'existing-token-smoke',
              accountId: identity['uk'].toString(),
              authProfileId: _authProfile,
              revision: 1,
            ),
            operation: CancellationController().token,
          );
        } else {
          await accounts.restore();
        }
        final account = records.all().single;
        expect(registry.contains(account.id), isTrue);
        final descriptor = BrowseSourceInfo(
          account.id,
          'Read-only smoke',
          BaiduLocator.directory(config['directory'] as String),
          'configured',
        );
        final browser = SourcesController(
          registry: registry,
          catalog: catalog,
          importer: AddRemotePublication(
            catalog: catalog,
            validateFirstPage: validatePageImage,
          ),
          describeSources: () => [descriptor],
        );
        addTearDown(browser.dispose);
        await browser.select(descriptor);
        expect(browser.state, DirectoryState.ready);
        expect(meter.bytes, 0);
        final candidate = browser.entries.singleWhere(
          (e) => e.locator == BaiduLocator.file(config['fsid'] as String),
        );
        expect(candidate.size, size);
        report['directory_entries'] = browser.entries.length;
        report['archive_bytes'] = size;
        report['browse'] = meter.snapshot();
        if (phase == 'import') {
          final imported = await browser.add(
            candidate,
            title: 'Read-only smoke volume',
            newSeriesTitle: 'F3D real validation',
          );
          expect(imported, isNotNull, reason: browser.error);
          expect(imported!.created, isTrue);
        } else {
          expect(browser.existing(candidate), isNotNull);
        }
        report['after_import'] = meter.snapshot();
        if (phase == 'restart') {
          await tester.pumpWidget(
            MaterialApp(
              theme: CNTheme.dark(),
              home: Scaffold(
                body: SourcesScreen(controller: browser, onShow: (_) {}),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('在书库显示'),
            250,
            scrollable: find.descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            ),
          );
          expect(find.textContaining('已入库'), findsWidgets);
          expect(tester.takeException(), isNull);
          report['sources_ui'] = true;
        }
        final entry = catalog.entries.single;
        final store = SqliteDocumentStore(db);
        final document = await OpenDocumentUseCase(
          documents: store,
          replicas: store,
          pageMaps: catalog,
          sources: registry,
        ).execute(entry.document.id);
        var readerOwnsDocument = false;
        try {
          expect(document.pageCount, greaterThan(1));
          final page = phase == 'import' ? 1 : entry.progress!.pageIndex;
          await validatePageImage(await document.readPage(page));
          if (phase == 'import') {
            await validatePageImage(await document.readPage(0));
            catalog.updateProgress(
              DocumentProgress(
                documentId: entry.document.id,
                pageId: document.documentPages[page].id,
                pageIndex: page,
                updatedAt: DateTime.now().toUtc(),
              ),
            );
          } else {
            final first = jsonDecode(
              await File('${root.path}/import.json').readAsString(),
            );
            expect(first['source_id'], account.id.value);
            expect(first['document_id'], entry.document.id.value);
            expect(first['page_id'], document.documentPages[page].id.value);
            expect(first['pid'], isNot(pid));
            expect(entry.progress!.pageId, document.documentPages[page].id);
          }
          if (phase == 'restart') {
            await tester.pumpWidget(
              MaterialApp(
                theme: CNTheme.dark(),
                home: ComicReaderScreen(document: document, initialPage: page),
              ),
            );
            readerOwnsDocument = true;
            await tester.pumpAndSettle(const Duration(milliseconds: 100));
            final images = tester.elementList(find.byType(Image)).toList();
            expect(images, isNotEmpty);
            for (final element in images) {
              Object? failure;
              await precacheImage(
                (element.widget as Image).image,
                element,
                onError: (e, _) => failure = e,
              ).timeout(const Duration(seconds: 10));
              expect(failure, isNull);
            }
            await tester.pumpAndSettle();
            expect(find.byType(CircularProgressIndicator), findsNothing);
            expect(tester.takeException(), isNull);
            report['reader_ui'] = true;
          }
          report.addAll({
            'source_id': account.id.value,
            'document_id': entry.document.id.value,
            'page_id': document.documentPages[page].id.value,
            'page_count': document.pageCount,
            'page_index': page,
            'after_read': meter.snapshot(),
            'passed': true,
          });
        } finally {
          if (readerOwnsDocument) {
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          } else {
            await document.close();
          }
        }
        expect(meter.bytes, lessThan(size ~/ 10));
        await reportFile.writeAsString(jsonEncode(report));
        // Only non-sensitive numeric diagnostics go to the test log.
        debugPrint(
          'F3D_REAL ${jsonEncode({'phase': phase, 'archive_bytes': size, 'after_import': report['after_import'], 'after_read': report['after_read'], 'page_count': report['page_count'], 'passed': true})}',
        );
      } catch (error) {
        report['passed'] = false;
        report['error_type'] = error.runtimeType.toString();
        await reportFile.writeAsString(jsonEncode(report));
        rethrow;
      }
    },
    skip: phase.isEmpty,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
