import 'dart:io';

import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_database/comicnotes_database.dart';
import 'package:flutter/foundation.dart';

import '../features/companions/companion_service.dart';
import 'app_dependencies_base.dart' as base;
export 'app_dependencies_base.dart' hide openAppDependencies;

/// Preserve the established startup/backup/account lifecycle unchanged. The
/// companion service is attached to this library only and performs no IO here.
Future<base.AppDependencies> openAppDependencies({
  Directory? isolatedTestDirectory,
  ValueChanged<OfflineRecoveryProgress>? onOfflineRecovery,
}) async {
  final dependencies = await base.openAppDependencies(
    isolatedTestDirectory: isolatedTestDirectory,
    onOfflineRecovery: onOfflineRecovery,
  );
  final catalog = dependencies.catalog;
  if (catalog is SqliteLibraryCatalog) {
    CompanionEnvironment.attach(
      CompanionEnvironment(
        database: dependencies.database,
        catalog: catalog,
        registry: dependencies.sources.registry,
        documents: SqliteDocumentStore(dependencies.database),
        factory: dependencies.openDocument.factory,
      ),
    );
  }
  return dependencies;
}
