import 'package:comicnotes/features/settings/account_settings_status.dart';
import 'package:comicnotes/features/settings/settings_status.dart';
import 'package:comicnotes/features/sources/sources_controller.dart';
import 'package:comicnotes_application/comicnotes_application.dart';
import 'package:comicnotes_core/comicnotes_core.dart';
import 'package:comicnotes_library/comicnotes_library.dart';
import 'package:comicnotes_sources/comicnotes_sources.dart';
import 'package:comicnotes_sources/comicnotes_sources_testing.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saved display names omit provider defaults and opaque identifiers', () {
    SourceAccount account(String provider, String id, String name) =>
        SourceAccount(
          id: const SourceId('fixture'),
          provider: provider,
          accountId: id,
          authProfileId: 'fixture-auth-profile',
          displayName: name,
          credentialRef: 'fixture-secret-reference',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        );

    expect(
      savedCloudAccountName(account('nutstore', 'reader@example.test', '坚果云')),
      'reader@example.test',
    );
    expect(
      savedCloudAccountName(account('webdav', ' reader ', '书房')),
      'reader',
    );
    expect(savedCloudAccountName(account('baidu', '123', ' 百度读者 ')), '百度读者');
    expect(
      savedCloudAccountName(account('quark', 'quark-uid', '夸克昵称')),
      '夸克昵称',
    );
    expect(
      savedCloudAccountName(account('onedrive', 'drive-id', '工作用')),
      '工作用',
    );
    expect(savedCloudAccountName(account('baidu', '123', '百度账号 123')), isNull);
    expect(
      savedCloudAccountName(account('quark', 'quark-uid', '夸克网盘')),
      isNull,
    );
    expect(
      savedCloudAccountName(account('onedrive', 'drive-id', 'drive-id')),
      isNull,
    );
    expect(
      savedCloudAccountName(account('onedrive', 'drive-id', 'OneDrive')),
      isNull,
    );
  });

  test(
    'settings distinguishes usable, mixed and unavailable cloud accounts',
    () {
      final healthy = FakeRemoteStorageSource(id: const SourceId('baidu-good'));
      final failed = FakeRemoteStorageSource(
        id: const SourceId('baidu-failed'),
      );
      final registry = SourceRegistry([healthy, failed]);
      final catalog = MemoryLibraryCatalog();
      final records = <BrowseSourceInfo>[];
      var restoring = true;
      final sources = SourcesController(
        registry: registry,
        catalog: catalog,
        importer: AddRemotePublication(
          catalog: catalog,
          validateFirstPage: (_) async {},
        ),
        describeSources: () => records,
        isRestoring: () => restoring,
      );
      addTearDown(sources.dispose);

      expect(cloudAccountSettingsStatuses(sources).single.text, '正在恢复连接');
      restoring = false;
      expect(cloudAccountSettingsStatuses(sources).single.text, '未连接任何网盘');

      records.addAll([
        _source(healthy.id, 'baidu', accountName: '读者甲'),
        _source(failed.id, 'baidu', accountName: '读者乙', needsAttention: true),
        _source(const SourceId('nutstore-old'), 'nutstore', disconnected: true),
        _source(
          const SourceId('nutstore-older'),
          'nutstore',
          accountName: 'reader@example.test',
          disconnected: true,
        ),
        _source(
          const SourceId('nutstore-oldest'),
          'nutstore',
          accountName: 'reader@example.test',
          disconnected: true,
        ),
        _source(const SourceId('quark-unavailable'), 'quark'),
      ]);
      expect(
        cloudAccountSettingsStatuses(
          sources,
        ).map((status) => (status.label, status.text, status.tone)),
        [
          ('百度网盘', '部分连接需处理', SettingsStatusTone.caution),
          ('坚果云', '未连接', SettingsStatusTone.neutral),
          ('夸克网盘', '连接需处理', SettingsStatusTone.caution),
        ],
      );
      final summaries = cloudAccountSettingsStatuses(sources);
      expect(summaries[0].toMessage()['accountNames'], ['读者甲', '读者乙']);
      expect(summaries[1].accountNames, ['reader@example.test']);
      expect(summaries[2].toMessage(), isNot(contains('accountNames')));

      restoring = true;
      expect(
        cloudAccountSettingsStatuses(sources).map((status) => status.tone),
        everyElement(SettingsStatusTone.busy),
      );

      restoring = false;
      records[1] = _source(failed.id, 'baidu', disconnected: true);
      final baidu = cloudAccountSettingsStatuses(sources).first;
      expect(baidu.text, '已连接');
      expect(baidu.tone, SettingsStatusTone.good);
      expect(healthy.requestCount, 0);
      expect(failed.requestCount, 0);
    },
  );
}

BrowseSourceInfo _source(
  SourceId id,
  String provider, {
  String? accountName,
  bool needsAttention = false,
  bool disconnected = false,
}) => BrowseSourceInfo(
  id,
  'Example private account name',
  SourceLocator('opaque-root'),
  '已连接',
  providerId: provider,
  accountName: accountName,
  disconnected: disconnected,
  connectionNeedsAttention: needsAttention,
);
