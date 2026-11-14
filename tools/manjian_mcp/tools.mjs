import * as z from 'zod/v4';

const id = z.string().min(1).max(256);
const requestId = z.string().min(1).max(128);
const title = z.string().min(1).max(4096);
const nullableText = z.string().max(1024).nullable();
const nonnegative = z.int().nonnegative();
const volumeNumber = nonnegative.max(1_000_000);
const path = z.string().startsWith('/').max(4096);
const date = z.string().max(64);
const page = {
  limit: z.int().min(1).max(100).optional(),
  offset: nonnegative.max(1_000_000).optional(),
};
const organization = {
  title: z.string().min(1).max(300).optional(),
  seriesId: id.optional(),
  newSeriesTitle: z.string().min(1).max(300).optional(),
  volumeNumber: volumeNumber.optional(),
  edition: z.string().min(1).max(200).nullable().optional(),
  shelfIds: z.array(id).max(50).optional(),
};
const file = z.strictObject({
  fsid: z.string().regex(/^[1-9]\d{0,19}$/).optional()
    .describe('Decimal string. Preserve the exact identifier from the source.'),
  path: path.optional(),
  locator: z.string().min(1).max(4096).optional()
    .describe('Use the exact non-Baidu locator returned by browse_source.'),
  name: title.optional(),
  size: z.int().positive().optional(),
  revision: z.string().min(1).max(1024).optional(),
  modifiedAt: date.optional(),
  ...organization,
}).refine(({ fsid, path: filePath, locator }) => locator ? !fsid && !filePath : fsid || filePath, {
  message: 'Supply a cloud locator or Baidu fsid/path.',
});
const importInput = z.strictObject({
  provider: z.enum(['baidu', 'nutstore', 'webdav', 'onedrive', 'quark', '115']).optional(),
  sourceId: id,
  accountId: id,
  files: z.array(file).min(1).max(500).optional(),
  directory: z.string().min(1).max(4096).optional(),
  recursive: z.boolean().optional(),
  defaults: z.strictObject(organization).optional(),
  download: z.boolean().optional(),
}).refine(
  ({ files, directory, recursive }) =>
    files ? directory === undefined && recursive === undefined
      : directory !== undefined && recursive !== undefined,
  { message: 'Supply files or directory with an explicit recursive flag.' },
);

const change = z.discriminatedUnion('kind', [
  z.strictObject({
    kind: z.literal('series'),
    id,
    patch: z.strictObject({
      title: title.max(300).optional(),
      originalTitle: nullableText.optional(),
      sortTitle: nullableText.optional(),
      author: nullableText.optional(),
      description: z.string().max(12_000).nullable().optional(),
      publicationStatus: z.enum(['unknown', 'ongoing', 'completed']).optional(),
    }),
  }),
  z.strictObject({
    kind: z.literal('publication'),
    id,
    patch: z.strictObject({
      title: title.max(300).optional(),
      seriesId: id.optional(),
      type: z.enum(['volume', 'chapter', 'special', 'fanbook', 'artbook', 'other']).optional(),
      number: volumeNumber.nullable().optional(),
      sortOrder: volumeNumber.optional(),
      releaseDate: date.nullable().optional(),
      fullTitle: nullableText.optional(),
    }),
  }),
  z.strictObject({
    kind: z.literal('edition'),
    documentId: id,
    patch: z.strictObject({ label: z.string().max(200).nullable() }),
  }),
  z.strictObject({
    kind: z.literal('wantToRead'),
    seriesId: id,
    patch: z.strictObject({ included: z.boolean() }),
  }),
  z.strictObject({
    kind: z.literal('shelf'),
    shelfId: id.optional(),
    patch: z.strictObject({
      title: title.max(300).optional(),
      sortOrder: volumeNumber.optional(),
      delete: z.boolean().optional(),
    }),
  }),
  z.strictObject({
    kind: z.literal('shelfMembership'),
    shelfId: id,
    seriesId: id.optional(),
    documentId: id.optional(),
    patch: z.strictObject({ included: z.boolean() }),
  }).refine(({ seriesId, documentId }) => Boolean(seriesId) !== Boolean(documentId), {
    message: 'Supply either seriesId or documentId.',
  }),
  z.strictObject({
    kind: z.literal('bookmark'),
    seriesId: id,
    id: id.optional(),
    patch: z.strictObject({
      url: z.string().min(1).max(4096).optional(),
      label: z.string().max(1000).nullable().optional(),
      position: nonnegative.optional(),
      delete: z.boolean().optional(),
    }),
  }),
]);
const plan = z.strictObject({ planId: requestId, requestId });
const importPlan = plan.extend({ allowPartial: z.boolean().optional() });
const job = z.strictObject({ jobId: requestId });
const library = { libraryId: id.optional().describe('Expected libraryId from get_library_info.') };
const document = { ...library, documentId: id };
const target = { ...library, targetType: z.enum(['series', 'publication']), targetId: id };
const revision = z.string().regex(/^[0-9a-f]{64}$/);
const tags = z.array(z.string().min(1).max(128)).max(32);
const reviewStatus = z.enum(['inbox', 'organized']);
const noteFields = {
  title: z.string().max(300).optional(),
  body: z.string().max(20000).optional(),
  tags: tags.optional(),
  reviewStatus: reviewStatus.optional(),
};
const editorialFields = z.record(z.string(), z.string().max(12000).nullable());
const documentWorkflows = [
  'editorial', 'matchMetadata', 'kindleSend', 'cropCover', 'renameVolume',
  'renameSeriesVolumes', 'cropSeriesVolumes', 'removeDownload', 'removeLocalImport',
  'attachLocalFile', 'fileLocations', 'editSeries', 'readVolume', 'uploadVolume', 'deleteVolume',
  'folderSettings', 'reviewVolume', 'remarkVolume', 'reviewSeriesChapters',
];
const workflows = [
  'home', 'library', 'wantToRead', 'downloaded', 'localImports', 'tags', 'notes',
  'statistics', 'sources', 'search', 'importFiles', 'importFolder', 'downloadQueue',
  'settings', 'readingSettings', 'accountSettings', 'dataSettings', 'cloudAccounts',
  'bangumi', 'kindleSettings', 'nutstoreSync', 'icloudSync', 'uploadSettings', 'backup',
  'localStorage', 'fileAssociations', 'agentSettings', ...documentWorkflows,
  'exportNotesMarkdown', 'exportNotesHtml', 'exportNotesEagle', 'publishNotes',
  'backupNotes', 'restoreNotes', 'noteTags', 'noteTrash',
];

