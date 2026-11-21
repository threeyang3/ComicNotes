import * as z from 'zod/v4';

export const id = z.string().min(1).max(256);
export const requestId = z.string().min(1).max(128);
export const title = z.string().min(1).max(4096);
const nullableText = z.string().max(1024).nullable();
export const nonnegative = z.int().nonnegative();
const volumeNumber = nonnegative.max(1_000_000);
const publicationType = z.enum(['volume', 'chapter', 'special', 'fanbook', 'artbook', 'other']);
const path = z.string().startsWith('/').max(4096);
export const date = z.string().max(64);
export const page = {
  limit: z.int().min(1).max(100).optional(),
  offset: nonnegative.max(1_000_000).optional(),
};
const organization = {
  title: z.string().min(1).max(300).optional(),
  seriesId: id.optional(),
  newSeriesTitle: z.string().min(1).max(300).optional(),
  publicationType: publicationType.optional(),
  volumeNumber: volumeNumber.optional(),
  sortOrder: volumeNumber.optional(),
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
  publicationGroup: z.string().trim().min(1).max(128).optional(),
  ...organization,
}).refine(({ fsid, path: filePath, locator }) => locator ? !fsid && !filePath : fsid || filePath, {
  message: 'Supply a cloud locator or Baidu fsid/path.',
});
export const importInput = z.strictObject({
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

export const change = z.discriminatedUnion('kind', [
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
      type: publicationType.optional(),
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
export const plan = z.strictObject({ planId: requestId, requestId });
export const importPlan = plan.extend({ allowPartial: z.boolean().optional() });
export const job = z.strictObject({ jobId: requestId });
export const library = { libraryId: id.optional().describe('Expected libraryId from get_library_info.') };
export const document = { ...library, documentId: id };
export const target = { ...library, targetType: z.enum(['series', 'publication']), targetId: id };
export const revision = z.string().regex(/^[0-9a-f]{64}$/);
export const tag = z.string().min(1).max(128);
export const tags = z.array(tag).max(32);
export const annotationTagKind = z.enum(['bookmark', 'pageNote', 'region']);
export const reviewStatus = z.enum(['inbox', 'organized']);
export const noteFields = {
  title: z.string().max(300).optional(),
  body: z.string().max(20000).optional(),
  tags: tags.optional(),
  reviewStatus: reviewStatus.optional(),
};
export const editorialFields = z.record(z.string(), z.string().max(12000).nullable());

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
export const workflowInput = z.strictObject({
  ...library, workflow: z.enum(workflows), documentId: id.optional(),
}).refine(({ workflow, documentId }) => documentWorkflows.includes(workflow) === Boolean(documentId), {
  message: 'Supply documentId only for a volume workflow.',
});
