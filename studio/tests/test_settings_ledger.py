"""The settings ledger (studio/settings_ledger.tsv) and What's New (AGENTS.md, What's New): every defaults key the sources of AetherNX
Studio and the Companion use is in the ledger; a row changed in the release being built is shown in its What's New page or has a
stated reason; and the release has a What's New entry. The rules read the sources and the ledger only, never git, so they run in
CI's shallow clone. AETHERNX_TEST_VERSION names the release to check (default: the VERSION file), so a branch can be checked
against the next version before VERSION is raised."""
import os
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
LEDGER = ROOT / 'studio/settings_ledger.tsv'
# Each app's catalogue (one literal WhatsNewRelease or CompanionWhatsNewRelease entry per version) and its review enum.
APPS = {
    'studio': {
        'catalogue': ROOT / 'studio/Sources/State/WhatsNewCatalog.swift',
        'entry': r'(?<![A-Za-z])WhatsNewRelease\(version: "([\d.]+)"',
        'review': r'(?<![A-Za-z])SettingReview\(\.(\w+),',
        'enum': ROOT / 'studio/Sources/State/WhatsNew.swift',
        'enum_name': 'ReviewSetting',
    },
    'companion': {
        'catalogue': ROOT / 'companion/Sources/App/WhatsNew/WhatsNew.swift',
        'entry': r'CompanionWhatsNewRelease\(version: "([\d.]+)"',
        'review': r'CompanionSettingReview\(\.(\w+),',
        'enum': ROOT / 'companion/Sources/App/WhatsNew/WhatsNew.swift',
        'enum_name': 'CompanionReviewSetting',
    },
}
SOURCES = [ROOT / 'studio/Sources', ROOT / 'companion/Sources']
COLUMNS = ['app', 'key', 'introduced', 'changed', 'shown', 'reason']
VERSION_RE = re.compile(r'^\d+\.\d+\.\d+$')


def release_version():
    return os.environ.get('AETHERNX_TEST_VERSION') or (ROOT / 'VERSION').read_text().strip()


def ledger_rows():
    rows = []
    for number, line in enumerate(LEDGER.read_text(encoding='utf-8').splitlines(), 1):
        if not line.strip() or line.startswith('#'):
            continue
        cells = line.split('\t')
        if len(cells) != len(COLUMNS):
            raise AssertionError(f'{LEDGER.name}:{number} has {len(cells)} columns, not {len(COLUMNS)}')
        rows.append(dict(zip(COLUMNS, cells), line=number))
    return rows


def source_keys():
    """The defaults keys the sources use: the values of key constants (any name ending in key, and the Pref enum), the literal keys of
    forKey: and @AppStorage, and the cases of a theme's preference key. Layer animation keys (`.add(…, forKey:)`) are not defaults keys."""
    keys = set()
    texts = []
    for folder in SOURCES:
        for path in folder.rglob('*.swift'):
            texts.append((path, path.read_text(encoding='utf-8', errors='ignore')))
    for path, text in texts:
        for name, value in re.findall(r'static (?:let|var) (\w+)\s*(?::\s*\w+)?\s*=\s*"([A-Za-z][A-Za-z0-9_]*)"', text):
            if name.lower().endswith('key') and name not in NOT_NAMES:
                keys.add(value)
        if 'enum Pref' in text:
            keys.update(re.findall(r'static let \w+ = "([A-Za-z][A-Za-z0-9_]*)"', text))
        if 'var preferenceKey' in text:
            after = text[text.index('var preferenceKey'):]
            keys.update(re.findall(r'case \.\w+: "(\w+)"', after[:after.index('\n        }')]))
        for line in text.splitlines():
            if '.add(' in line:
                continue
            keys.update(re.findall(r'forKey:\s*"([A-Za-z][A-Za-z0-9_]*)"', line))
            keys.update(re.findall(r'@AppStorage\(\s*"([A-Za-z][A-Za-z0-9_]*)"', line))
    return keys


# Constants named like keys that hold no defaults key: the App Group of the Info.plist, for one.
NOT_NAMES = {'groupKey'}


def catalogue_blocks(app):
    """{version: text of its entry} from the app's Swift catalogue, which keeps one literal entry per version."""
    text = APPS[app]['catalogue'].read_text(encoding='utf-8')
    starts = [(m.start(), m.group(1)) for m in re.finditer(APPS[app]['entry'], text)]
    blocks = {}
    for index, (start, version) in enumerate(starts):
        end = starts[index + 1][0] if index + 1 < len(starts) else len(text)
        blocks[version] = text[start:end]
    return blocks


def review_settings(app):
    text = APPS[app]['enum'].read_text(encoding='utf-8')
    body = re.search(r'enum ' + APPS[app]['enum_name'] + r': String, CaseIterable, Sendable \{(.*?)\n\}', text, re.S).group(1)
    names = set()
    for line in body.splitlines():
        line = line.split('//')[0]
        if line.strip().startswith('case '):
            names.update(name.strip() for name in line.strip()[len('case '):].split(','))
    return {n for n in names if n}


class SettingsLedger(unittest.TestCase):
    def setUp(self):
        self.rows = ledger_rows()
        self.version = release_version()
        self.blocks = {app: catalogue_blocks(app) for app in APPS}

    def test_every_source_key_is_in_the_ledger(self):
        recorded = {row['key'] for row in self.rows}
        missing = sorted(source_keys() - recorded)
        self.assertEqual(missing, [], 'defaults keys the sources use and the ledger does not list (add a row to studio/settings_ledger.tsv)')

    def test_no_key_is_listed_twice(self):
        keys = [(row['app'], row['key']) for row in self.rows]
        self.assertEqual(sorted({k for k in keys if keys.count(k) > 1}), [])

    def test_versions_are_numbers(self):
        for row in self.rows:
            for column in ('introduced', 'changed'):
                self.assertRegex(row[column], VERSION_RE, f"line {row['line']}: {column} is a version number")

    def test_every_app_has_a_whats_new_entry_for_the_release(self):
        for app in APPS:
            self.assertIn(self.version, self.blocks[app], f'VERSION {self.version} has no entry for {app} in {APPS[app]["catalogue"].name}: write its highlights and settings')

    def test_a_row_changed_in_this_release_is_shown_or_explained(self):
        problems = []
        for row in self.rows:
            if row['changed'] != self.version:
                continue
            app = row['app'] if row['app'] in APPS else 'studio'
            block = self.blocks[app].get(self.version, '')
            shown_here = set(re.findall(APPS[app]['review'], block))
            if row['shown']:
                if row['shown'] not in shown_here:
                    problems.append(f"line {row['line']}: {row['key']} is shown as {row['shown']}, which the {app} {self.version} entry does not review")
            elif not row['reason'].strip():
                problems.append(f"line {row['line']}: {row['key']} changed in {self.version} and is neither reviewed in What's New nor explained")
        self.assertEqual(problems, [])

    def test_shown_settings_are_review_settings(self):
        for app in APPS:
            valid = review_settings(app)
            bad = [f"line {row['line']}: {row['shown']}" for row in self.rows
                   if row['shown'] and (row['app'] == app or (app == 'studio' and row['app'] not in APPS)) and row['shown'] not in valid]
            self.assertEqual(bad, [], f'the shown column names a {APPS[app]["enum_name"]} of its app')
            for version, block in self.blocks[app].items():
                unknown = sorted(set(re.findall(APPS[app]['review'], block)) - valid)
                self.assertEqual(unknown, [], f'the {app} {version} entry reviews a setting that {APPS[app]["enum_name"]} does not have')


if __name__ == '__main__':
    unittest.main()
