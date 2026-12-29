import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/foundation.dart';

import '../features/catalogs/online_catalog_service.dart';
import '../platform/keychain_credential_store.dart';
import 'app_dependencies_base.dart' as base;
import 'startup_progress.dart';
export 'app_dependencies_base.dart' hide openAppDependencies;

/// Attach additional catalog sources to the library.
Future<base.AppDependencies> openAppDependencies({
  Directory? isolatedTestDirectory,
  bool enableICloudDriveSyncForTesting = false,
  bool iPhone = false,
  ValueChanged<OfflineRecoveryProgress>? onOfflineRecovery,
  ValueChanged<StartupProgress>? onProgress,
}) async {
  final dependencies = await base.openAppDependencies(
    isolatedTestDirectory: isolatedTestDirectory,
    enableICloudDriveSyncForTesting: enableICloudDriveSyncForTesting,
    iPhone: iPhone,
    onOfflineRecovery: onOfflineRecovery,
    onProgress: onProgress,
  );
  onProgress?.call(const StartupProgress(StartupStage.connectingCatalogs));
  final catalog = dependencies.catalog;
  if (catalog is SqliteLibraryCatalog) {
    const credentials = KeychainCredentialStore();
    final manjianAccount = dependencies.manjianAccount;
    final online = OnlineCatalogService(
      catalog: catalog,
      documents: SqliteDocumentStore(dependencies.database),
      registry: dependencies.sources.registry,
      opener: dependencies.openDocument,
      downloadQueue: dependencies.downloadQueue,
      readSecret: credentials.readSecret,
      writeSecret: credentials.writeSecret,
      deleteSecret: credentials.delete,
      readManjianBearerToken: () => manjianAccount?.sessionToken,
    )..attach();
    if (manjianAccount != null) {
      void syncCloudCatalog() {
        online.syncBuiltinCloudConnection(
          signedIn: manjianAccount.signedIn,
          origin: manjianAccount.origin,
        );
      }

      syncCloudCatalog();
      manjianAccount.addListener(syncCloudCatalog);
    }
    dependencies.preparations.covers?.loadCatalogCover = online.loadCloudCover;
    dependencies.preparations
      ..isCatalogDocument = online.ownsDocument
      ..openCatalogDocument = online.open;
  }
  return dependencies;
}
