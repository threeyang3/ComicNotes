import 'package:comicnotes/app/app_version.dart';
import 'package:comicnotes/features/settings/settings_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('About and diagnostic text use the same build stamp', () {
    final version = manjianVersionInfo();
    expect(settingFor('appVersion')!.detail, '漫笺 $version');
    expect(manjianDiagnosticVersionSummary(), startsWith('漫笺 $version · '));
    const revision = String.fromEnvironment('MANJIAN_REVISION');
    const name = String.fromEnvironment(
      'MANJIAN_VERSION',
      defaultValue: '1.0.3',
    );
    const build = String.fromEnvironment('MANJIAN_BUILD', defaultValue: '61');
    expect(manjianVersionDisplay, '$name ($build)');
    expect(version, manjianVersionInfo(revision: revision));
  });

  test('stamps are short and never include arbitrary build arguments', () {
    for (final invalid in [
      '',
      '123456',
      '1234567-dirty/path',
      'a' * 65,
      'abcde12\n',
    ]) {
      expect(manjianVersionInfo(revision: invalid), manjianVersionDisplay);
    }
    expect(
      manjianVersionInfo(revision: 'abc1234'),
      '$manjianVersionDisplay · Git abc1234',
    );
    expect(
      manjianVersionInfo(revision: '${'a' * 40}-dirty'),
      '$manjianVersionDisplay · Git aaaaaaaaaa · 本地修改',
    );
  });
}
