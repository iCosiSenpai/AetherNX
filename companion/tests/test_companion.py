"""AetherNX Companion (docs/companion.md): its game-folder logic compiled for the Mac and run by companion_check.swift against synthetic folders
(the demo library among them), its live link run against Studio's own server over the loopback interface (link_check.swift), and every string the
app shows has its Italian. No Simulator, window, iCloud, local network or game file is needed."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

COMPANION = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(COMPANION.parent / 'dm/tools'))
import l10n_check   # noqa: E402 (every language's tables: their keys, arguments and plural forms)
MAC_TARGET = 'arm64-apple-macos26.0'
SIM_TARGET = 'arm64-apple-ios26.0-simulator'   # project.yml's deployment target


def strings_keys(path):
    """The keys of a .strings file, in file order, as written."""
    return [m.group(1) for m in re.finditer(r'^"((?:[^"\\]|\\.)*)"\s*=', path.read_text(encoding='utf-8'), re.M)]


def simulator_sdk():
    found = subprocess.run(['xcrun', '--sdk', 'iphonesimulator', '--show-sdk-path'], capture_output=True, text=True)
    return found.stdout.strip() if found.returncode == 0 else None


@unittest.skipUnless(sys.platform == 'darwin' and shutil.which('xcrun'), 'needs macOS and its Swift toolchain')
class CompanionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.cache = ['-module-cache-path', str(self.dir / 'module-cache')]

    def test_game_folder_logic(self):
        lib = self.dir / 'lib'
        lib.mkdir()
        core = sorted(map(str, (COMPANION / 'Sources/Core').glob('*.swift'))) + [str(COMPANION.parent / 'dm/ios/Sources/Nextendo.swift')]   # the Nextendo client: the engine's, checked here
        built = subprocess.run(['xcrun', 'swiftc', '-emit-library', '-enable-testing', '-swift-version', '5', '-target', MAC_TARGET, *self.cache,
                                '-module-name', 'CompanionCore', '-emit-module', '-emit-module-path', str(lib / 'CompanionCore.swiftmodule'),
                                *core, '-o', str(lib / 'libCompanionCore.dylib')], capture_output=True, text=True, timeout=600)
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        check = self.dir / 'companion_check'
        built = subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-target', MAC_TARGET, *self.cache, '-I', str(lib), '-L', str(lib), '-lCompanionCore',
                                '-Xlinker', '-rpath', '-Xlinker', str(lib), str(Path(__file__).with_name('companion_check.swift')), '-o', str(check)],
                               capture_output=True, text=True, timeout=600)
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        scratch = self.dir / 'scratch'
        scratch.mkdir()
        ran = subprocess.run([str(check), str(scratch)], capture_output=True, text=True, timeout=120)
        self.assertEqual(ran.returncode, 0, ran.stdout + ran.stderr)
        self.assertIn('companion check: 0 failed', ran.stdout)

    def test_link_between_the_phone_and_the_mac(self):
        """The live link end to end on this Mac: Studio's own server and the companion's own client, compiled into one library and joined over the
        loopback interface by link_check.swift. No Bonjour, no local network and no device."""
        lib = self.dir / 'link'
        lib.mkdir()
        sources = sorted(map(str, (COMPANION / 'Sources/Core').glob('*.swift'))) + [str(COMPANION.parent / 'studio/Sources/CompanionServer.swift')]
        built = subprocess.run(['xcrun', 'swiftc', '-emit-library', '-enable-testing', '-swift-version', '5', '-target', MAC_TARGET, *self.cache,
                                '-module-name', 'LinkLoopback', '-emit-module', '-emit-module-path', str(lib / 'LinkLoopback.swiftmodule'),
                                *sources, '-o', str(lib / 'libLinkLoopback.dylib')], capture_output=True, text=True, timeout=600)
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        check = self.dir / 'link_check'
        built = subprocess.run(['xcrun', 'swiftc', '-swift-version', '5', '-target', MAC_TARGET, *self.cache, '-I', str(lib), '-L', str(lib), '-lLinkLoopback',
                                '-Xlinker', '-rpath', '-Xlinker', str(lib), str(Path(__file__).with_name('link_check.swift')), '-o', str(check)],
                               capture_output=True, text=True, timeout=600)
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        scratch = self.dir / 'link-scratch'
        scratch.mkdir()
        ran = subprocess.run([str(check), str(scratch)], capture_output=True, text=True, timeout=300)
        self.assertEqual(ran.returncode, 0, ran.stdout + ran.stderr)
        self.assertIn('link check: 0 failed', ran.stdout)

    @unittest.skipUnless(simulator_sdk(), 'needs the iOS Simulator SDK')
    def test_every_string_has_its_italian(self):
        strings = self.dir / 'strings'
        strings.mkdir()
        # the app's sources, the widget extension's and the shared attributes: the widgets' strings are in the same tables. The widget bundle's entry
        # (@main) is left out: the app has its own, and both would be one library here
        sources = sorted(str(f) for folder in ('Sources', 'Widgets', 'Shared') for f in (COMPANION / folder).rglob('*.swift')
                         if f.name != 'AetherNXCompanionWidgets.swift')
        built = subprocess.run(['xcrun', '--sdk', 'iphonesimulator', 'swiftc', '-emit-library', '-parse-as-library', '-swift-version', '5', '-target', SIM_TARGET,
                                '-sdk', simulator_sdk(), *self.cache, '-module-name', 'AetherNXCompanion', '-emit-localized-strings',
                                '-emit-localized-strings-path', str(strings), *sources, '-o', str(self.dir / 'libAetherNXCompanion.dylib')],
                               capture_output=True, text=True, timeout=900)
        self.assertEqual(built.returncode, 0, built.stdout + built.stderr)
        used = {}
        for data in strings.glob('*.stringsdata'):
            d = json.loads(data.read_text())
            for table, entries in d['tables'].items():
                for e in entries:
                    if e['key']: used.setdefault((table, e['key']), f"{Path(d['source']).name}:{e['location']['startingLine']}")
        self.assertTrue(used, 'the compiler gave no localizable strings')
        self.assertEqual({table for table, _ in used}, {'Localizable'})
        self.assertTrue((COMPANION / 'Resources/en.lproj/Localizable.strings').exists(), 'the English table (the keys themselves)')
        italian = COMPANION / 'Resources/it.lproj/Localizable.strings'
        written = strings_keys(italian)
        self.assertEqual(sorted(k for k in set(written) if written.count(k) > 1), [], 'keys given twice')
        keys = set(json.loads(subprocess.run(['plutil', '-convert', 'json', '-o', '-', str(italian)], capture_output=True, text=True, check=True).stdout))
        self.assertEqual(len(keys), len(written), 'every key the file has is read back')
        keys |= set(l10n_check.stringsdict(italian.with_suffix('.stringsdict')))   # the counted texts, with their plural forms
        # a string that is only a value (an interpolated name, say: '%@') has no words to translate, and is left out
        self.assertEqual(sorted(f'{k!r} ({where})' for (_, k), where in used.items() if k not in keys and re.search(r'[^\W\d_]', k)), [], 'strings with no Italian')
        self.assertEqual(sorted(k for k in keys if ('Localizable', k) not in used), [], 'Italian strings no source uses')


class Project(unittest.TestCase):
    """The iOS the Companion asks for. project.yml said 26.0 in a place XcodeGen does not read, so the build took the SDK's own version (27.3) and no older iPhone could
    install it: what is checked is what Xcode is given, not what the file seems to say"""
    MIN_IOS = '26.0'

    def test_the_deployment_target_is_an_option_of_the_project(self):   # no tool needed: project.yml's own nesting
        parents, found = [], []
        for line in (COMPANION / 'project.yml').read_text(encoding='utf-8').splitlines():
            m = re.match(r'^( *)([\w.-]+):(.*)$', line.split('#')[0].rstrip())
            if not m: continue
            parents = [(n, k) for n, k in parents if n < len(m[1])] + [(len(m[1]), m[2])]
            if m[2] == 'iOS': found.append(('.'.join(k for _, k in parents), m[3].strip().strip('"')))
        self.assertEqual(found, [('options.deploymentTarget.iOS', self.MIN_IOS)])

    @unittest.skipUnless(sys.platform == 'darwin' and shutil.which('xcodegen') and simulator_sdk(), 'needs XcodeGen and Xcode')
    def test_the_generated_project_builds_the_app_and_the_widgets_for_it(self):
        with tempfile.TemporaryDirectory(prefix='aethernx-companion-project-') as tmp:
            made = subprocess.run(['xcodegen', 'generate', '--quiet', '--spec', str(COMPANION / 'project.yml'), '--project', tmp], capture_output=True, text=True, timeout=120)
            self.assertEqual(made.returncode, 0, made.stdout + made.stderr)
            for target in ('AetherNXCompanion', 'AetherNXCompanionWidgets'):
                shown = subprocess.run(['xcodebuild', '-project', str(Path(tmp) / 'AetherNXCompanion.xcodeproj'), '-target', target, '-configuration', 'Release',
                                        '-sdk', 'iphoneos', '-showBuildSettings', '-json'], capture_output=True, text=True, timeout=300)
                self.assertEqual(shown.returncode, 0, shown.stderr)
                settings = {x['target']: x['buildSettings'] for x in json.loads(shown.stdout)}[target]
                self.assertEqual(settings['IPHONEOS_DEPLOYMENT_TARGET'], self.MIN_IOS, target)   # the built Info.plist's MinimumOSVersion


class Introduction(unittest.TestCase):
    def test_nothing_in_the_introduction_runs_at_rest(self):
        """Its scenes are played once, by a trigger: a repeating animation, a timeline or a timer would draw for a person who is only reading"""
        for name in ('WelcomeView.swift', 'IntroWheel.swift', 'WhatsNew/WhatsNew.swift'):
            code = re.sub(r'//.*', '', (COMPANION / 'Sources/App' / name).read_text(encoding='utf-8'))
            self.assertEqual(re.findall(r'repeatForever|repeatCount|TimelineView|Timer\b|repeating: true|\.phaseAnimator\(\[', code), [], name)
            for m in re.finditer(r'\.keyframeAnimator\(([^)]*\)?[^)]*)\)', code): self.assertIn('trigger:', m[1], name)


class Light(unittest.TestCase):
    def test_only_the_light_runs_at_rest_and_only_when_it_may(self):
        """Endless animations are the themes' light alone (AmbientLight.swift), and every view of it says when it may move: on screen, uncovered, the app in front, full
        motion, and the gate's power, heat and last touch"""
        light = COMPANION / 'Sources/App/Theme/AmbientLight.swift'
        for path in (COMPANION / 'Sources').rglob('*.swift'):
            if path == light: continue
            code = re.sub(r'//.*', '', path.read_text(encoding='utf-8'))
            self.assertEqual(re.findall(r'repeatForever|repeatCount|\.phaseAnimator\(\[|CADisplayLink|TimelineView\(\.animation', code), [], path.name)
        code = light.read_text(encoding='utf-8')
        running = re.findall(r'running: (isShown.*)\)', code)
        self.assertEqual(len(running), 2, 'the light and the panning picture')
        for when in running:
            for part in ('isShown', '!held', 'phase == .active', 'motion.level == .full', '.allows'): self.assertIn(part, when)
        for part in ('isLowPowerModeEnabled', 'thermalState', 'staysAwake'): self.assertIn(part, code)


class StringTables(unittest.TestCase):
    """Every language's tables of the app (dm/tools/l10n_check.py): a language it ships (project.yml CFBundleLocalizations) has every key the Italian
    table has, with the same arguments and complete plural forms; a draft language has only correct entries"""
    def test_every_language(self):
        shipped = l10n_check.shipped(COMPANION / 'project.yml')
        folder = COMPANION / 'Resources'
        problems = []
        for table in ('Localizable', 'InfoPlist'):
            ref, counted = l10n_check.reference(folder, table, 'printf')
            for code in l10n_check.LANGUAGES:
                if code == 'en': continue   # the sources' own (its plurals: dm/tools/tests/test_l10n.py)
                strings, plurals = l10n_check.files_of(folder, table, code)
                problems += [f'{code}: {p}' for p in l10n_check.check(code, 'printf', table, ref, counted, strings, plurals, complete=code in shipped)]
        self.assertEqual(problems, [])


if __name__ == '__main__':
    unittest.main()