export const tools = {
  get_library_info: {
    description: 'Check the running Manjian library identity, connection and API capabilities.',
    inputSchema: z.strictObject({}),
    annotations: { readOnlyHint: true },
  },
  list_sources: {
    description: 'List connected sources and their non-secret account identities and capabilities.',
    inputSchema: z.strictObject({}),
    annotations: { readOnlyHint: true },
  },
  search_library: {
    description: 'Search the registered library for series, volumes, files and possible duplicates. Use a bounded page and the next offset.',
    inputSchema: z.strictObject({ query: z.string().max(300).optional(), ...page }),
    annotations: { readOnlyHint: true },
  },
  get_series: {
    description: 'Get series details, volumes, editions, replica availability, shelves, and resource links by stable series ID.',
    inputSchema: z.strictObject({ seriesId: id }),
    annotations: { readOnlyHint: true },
  },
  list_annotations: {
    description: 'Read active annotations on one registered document, with stable page identities and original Manjian note links. Use nextOffset for the next page.',
    inputSchema: z.strictObject({
      documentId: id,
      libraryId: id.optional().describe('Expected libraryId from get_library_info.'),
      ...page,
    }),
    annotations: { readOnlyHint: true },
  },
  get_personal_review: {
    description: 'Read a volume or whole-series personal review with its local revision, explicit clear marker and separate source snapshots. Uses stable PublicationId or SeriesId, never titles or platform IDs. Read-only interchange data for future MediaCore integration; does not synchronize or write to any platform.',
    inputSchema: z.strictObject({
      targetType: z.enum(['publication', 'series']),
      targetId: id,
      libraryId: id.optional().describe('Expected libraryId from get_library_info.'),
    }),
    annotations: { readOnlyHint: true },
  },
  get_reading_statistics: {
    description: 'Read saved active reading time in milliseconds for today, this Monday-based week, month, year and all time. Optionally restrict by stable series ID. Uses the app local calendar and does not start reading or alter progress.',
    inputSchema: z.strictObject({
      seriesId: id.optional(),
      libraryId: id.optional().describe('Expected libraryId from get_library_info.'),
    }),
    annotations: { readOnlyHint: true },
  },
  preview_imports: {
    description: 'Verify files or one explicitly scoped directory on a connected cloud account. Use Baidu fsid/path or the locator from browse_source for other providers. Returns a frozen plan with version evidence.',
    inputSchema: importInput,
  },
  commit_imports: {
    description: 'Commit an authorized frozen import plan. Set allowPartial only to accept a documented incomplete directory scan. Reuse requestId after a lost response. Use get_job for individual results.',
    inputSchema: importPlan,
    annotations: { destructiveHint: false, idempotentHint: true },
  },
  get_job: {
    description: 'Read durable import job and per-item registration, preparation, download and sync state.',
    inputSchema: job,
    annotations: { readOnlyHint: true },
  },
  cancel_job: {
    description: 'Cancel remaining import work. Committed items are retained.',
    inputSchema: job,
    annotations: { destructiveHint: false, idempotentHint: true },
  },
  retry_job: {
    description: 'Retry eligible failed items or resume work paused by an app restart. Already committed items are retained.',
    inputSchema: job,
    annotations: { destructiveHint: false, idempotentHint: true },
  },
  preview_library_changes: {
    description: 'Preview explicit library metadata patches. Omit unchanged fields. Use null to clear nullable fields. Returns a plan tied to the current revisions.',
    inputSchema: z.strictObject({ changes: z.array(change).min(1).max(100) }),
  },
  apply_library_changes: {
    description: 'Apply an authorized library changes plan if its revision checks still pass. Reuse requestId to recover a lost response.',
    inputSchema: plan,
    annotations: { idempotentHint: true },
  },
  undo_operation: {
    description: 'Undo a supported operation when later edits, reading activity and notes permit it.',
    inputSchema: z.strictObject({ operationId: requestId }),
  },
  open_resource: {
    description: 'Open a registered series, document, or note anchor in Manjian. Keeps reading progress.',
    inputSchema: z.strictObject({
      ...library, seriesId: id.optional(), documentId: id.optional(), annotationId: id.optional(),
    }).refine(({ seriesId, documentId, annotationId }) =>
      [seriesId, documentId, annotationId].filter(Boolean).length === 1, {
        message: 'Supply one resource ID.',
      }),
    annotations: { destructiveHint: false },
  },
  list_shelves: {
    description: 'List custom shelves with stable IDs for shelf membership changes.',
    inputSchema: z.strictObject(library),
    annotations: { readOnlyHint: true },
  },
  get_document: {
    description: 'Read a registered edition, its replicas, page count, read state and saved reading position.',
    inputSchema: z.strictObject(document),
    annotations: { readOnlyHint: true },
  },
  list_document_pages: {
    description: 'List verified page IDs and zero-based indices from the local catalog. Does not fetch a remote file.',
    inputSchema: z.strictObject({ ...document, ...page }),
    annotations: { readOnlyHint: true },
  },
  search_annotations: {
    description: 'Search notes across the library, optionally including the trash. Returns paginated summaries and note IDs.',
    inputSchema: z.strictObject({
      ...library, ...page, documentId: id.optional(), query: z.string().max(300).optional(),
      deletion: z.enum(['active', 'deleted', 'all']).optional(), reviewStatus: reviewStatus.optional(),
      kind: z.enum(['region', 'pageNote', 'bookmark']).optional(), tags: tags.optional(),
      tagMatch: z.enum(['all', 'any']).optional(),
      sort: z.enum(['updatedAt', 'createdAt', 'readingOrder']).optional(),
    }),
    annotations: { readOnlyHint: true },
  },
  get_annotation: {
    description: 'Read a note’s full text, image-region coordinates if applicable, and revision for editing. Image files stay in Manjian.',
    inputSchema: z.strictObject({ ...library, annotationId: id }),
    annotations: { readOnlyHint: true },
  },
  create_annotation: {
    description: 'Create a page note or bookmark on a verified page ID from list_document_pages.',
    inputSchema: z.strictObject({
      ...document, pageId: id, kind: z.enum(['pageNote', 'bookmark']).optional(), ...noteFields,
    }),
    annotations: { destructiveHint: false },
  },
  change_annotation: {
    description: 'Edit, move to trash, or restore a note using the revision from get_annotation. Omit unchanged fields.',
    inputSchema: z.strictObject({
      ...library, annotationId: id, expectedRevision: revision,
      action: z.enum(['edit', 'trash', 'restore']), ...noteFields,
    }),
  },
  set_reading_progress: {
    description: 'Set a saved page, completion, or manual read status. For page or completion changes, copy expectedUpdatedAt from get_document, using null for an empty record.',
    inputSchema: z.strictObject({
      ...document, pageIndex: nonnegative.optional(), completed: z.boolean().optional(),
      isRead: z.boolean().optional(), expectedUpdatedAt: date.nullable().optional(),
    }),
  },
  save_personal_review: {
    description: 'Save or explicitly clear a local series or volume review. Use the revision from get_personal_review, or 0 for a new review.',
    inputSchema: z.strictObject({
      ...target, expectedRevision: nonnegative, rating: z.number().min(0).max(10).nullable().optional(),
      comment: z.string().max(10000).optional(), clear: z.boolean().optional(),
    }),
  },
  get_library_remark: {
    description: 'Read the personal organization remark for a series or volume.',
    inputSchema: z.strictObject(target),
    annotations: { readOnlyHint: true },
  },
  save_library_remark: {
    description: 'Update a series or volume remark after reading it. Use an empty text to clear it.',
    inputSchema: z.strictObject({
      ...target, text: z.string().max(10000), expectedText: z.string().max(10000),
    }),
  },
  get_editorial: {
    description: 'Read metadata, chapter anchors, saved revisions and library fields for a verified document.',
    inputSchema: z.strictObject(document),
    annotations: { readOnlyHint: true },
  },
  search_volume_metadata: {
    description: 'Query one catalogue for the selected volume, rank evidence and return suggested fields without saving. To request verified publisher metadata, pass a candidate ID from the same query.',
    inputSchema: z.strictObject({
      ...document, source: z.enum(['ndl', 'taiwanIsbn', 'mangaBaka', 'aniList', 'mangaDex']),
      scope: z.enum(['current', 'japanese']).optional(),
      query: z.string().min(1).max(160).optional(), supplementCandidateId: id.optional(),
    }),
    annotations: { readOnlyHint: true, openWorldHint: true },
  },
  save_editorial: {
    description: 'Save document metadata and reviewed chapter anchors with the revision from get_editorial. For changed book fields pass both the old and new values.',
    inputSchema: z.strictObject({
      ...document, expectedRevision: revision,
      content: z.strictObject({
        overridesChapters: z.boolean(), chapters: z.array(z.record(z.string(), z.unknown())).max(4096),
        metadata: editorialFields, provenance: z.record(z.string(), z.string().max(4096)).optional(),
      }),
      libraryChanges: editorialFields.optional(), expectedLibraryFields: editorialFields.optional(),
      resolveConflicts: z.boolean().optional(),
    }),
  },
  list_downloads: {
    description: 'List the current offline download queue, including running state and issues.',
    inputSchema: z.strictObject({ ...library, ...page }),
    annotations: { readOnlyHint: true },
  },
  manage_downloads: {
    description: 'Enqueue or manage existing offline downloads. Enqueue starts downloading by default. Specify a replicaId when choosing among multiple sources.',
    inputSchema: z.strictObject({
      ...library, ...page, documentId: id.optional(), replicaId: id.optional(), start: z.boolean().optional(),
      action: z.enum(['enqueue', 'start', 'stop', 'cancelCurrent', 'clearFinished', 'retry', 'remove', 'moveUp', 'moveDown']),
    }),
  },
  get_sync_status: {
    description: 'Read Nutstore mode, last successful sync and unresolved conflict counts locally.',
    inputSchema: z.strictObject(library),
    annotations: { readOnlyHint: true },
  },
  get_preferences: {
    description: 'Read current appearance and default reader preferences. These settings are local to this installation.',
    inputSchema: z.strictObject(library),
    annotations: { readOnlyHint: true },
  },
  set_preferences: {
    description: 'Patch appearance or default reader preferences with values supported by Manjian. Read the current keys with get_preferences. Use 0.2–1 for reader brightness.',
    inputSchema: z.strictObject({
      ...library, scope: z.enum(['appearance', 'reading']), patch: z.record(z.string(), z.unknown()),
    }),
  },
  browse_source: {
    description: 'List a connected cloud account’s root or use a directory locator returned on a previous page to browse a subfolder. Uses Manjian’s existing account session.',
    inputSchema: z.strictObject({
      ...library, ...page, sourceId: id, accountId: id,
      directory: z.string().min(1).max(4096).optional(),
    }),
    annotations: { readOnlyHint: true, openWorldHint: true },
  },
  sync_now: {
    description: 'Start an explicitly requested sync with the currently configured Nutstore account and directory. May transfer user data.',
    inputSchema: z.strictObject(library),
    annotations: { openWorldHint: true, destructiveHint: false },
  },
  open_workflow: {
    description: 'Open an existing Manjian screen or interactive workflow. The user completes native selection, review or confirmation. Returns dispatch status.',
    inputSchema: z.strictObject({ ...library, workflow: z.enum(workflows), documentId: id.optional() })
      .refine(({ workflow, documentId }) => documentWorkflows.includes(workflow) === Boolean(documentId), {
        message: 'Supply documentId only for a volume workflow.',
      }),
    annotations: { destructiveHint: false },
  },
};
