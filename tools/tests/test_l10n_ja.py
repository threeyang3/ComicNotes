"""Japanese catalogue and UI guard regressions, in a disposable source tree."""

import contextlib
import io
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import l10n_ja


class JapaneseChecks(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.catalog = self.root / 'ja'
        self.catalog.mkdir()
        paths = patch.multiple(l10n_ja, ROOT=self.root, CATALOG_DIR=self.catalog)
        paths.start()
        self.addCleanup(paths.stop)
        self.entry('first', '閉じる')

    def entry(self, file, value):
        (self.catalog / (file + '.dart')).write_text(
            f"const ja = {{\n  '关闭': '{value}',\n}};\n", encoding='utf-8')

    def check(self, source):
        (self.root / 'ui.dart').write_text(source, encoding='utf-8')
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            status = l10n_ja.cmd_check(['ui.dart'])
        return status, output.getvalue()

    def test_different_translations_in_two_parts_cannot_silently_override(self):
        self.entry('second', '閉じる')
        self.assertEqual(self.check("Text(tr('关闭'));")[0], 0)
        self.entry('second', 'オフ')
        status, output = self.check("Text(tr('关闭'));")
        self.assertEqual(status, 1)
        self.assertIn('conflicting translation', output)
        self.assertIn('ja/first.dart:2', output)
        self.assertIn('ja/second.dart:2', output)

    def test_existing_key_still_needs_translation_at_display_time(self):
        status, output = self.check("""
Text('关闭');
SelectableText(ready ? '关闭' : caption);
const TextSpan(
  text: '关闭',
);
IconButton(tooltip: '关闭');
IconButton(tooltip: canClose ? '关闭' : caption);
button('cancel', '关闭');
final field = {'label': '关闭'};
""")
        self.assertEqual(status, 1)
        self.assertIn('missing: 0', output)
        self.assertIn('direct: 7', output)
        self.assertEqual(self.check("""
Text(tr('关闭'));
final field = {'id': '关闭'};
Text('关闭'); // l10n-ignore
String get label => tr('关闭');
""")[0], 0)

    def test_ignore_only_applies_to_data_not_translation_calls(self):
        for src in (
            "Text(tr('菜单')); // l10n-ignore",
            "// l10n-ignore-file\nText(trf('菜单', {}));",
            "// l10n-ignore\nText(tr('菜' '单'));",
            """// l10n-ignore-file
Text("x ${tr('菜单')}");""",
        ):
            status, output = self.check(src)
            self.assertEqual(status, 1, src)
            self.assertIn("no Japanese entry: '菜单'", output)
        self.assertEqual(self.check("// l10n-ignore-file\nvar key = '菜单';")[0], 0)
        self.assertEqual(self.check("Text(trf('{a} · {b}', args));")[0], 0)

    def test_placeholder_repetitions_and_empty_translations(self):
        self.entry('first', ' ')
        self.assertIn('empty translation', self.check('')[1])
        self.entry('first', '{x} {x}')
        p = self.catalog / 'first.dart'
        p.write_text(p.read_text().replace('关闭', '关闭{x}'))
        self.assertIn('placeholders differ', self.check('')[1])

    def test_eager_translation_cache_is_flagged_but_getters_are_not(self):
        status, output = self.check("""
final label = tr('关闭');
final state = trToggle(false);
class Settings {
  static final labels = [
    tr('关闭'),
  ];
  static String get current => tr('关闭');
}
""")
        self.assertEqual(status, 1)
        self.assertIn('cached: 3', output)


if __name__ == '__main__':
    unittest.main()
