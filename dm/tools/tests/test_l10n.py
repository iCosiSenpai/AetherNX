"""Every language's string tables (dm/tools/l10n_check.py): the engine's message tables (dm/i18n/<language>.lproj/Engine.*) and the game apps'
(dm/ios/Sources/<language>.lproj: the launcher, the in-game menu, the Mac settings window), and the layout of every app's language folders. A
language an app ships has every text, the same arguments in each, and complete plural rules; a draft language has every table and holds only
correct entries. Studio's and Companion's own tables are checked by studio/tests/test_studio.py and companion/tests/test_companion.py with the same
checks; dm/tools/i18n_status.py lists what each language still lacks."""
from pathlib import Path
import sys
import unittest

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'dm' / 'tools'))
import l10n_check as l10n   # noqa: E402

# The files each app's language folder holds (English: the sources' own language, whose source tables hold no entry)
LAYOUT = {
    'studio/Resources': ['InfoPlist.strings', 'Localizable.strings', 'Localizable.stringsdict', 'Tools.strings', 'Tools.stringsdict'],
    'companion/Resources': ['InfoPlist.strings', 'Localizable.strings', 'Localizable.stringsdict'],
    'dm/i18n': ['Engine.strings', 'Engine.stringsdict'],
    'dm/ios/Sources': ['Localizable.strings', 'Localizable.stringsdict', 'Settings.strings'],
}
ENGLISH = {'studio/Resources': ['Localizable.strings', 'Localizable.stringsdict', 'Tools.strings', 'Tools.stringsdict'],
           'companion/Resources': ['Localizable.strings', 'Localizable.stringsdict']}
PROJECTS = {'companion/Resources': REPO / 'companion/project.yml', 'dm/ios/Sources': REPO / 'dm/ios/project.yml'}


def problems(folder, table, kind, languages):
    ref, counted = l10n.reference(folder, table, kind)
    out = []
    for code in l10n.LANGUAGES:
        if code == 'en' and kind != 'fields': continue   # the sources' own: checked below for its plurals
        s, d = l10n.files_of(folder, table, code)
        out += [f'{code}: {p}' for p in l10n.check(code, kind, table, ref, counted, s, d, complete=code in languages)]
    return out


class Layout(unittest.TestCase):
    def test_every_language_has_its_folder_and_tables(self):
        for rel, files in LAYOUT.items():
            for code in l10n.LANGUAGES:
                with self.subTest(folder=rel, language=code):
                    want = ENGLISH.get(rel, files) if code == 'en' else files
                    self.assertEqual(sorted(p.name for p in (REPO / rel / f'{code}.lproj').iterdir()), sorted(want))
            self.assertEqual(sorted(p.name for p in (REPO / rel).glob('*.lproj')), sorted(f'{c}.lproj' for c in l10n.LANGUAGES), rel)

    def test_each_app_lists_the_languages_it_ships_and_leaves_the_drafts_out(self):
        for listing in (REPO / 'studio/Info.plist', REPO / 'companion/project.yml', REPO / 'dm/ios/project.yml'):
            with self.subTest(app=str(listing.relative_to(REPO))):
                shipped = l10n.shipped(listing)
                self.assertEqual(shipped[:2], ['en', 'it'], 'English first, Italian complete')
                self.assertLessEqual(set(shipped), set(l10n.LANGUAGES))
        # An Xcode project takes every folder in its sources: the drafts are excluded there until their language ships. studio/build.sh and
        # dm/mac/pack_app.py copy only the shipped languages
        for rel, project in PROJECTS.items():
            with self.subTest(project=str(project.relative_to(REPO))):
                self.assertEqual(l10n.excluded(project), sorted(set(l10n.LANGUAGES) - set(l10n.shipped(project))))
        self.assertEqual(l10n.shipped(REPO / 'studio/Info.plist'), l10n.shipped(REPO / 'companion/project.yml'), 'Studio and the companion ship the same languages')

    def test_english_plurals(self):
        # English is the sources' own language, and its counted texts still need their forms ("1 backups" otherwise)
        for rel in ('studio/Resources', 'companion/Resources', 'dm/ios/Sources'):
            folder = REPO / rel
            with self.subTest(folder=rel):
                self.assertEqual(l10n.strings(folder / 'en.lproj/Localizable.strings'), [], 'the English source table holds no entry')
                it = l10n.stringsdict(folder / 'it.lproj/Localizable.stringsdict')
                en = l10n.stringsdict(folder / 'en.lproj/Localizable.stringsdict')
                self.assertEqual(sorted(en), sorted(it), 'every counted text has its English forms')
                for key, entry in en.items():
                    self.assertEqual(l10n.plural_problems(entry, 'en', 'printf'), [], key)


class Tables(unittest.TestCase):
    def test_the_engines_messages(self):
        self.assertEqual(problems(REPO / 'dm/i18n', 'Engine', 'fields', l10n.shipped(REPO / 'studio/Info.plist')), [])

    def test_the_game_apps(self):
        languages = l10n.shipped(REPO / 'dm/ios/project.yml')
        for table, kind in (('Localizable', 'printf'), ('Settings', 'plain')):   # the settings list's texts are shown as they are: a % there is a percent sign
            with self.subTest(table=table):
                self.assertEqual(problems(REPO / 'dm/ios/Sources', table, kind, languages), [])

    def test_the_checks_catch_what_they_should(self):
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp) / 'fr.lproj'; d.mkdir()
            (d / 'T.strings').write_text('"a.b" = "x {name}";\n"a.c" = "y";\n"%lld of %@" = "%@ de %lld";\n', encoding='utf-8')
            import plistlib
            with open(d / 'T.stringsdict', 'wb') as f:
                plistlib.dump({'n.c': {'NSStringLocalizedFormatKey': '%#@count@', 'count': {'NSStringFormatSpecTypeKey': 'NSStringPluralRuleType',
                                                                                          'NSStringFormatValueTypeKey': 'lld', 'one': '{count} f'}}}, f)
            got = l10n.check('fr', 'fields', 'T', {'a.b': 'x {other}', 'a.c': 'y', 'a.d': 'z'}, {'n.c': ['{count} f', '{count} fs']}, d / 'T.strings', d / 'T.stringsdict', True)
            text = '\n'.join(got)
            self.assertIn("a.b: fields ['name'], the English takes ['other']", text)
            self.assertIn("texts with no translation: ['a.d']", text)
            self.assertIn('no many, other (the plural rule of fr)', text)
            self.assertIn('translations of keys no source uses', text)   # "%lld of %@" is no key of this reference
            got = l10n.check('fr', 'printf', 'T', {'%lld of %@': '%lld of %@'}, {}, d / 'T.strings', d / 'T.stringsdict', False)
            self.assertTrue(any('arguments' in p for p in got), got)


if __name__ == '__main__':
    unittest.main()
