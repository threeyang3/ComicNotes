import 'package:comicnotes_core/comicnotes_core.dart';

import '../../platform/ipad_original_files.dart';

enum LocalImportMode { copy, reference }

bool isReferencedLocalReplica(DocumentReplica replica) =>
    replica.sourceId == const SourceId('local') &&
    (replica.kind == DocumentReplicaKind.local ||
        IPadOriginalFiles.isReference(replica.location));
