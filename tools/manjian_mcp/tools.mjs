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
  name: title.optional(),
  size: z.int().positive().optional(),
  revision: id.optional(),
  modifiedAt: date.optional(),
  ...organization,
}).refine(({ fsid, path: filePath }) => fsid || filePath, {
  message: 'Supply fsid or path.',
});
const importInput = z.strictObject({
  provider: z.literal('baidu').optional(),
  sourceId: id,
  accountId: id,
  files: z.array(file).min(1).max(500).optional(),
  directory: path.optional(),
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
    description: 'Verify selected Baidu account files or one explicitly scoped directory. Returns a frozen plan with file/version evidence and duplicate candidates. Does not register or download comics.',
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
    description: 'Open a registered series or document in Manjian through its existing resource link. Keeps reading progress.',
    inputSchema: z.strictObject({ seriesId: id.optional(), documentId: id.optional() })
      .refine(({ seriesId, documentId }) => Boolean(seriesId) !== Boolean(documentId), {
        message: 'Supply either seriesId or documentId.',
      }),
    annotations: { destructiveHint: false },
  },
};
