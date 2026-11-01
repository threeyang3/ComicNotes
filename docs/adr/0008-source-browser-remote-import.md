# ADR 0008: Browse sources and register remote publications

Date: 2026-11-01. Status: local F3D implementation, pending review.

Browsing calls StorageSource.list and never creates library entities or reads
archive pages. Composition supplies the opaque root locator; the view preserves
a visited-directory stack rather than parsing provider locators. A request
captures the registered runtime identity at invocation and checks that identity,
its session and cancellation before publishing. Registry events invalidate an
old view without calling account restore or revoking healthy Reader sessions.

Remote import registers one CBZ; it does not copy the archive to managed storage,
scan recursively or modify remote files. DocumentInspector shares the existing
factory format dispatch and CBZ parser, without fabricating a Document with an
unknown page count. A bounded random access cache, actual first-image decoding,
and before/after size/revision checks precede persistence. Inspection ownership
transfers to the factory; late results are awaited and closed even after cancel.
Fingerprint is the existing archive consistency signal, not a full-file hash or
proof that every image has been decoded. Missing provider revision is a limit,
not permission to assume a remote snapshot.

The identity key is SourceId plus canonical opaque locator supplied by the
adapter. Lookup covers all replicas, not just the preferred display replica.
Existing schema v5 already enforces unique source_id/location on replicas; no
schema change or data deletion is necessary. Ambiguous document/publication
associations fail explicitly. A repeated import rechecks content and returns
its original association, retaining progress, annotations and page IDs even
when a different series is selected.

SqliteLibraryCatalog.importRemote performs a short BEGIN IMMEDIATE transaction,
rechecks identity, reads the current target series and writes all library rows
and the page map together. Existing series metadata is never upserted from a UI
snapshot. A shared private write method avoids nested transactions. The Memory
implementation has the same result/identity contract. All network operations
finish before this transaction. Cancellation/session are checked immediately
before COMMIT; the synchronous transaction cannot interleave with Dart events.
After success, created/alreadyPresent is authoritative: UI departure suppresses
navigation but does not roll back or report committed data as cancelled.

All reading routes launch by DocumentId through OpenDocumentUseCase and one
ReaderLauncher. Stable PageId takes precedence over legacy pageIndex. The
Reader owns a successfully handed-off document; a late open after UI disposal
is closed by the launcher. Source/credential session ownership is not transferred
to the Reader. Metadata-only entries report unavailable rather than simulating
reading progress. SQLite list/detail filtering compares stable IDs, not objects.

F3C auth gates and session guards stay in place. F3D does not implement downloads,
cross-account content deduplication, replacement/relink workflows or public
release authentication. Real-account acceptance requires separate authorization.
