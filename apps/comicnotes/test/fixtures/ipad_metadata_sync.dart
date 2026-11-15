import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';

const metadataSeries = SeriesId('fixture-synced-metadata-series');
const metadataVolume = PublicationId('fixture-synced-metadata-volume');
const metadataDocument = DocumentId('fixture-synced-metadata-document');
const metadataTitle = '测试作品 · 海风档案';
const metadataAuthor = '同步作者 · 林潮';
const metadataDescription = '从 Mac 同步的简介，记录海边旧书店的故事。';
const metadataPublisher = '同步出版社';
const metadataTag = '海边日常';
const metadataEdition = '台湾旗舰版';
const metadataVolumeTitle = '潮汐来信';
const metadataLinkTitle = '出版社原文 · 特典版';
const metadataLinkUrl =
    'https://example.invalid/manga/%E6%B5%B7?edition=limited&from=book#volume-1';
const metadataBangumiId = 827364;
const metadataReferenceTitle = '海風資料集';
const metadataReferenceDate = '2025-04-18';
const metadataReferenceSection = '出版書籍';
const metadataDAVUsername = 'metadata-fixture@example.invalid';
const metadataDAVPassword = 'synthetic-metadata-fixture';
final metadataDAVFolder = SourceLocator('webdav:/Sync/');

WebDavStorageSource metadataDAVSource(Uri endpoint, SourceId id) =>
    WebDavStorageSource(
      id: id,
      displayName: 'iPad metadata fixture',
      endpoint: endpoint,
      username: metadataDAVUsername,
      password: metadataDAVPassword,
      allowInsecureLoopback: true,
    );

SourceAccount metadataDAVAccount(SourceId id) => SourceAccount(
  id: id,
  provider: 'nutstore',
  accountId: metadataDAVUsername,
  authProfileId: WebDavStorageSource.nutstoreEndpoint.toString(),
  displayName: 'iPad metadata fixture',
  credentialRef: 'unused/synthetic-metadata-fixture',
  createdAt: DateTime.utc(2026, 11, 15),
  updatedAt: DateTime.utc(2026, 11, 15),
  lifecycle: SourceLifecycle.configured,
  enabled: true,
);
