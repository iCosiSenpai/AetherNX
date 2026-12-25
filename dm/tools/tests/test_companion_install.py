"""./aethernx companion (scripts/companion_install.py): the status items and their states, the signing command and its retries (App Group, another team's
identifier), the install's record and expiry, the unsigned IPA's contents and its check for a person's paths. Stand-ins for xcodebuild, devicectl, security and
xcrun only: no device, account, keychain or Xcode is used, and no command reaches xcodebuild with -allowProvisioningUpdates except as a stub's argument."""
import contextlib
import importlib.util
import io
import json
import plistlib
import sys
import tempfile
import unittest
import zipfile
from datetime import datetime, timedelta, timezone
from pathlib import Path
from unittest import mock

REPO = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(REPO / 'scripts'))
spec = importlib.util.spec_from_file_location('companion_install', REPO / 'scripts/companion_install.py')
assert spec is not None and spec.loader is not None
ci = importlib.util.module_from_spec(spec); spec.loader.exec_module(ci)
di = ci.di   # the game install's module, loaded by companion_install

TEAM, UDID = 'A1B2C3D4E5', '00008150-0000000000000001'
NOW = datetime(2027, 1, 10, 12, 0, tzinfo=timezone.utc)


def device(name='Fixture iPhone', os_version='27.2', mode: bool | None = True, transport='wired'):
    return {'udid': UDID, 'identifier': 'CORE-0001', 'name': name, 'model': 'iPhone 17 Pro', 'kind': 'iPhone', 'os': os_version,
            'connection': transport, 'paired': True, 'developer_mode': mode}


def ready(**over):
    """Stand-ins that make every check pass; each test replaces one"""
    tools = {'version': '27.3', 'app': None, 'selected': '/Applications/Xcode.app/Contents/Developer', 'license': True, 'platform': True,
             'xcodegen': '/opt/homebrew/bin/xcodegen', 'teams': [{'id': TEAM, 'name': 'Fixture Person', 'identity': 'Apple Development: x'}],
             'devices': [device()], 'installed': {'version': '2.2.0', 'bundle': ci.BUNDLE_ID}}
    tools.update(over)
    return tools


def run_status(tools, record=None):
    with contextlib.ExitStack() as st:
        st.enter_context(mock.patch.object(ci, 'xcode_version', return_value=tools['version']))
        st.enter_context(mock.patch.object(ci, 'xcode_app', return_value=tools['app']))
        st.enter_context(mock.patch.object(ci, 'xcode_selected', return_value=tools['selected']))
        st.enter_context(mock.patch.object(ci, 'first_launch_done', return_value=tools['license']))
        st.enter_context(mock.patch.object(ci, 'ios_platform_installed', return_value=tools['platform']))
        st.enter_context(mock.patch.object(ci, 'xcodegen_path', return_value=tools['xcodegen']))
        st.enter_context(mock.patch.object(ci, 'installed_on', return_value=tools['installed']))
        st.enter_context(mock.patch.object(ci, 'read_record', return_value=record))
        devs = tools['devices']
        if isinstance(devs, Exception):
            def fail(): raise devs
            return ci.status(devices=fail, teams=lambda: tools['teams'], now=NOW)
        return ci.status(devices=lambda: devs, teams=lambda: tools['teams'], now=NOW)


def by_key(rep):
    return {i['key']: i for i in rep['items']}


class Status(unittest.TestCase):
    def test_everything_in_place_reports_ok_but_the_unknown_team_kind(self):
        rep = run_status(ready(), record=None)
        states = {k: i['state'] for k, i in by_key(rep).items()}
        self.assertEqual(states['xcode'], 'ok')
        self.assertEqual(states['account'], 'ok')
        self.assertEqual(states['team_kind'], 'unknown')
        self.assertEqual(states['companion'], 'ok')
        self.assertEqual(states['expiry'], 'unknown')
        self.assertTrue(rep['ok'])
        self.assertIsNone(rep['companion'])

    def test_each_missing_piece_names_its_fix_and_a_code(self):
        rep = run_status(ready(version='', selected='/Library/Developer/CommandLineTools', license=False, platform=False, xcodegen=None,
                               teams=[], devices=[], installed={}))
        items = by_key(rep)
        self.assertEqual(items['xcode']['state'], 'missing')
        self.assertEqual(items['xcode']['code'], 'companion.xcode_missing')
        self.assertEqual(items['xcode_selected']['state'], 'blocked')   # without Xcode there is no selection to check yet
        self.assertEqual(items['xcode_license']['state'], 'blocked')
        self.assertEqual(items['ios_platform']['state'], 'blocked')
        self.assertEqual(items['xcodegen']['code'], 'companion.xcodegen_missing')
        self.assertEqual(items['xcodegen']['fix'], 'brew install xcodegen')
        for key in ('xcode_selected', 'xcode_license', 'ios_platform'): self.assertEqual(items[key]['code'], 'companion.waits_for_xcode')   # nothing was looked at: nothing is claimed
        self.assertEqual(items['account']['code'], 'companion.no_certificate')
        self.assertEqual(items['device']['code'], 'companion.device_none')
        self.assertEqual(items['os']['state'], 'blocked')
        self.assertFalse(rep['ok'])
        for it in rep['items']:
            self.assertIn('reason_i18n', it)   # every reason says its code and arguments, for a front end in the person's language

    def test_the_tools_are_checked_with_xcode_selected_and_licensed(self):
        rep = run_status(ready(selected='/Library/Developer/CommandLineTools', license=False, platform=False))
        items = by_key(rep)
        self.assertEqual(items['xcode_selected']['state'], 'missing')
        self.assertEqual(items['xcode_selected']['code'], 'companion.xcode_not_selected')
        self.assertEqual([items[k]['state'] for k in ('xcode_license', 'ios_platform')], ['blocked', 'blocked'])
        self.assertFalse(rep['ok'])
        items = by_key(run_status(ready(license=False, platform=False)))
        self.assertEqual(items['xcode_license']['code'], 'companion.license_missing')
        self.assertEqual(items['ios_platform']['code'], 'companion.platform_missing')

    def test_an_xcode_that_is_not_selected_is_not_a_missing_one(self):
        '''xcodebuild does not answer while the Command Line Tools are the selected ones: Xcode is there, and its own path is in the fix'''
        items = by_key(run_status(ready(version='', app=('/Applications/Xcode-27.app', '27.3'), selected='/Library/Developer/CommandLineTools')))
        self.assertEqual((items['xcode']['state'], items['xcode']['reason']), ('ok', 'Xcode 27.3'))
        self.assertEqual((items['xcode_selected']['state'], items['xcode_selected']['fix']), ('missing', 'sudo xcode-select -s /Applications/Xcode-27.app'))
        with mock.patch.object(ci, 'run', return_value=(1, '', "xcode-select: error: tool 'xcodebuild' requires Xcode")): self.assertEqual(ci.xcode_version(), '')
        with mock.patch.object(ci, 'run', return_value=(0, 'Xcode 27.3\nBuild version 27C47\n', '')): self.assertEqual(ci.xcode_version(), '27.3')

    def test_where_xcode_is(self):
        with tempfile.TemporaryDirectory(prefix='aethernx-xcode-') as tmp:
            for name, version, ident in (('Xcode.app', '26.1', 'com.apple.dt.Xcode'), ('Xcode-beta.app', '27.3', 'com.apple.dt.Xcode'), ('XcodeHelper.app', '99.0', 'com.example.other')):
                (Path(tmp) / name / 'Contents').mkdir(parents=True)
                (Path(tmp) / name / 'Contents' / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': ident, 'CFBundleShortVersionString': version}))
            self.assertEqual(ci.xcode_app(tmp), (str(Path(tmp) / 'Xcode-beta.app'), '27.3'))
        with mock.patch.object(ci, 'run', return_value=(1, '', '')): self.assertIsNone(ci.xcode_app('/nonexistent'))

    def test_the_sdk_alone_is_not_the_ios_platform(self):
        '''The SDK is inside Xcode; without the platform's own download xcodebuild refuses every device'''
        said = "Ineligible destinations for the scheme:\n\t\t{ platform:iOS, id:dvtdevice-DVTiPhonePlaceholder-iphoneos:placeholder, name:Any iOS Device, error:iOS 27.3 is not installed. Please download and install the platform from Xcode > Settings > Components. }"

        def tools(runtime, destinations='{ platform:iOS, name:Any iOS Device }'):
            def fake(cmd, timeout=60):
                self.assertGreater(timeout, 0)
                if '--show-sdk-version' in cmd: return 0, '27.3\n', ''
                if 'simctl' in cmd: return 0, json.dumps({'runtimes': [{'identifier': 'com.apple.CoreSimulator.SimRuntime.iOS-27', 'version': runtime, 'isAvailable': True}]}), ''
                return 0, destinations, ''
            return fake
        with mock.patch.object(ci, 'PROJECT', Path(tempfile.gettempdir())):   # a project that is there
            for runtime, destinations, there in (('27.3', said, True), ('27.3.1', said, True), ('27.2', said, False), ('27.2', '{ platform:iOS, name:Any iOS Device }', True)):
                with self.subTest(runtime=runtime, there=there), mock.patch.object(ci, 'run', side_effect=tools(runtime, destinations)): self.assertEqual(ci.ios_platform_installed(), there)
            with mock.patch.object(ci, 'run', return_value=(1, '', 'no SDK')): self.assertFalse(ci.ios_platform_installed())

    def test_ready_to_build_is_ok_before_the_first_install(self):   # docs/frontends.md: exit 0 when every item that a build needs is ok
        rep = run_status(ready(installed={}))
        self.assertEqual(by_key(rep)['companion']['code'], 'companion.not_installed')
        self.assertTrue(rep['ok'])

    def test_a_device_that_does_not_say_is_not_a_device_without_the_companion(self):
        it = by_key(run_status(ready(installed=None)))['companion']
        self.assertEqual((it['state'], it['code']), ('unknown', 'companion.install_unknown'))

    def test_the_companion_of_any_team_is_found_with_its_version(self):
        def apps(*rows, code=0):
            def fake(cmd, timeout=60):
                if not code: Path(cmd[cmd.index('--json-output') + 1]).write_text(json.dumps({'result': {'apps': list(rows)}}))
                return code, '', ''
            return fake
        mine = {'bundleIdentifier': ci.BUNDLE_ID, 'bundleVersion': '1', 'version': '2.2.0'}
        variant = {**mine, 'bundleIdentifier': di.team_variant(ci.BUNDLE_ID, TEAM)}   # what every team but the first signs it as
        for app in (mine, variant):
            with mock.patch.object(ci, 'run', side_effect=apps({'bundleIdentifier': ci.BUNDLE_ID + '.widgets'}, app)):
                self.assertEqual(ci.installed_on(UDID), {'version': '2.2.0', 'bundle': app['bundleIdentifier']})
        with mock.patch.object(ci, 'run', side_effect=apps({'bundleIdentifier': 'com.example.other'})): self.assertEqual(ci.installed_on(UDID), {})
        with mock.patch.object(ci, 'run', side_effect=apps(code=1)): self.assertIsNone(ci.installed_on(UDID))

    def test_a_device_that_is_paired_but_away_or_too_old_or_with_developer_mode_off(self):
        away = run_status(ready(devices=[device(transport='none')]))
        self.assertEqual(by_key(away)['device']['code'], 'companion.device_unreachable')
        self.assertEqual(by_key(away)['os']['state'], 'blocked')
        old = run_status(ready(devices=[device(os_version='18.6')]))
        self.assertEqual(by_key(old)['os']['code'], 'companion.os_too_old')
        off = run_status(ready(devices=[device(mode=False)]))
        self.assertEqual(by_key(off)['developer_mode']['code'], 'companion.developer_mode_off')
        unknown = run_status(ready(devices=[device(mode=None)]))
        self.assertEqual(by_key(unknown)['developer_mode']['state'], 'unknown')

    def test_no_devicectl_is_an_unknown_device_with_its_reason(self):
        rep = run_status(ready(devices=di.InstallError('no devicectl here')))
        self.assertEqual(by_key(rep)['device']['state'], 'unknown')
        self.assertEqual(by_key(rep)['device']['code'], 'companion.device_unknown')

    def test_the_expiry_of_an_installed_companion_warns_two_days_before_and_says_when_it_ended(self):
        soon = (NOW + timedelta(days=1)).strftime('%Y-%m-%dT%H:%M:%SZ')
        rep = run_status(ready(), record={'device': UDID, 'device_name': 'Fixture iPhone', 'version': '0.2.0', 'expires': soon, 'team_kind': 'free'})
        self.assertTrue(rep['companion']['warn'])
        self.assertEqual(by_key(rep)['team_kind']['code'], 'companion.team_free')
        self.assertEqual((by_key(rep)['expiry']['code'], by_key(rep)['expiry']['reason']), ('companion.expires', 'The signature works until 2027-01-11 (days left: 1)'))
        ended = (NOW - timedelta(days=1)).strftime('%Y-%m-%dT%H:%M:%SZ')
        rep = run_status(ready(), record={'device': UDID, 'expires': ended, 'team_kind': 'free'})
        self.assertEqual(by_key(rep)['expiry']['state'], 'missing')
        self.assertEqual(by_key(rep)['expiry']['code'], 'companion.expired')
        far = (NOW + timedelta(days=6)).strftime('%Y-%m-%dT%H:%M:%SZ')
        rep = run_status(ready(), record={'device': UDID, 'expires': far, 'team_kind': 'paid'})
        self.assertFalse(rep['companion']['warn'])
        self.assertEqual(by_key(rep)['team_kind']['code'], 'companion.team_paid')
        hours = (NOW + timedelta(hours=5)).strftime('%Y-%m-%dT%H:%M:%SZ')
        self.assertEqual(by_key(run_status(ready(), record={'device': UDID, 'expires': hours}))['expiry']['code'], 'companion.expires_today')
        self.assertEqual(by_key(run_status(ready(), record={'device': UDID, 'expires': 'soon'}))['expiry']['state'], 'unknown')   # a record written by hand is no traceback

    def test_each_device_has_its_own_end(self):
        def end(days): return (NOW + timedelta(days=days)).strftime('%Y-%m-%dT%H:%M:%SZ')
        with tempfile.TemporaryDirectory(prefix='aethernx-companion-two-') as tmp:
            for udid, name, days in (('IPAD-OLD', 'Old iPad', -30), (UDID, 'Fixture iPhone', 1), ('IPAD', 'Fixture iPad', 5)):
                ci.write_record(Path(tmp), device=udid, device_name=name, version='2.2.0', expires=end(days), team_kind='free')
            ci.write_record(Path(tmp), device='IPAD', device_name='Fixture iPad', version='2.2.0', expires=end(6), team_kind='free')   # again: it replaces its own
            record = ci.read_record(Path(tmp))
        self.assertEqual([r['device_name'] for r in ci.records(record)], ['Fixture iPad', 'Fixture iPhone', 'Old iPad'])
        rep = run_status(ready(), record=record)   # the iPhone is connected: the iPad's later end is not its own
        self.assertEqual((rep['companion']['device_name'], by_key(rep)['expiry']['reason']), ('Fixture iPhone', 'The signature works until 2027-01-11 (days left: 1)'))
        rep = run_status(ready(devices=[]), record=record)   # none connected: the one that ends first is the one to warn of
        self.assertEqual((rep['companion']['device_name'], rep['companion']['warn']), ('Fixture iPhone', True))
        other = {**device(), 'udid': 'NEW'}
        self.assertEqual(by_key(run_status(ready(devices=[other]), record=record))['expiry']['state'], 'unknown')   # a device nothing was installed on from here

    def test_status_json_is_stable_and_round_trips(self):
        rep = run_status(ready(), record=None)
        self.assertEqual(rep['version'], 1)
        out = json.loads(json.dumps(rep, ensure_ascii=False))
        self.assertEqual([i['key'] for i in out['items']], [i['key'] for i in rep['items']])
        for it in out['items']: self.assertEqual(set(it) >= {'key', 'state', 'ok', 'code', 'reason'}, True)


class Profiles(unittest.TestCase):
    def test_a_free_team_profile_lasts_seven_days_and_a_paid_one_a_year(self):
        created = datetime(2027, 1, 1, tzinfo=timezone.utc)
        self.assertEqual(ci.team_kind({'CreationDate': created, 'ExpirationDate': created + timedelta(days=7)}), 'free')
        self.assertEqual(ci.team_kind({'CreationDate': created, 'ExpirationDate': created + timedelta(days=365)}), 'paid')
        self.assertIsNone(ci.team_kind({'CreationDate': created, 'ExpirationDate': created + timedelta(days=30)}))   # neither: not guessed
        self.assertIsNone(ci.team_kind({}))

    def test_the_record_of_an_install_is_written_and_read_back(self):
        with tempfile.TemporaryDirectory(prefix='aethernx-companion-test-') as tmp:
            created = datetime(2027, 1, 1, tzinfo=timezone.utc)
            profile = {'CreationDate': created, 'ExpirationDate': created + timedelta(days=7)}
            facts = ci.record_from(profile, device(), '0.2.0', {'name': 'Fixture Person'})
            ci.write_record(Path(tmp), **facts)
            back = ci.read_record(Path(tmp))
            self.assertEqual(back['team_kind'], 'free')
            self.assertEqual(back['expires'], '2027-01-08T00:00:00Z')
            self.assertEqual(back['device_name'], 'Fixture iPhone')
            self.assertEqual(back['version'], '0.2.0')
            self.assertNotIn('team', back)   # the team's ID is never written to the record
            self.assertIsNone(ci.read_record(Path(tmp) / 'missing'))


class Commands(unittest.TestCase):
    def test_a_signed_build_asks_for_the_team_and_the_app_group_and_nothing_else(self):
        cmd = ci.compile_app(Path('/tmp/work'), team=TEAM, identifier=None, entitlements=(True, True), device=UDID)
        self.assertIn('-allowProvisioningUpdates', cmd)
        self.assertIn(f'id={UDID}', cmd)
        self.assertIn(f'DEVELOPMENT_TEAM={TEAM}', cmd)
        self.assertIn(f"COMPANION_APP_ENTITLEMENTS={ci.ENTITLEMENTS / 'Player.entitlements'}", cmd)   # the App Group, and the memory a game that runs inside needs
        self.assertIn(f"COMPANION_WIDGET_ENTITLEMENTS={ci.ENTITLEMENTS / 'AppGroup.entitlements'}", cmd)
        self.assertFalse([c for c in cmd if c.startswith('COMPANION_BUNDLE_ID=')])
        self.assertEqual(cmd[-1], 'build')

    def test_every_build_carries_the_releases_version(self):   # the project's own is a placeholder, and What's New shows the entry of the version it is built as
        version = f"MARKETING_VERSION={(REPO / 'VERSION').read_text().strip()}"
        self.assertIn(version, ci.compile_app(Path('/tmp/work'), unsigned=True))
        self.assertIn(version, ci.compile_app(Path('/tmp/work'), team=TEAM, device=UDID))

    def test_the_unsigned_ipa_build_asks_for_no_account_at_all(self):
        cmd = ci.compile_app(Path('/tmp/work'), unsigned=True)
        self.assertIn('CODE_SIGNING_ALLOWED=NO', cmd)
        self.assertIn('iphoneos', cmd)
        self.assertNotIn('-allowProvisioningUpdates', cmd)
        self.assertFalse([c for c in cmd if c.startswith('DEVELOPMENT_TEAM=')])

    def test_the_app_group_refusal_is_its_own_kind_and_other_refusals_keep_the_game_kinds(self):
        out = "error: Provisioning profile doesn't include the com.apple.security.application-groups entitlement."
        for words in (out, "error: An App Group with Identifier 'group.io.github.icosisenpai.aethernx' is not available. Please enter a different string.",
                      'error: Provisioning profile "x" doesn\'t support the App Groups capability.',
                      'error: Personal development teams, including "Fixture Person", do not support the App Groups capability.',
                      'error: Provisioning profile "x" doesn\'t match the entitlements file\'s value for the com.apple.security.application-groups entitlement.'):
            with self.subTest(words=words[:60]): self.assertEqual(ci.classify(words)[0], 'app_group')
        self.assertEqual(ci.classify('error: No Accounts: Add a new account in Accounts settings.\n' + out)[0], 'account')   # its consequence, not a team without the group
        self.assertEqual(ci.classify('error: Provisioning profile doesn\'t include the Increased Memory Limit capability')[0], 'memory')
        self.assertEqual(ci.classify('nothing known')[0], '')


class Install(unittest.TestCase):
    def install(self, outputs, *, profile=None, device_says=(0, 'installed'), before=None, as_json=False):
        """Runs install() with stand-ins: each xcodebuild run gives the next output (its exit code 1 when it has error text); the app folder is made by the
        last successful run; devicectl's install succeeds. Returns (exit code, the commands run, the record written)"""
        ran = []
        work = Path(tempfile.mkdtemp(prefix='aethernx-companion-install-'))
        self.addCleanup(lambda: __import__('shutil').rmtree(work, ignore_errors=True))
        app = work / 'derived' / 'Build' / 'Products' / 'Release-iphoneos' / ci.APP_NAME
        (app / 'PlugIns').mkdir(parents=True)
        queue = list(outputs)

        def fake_stream(cmd, on_line, log=None, env=None, limit=None):
            ran.append(cmd)
            if cmd[0] == 'xcrun':   # devicectl install
                return device_says
            self.assertGreater(limit or 0, 0)
            text = queue.pop(0) if queue else ''
            if not text: (app / 'Info.plist').write_bytes(b'')   # a success makes the app
            return (1 if text else 0), text

        with mock.patch.object(ci, 'work_root', return_value=work), mock.patch.object(ci, 'generate_project', return_value=ci.PROJECT), \
             mock.patch.object(di, 'list_devices', return_value=[device()]), mock.patch.object(ci, 'signed_before', return_value=before or {}), \
             mock.patch.object(di, 'stream', side_effect=fake_stream), mock.patch.object(ci, 'team_name', return_value='Fixture Person'), \
             mock.patch.object(ci, 'installed_profile', return_value=profile or {}), mock.patch.object(ci, '_version_of', return_value='2.2.0'), \
             mock.patch.object(di, 'screen_locked', return_value=False), mock.patch.object(di, 'api_key_args', return_value=[]), \
             contextlib.redirect_stdout(io.StringIO()) as said:
            code = ci.install(device=None, team=None if before else TEAM, as_json=as_json, environ={})
            record = ci.read_record(work)
        self.said = said.getvalue()
        return code, ran, record

    def test_a_clean_install_builds_once_installs_and_records_the_expiry(self):
        created = datetime(2027, 1, 1, tzinfo=timezone.utc)
        code, ran, record = self.install([''], profile={'CreationDate': created, 'ExpirationDate': created + timedelta(days=7)})
        self.assertEqual(code, 0)
        self.assertEqual(len(ran), 2)   # the build, then devicectl's install
        self.assertEqual(ran[1][:3], ['xcrun', 'devicectl', 'device'])
        self.assertEqual(record['team_kind'], 'free')
        self.assertEqual(record['expires'], '2027-01-08T00:00:00Z')

    def test_a_team_without_the_app_group_builds_without_it_and_says_so(self):
        refused = "error: Provisioning profile 'x' doesn't include the com.apple.security.application-groups entitlement"
        code, ran, record = self.install([refused, ''])
        self.assertEqual(code, 0)
        self.assertIn(f"COMPANION_APP_ENTITLEMENTS={ci.ENTITLEMENTS / 'Memory.entitlements'}", ran[1])   # the second run signs without the App Group, and keeps the memory limit
        self.assertIn('COMPANION_WIDGET_ENTITLEMENTS=', ran[1])

    def test_a_bundle_identifier_of_another_team_is_signed_with_the_team_variant(self):
        taken = "error: Bundle identifier 'io.github.icosisenpai.aethernx.companion' cannot be registered to your development team"
        code, ran, _ = self.install([taken, ''])
        self.assertEqual(code, 0)
        variant = di.team_variant(ci.BUNDLE_ID, TEAM)
        self.assertIn(f'COMPANION_BUNDLE_ID={variant}', ran[1])
        self.assertEqual(variant, ci.BUNDLE_ID + '.' + TEAM.lower())

    def test_a_renewal_keeps_the_team_and_the_identifier_of_the_last_build(self):
        '''Two certificates on this Mac: another team, or its own identifier again, would be a second app beside the one with the person's pairing'''
        variant = di.team_variant(ci.BUNDLE_ID, TEAM)
        with mock.patch.object(di, 'signing_teams', return_value=[{'id': 'Z9Z9Z9Z9Z9', 'name': 'Other'}, {'id': TEAM, 'name': 'Fixture Person'}]):
            pick = di.pick_team
            with mock.patch.object(di, 'pick_team', side_effect=lambda wanted, saved=None: pick(wanted, saved, teams=di.signing_teams)):
                code, ran, _ = self.install([''], before={'team': TEAM, 'bundle': variant})
        self.assertEqual((code, len(ran)), (0, 2))   # signed at the first try
        self.assertIn(f'DEVELOPMENT_TEAM={TEAM}', ran[0])
        self.assertIn(f'COMPANION_BUNDLE_ID={variant}', ran[0])

    def test_what_the_last_build_was_signed_as_is_read_from_the_app(self):
        with tempfile.TemporaryDirectory(prefix='aethernx-companion-before-') as tmp:
            app = ci.built_app(Path(tmp)); app.mkdir(parents=True)
            self.assertEqual(ci.signed_before(Path(tmp)), {})
            (app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleIdentifier': 'x.y'}))
            with mock.patch.object(ci, 'installed_profile', return_value={'TeamIdentifier': [TEAM]}): self.assertEqual(ci.signed_before(Path(tmp)), {'team': TEAM, 'bundle': 'x.y'})

    def test_a_free_accounts_three_apps_are_told_when_the_device_refuses(self):
        '''This limit is the device's: signing passes, and devicectl gives the refusal'''
        refused = 'ERROR: Application verification failed: This device has reached the maximum number of installed apps using a free developer profile'
        code, _, record = self.install([''], device_says=(1, refused), as_json=True)
        events = [json.loads(x) for x in self.said.splitlines()]
        self.assertEqual((code, record), (1, None))
        self.assertEqual([e['kind'] for e in events if e['ev'] == 'failure'], ['free_limit'])
        code, _, _ = self.install([''], device_says=(1, 'ERROR: the device was disconnected'), as_json=True)
        self.assertEqual([json.loads(x)['kind'] for x in self.said.splitlines() if '"failure"' in x], ['other'])

    def test_a_renewal_that_changed_nothing_says_so(self):
        now = datetime.now(timezone.utc)
        code, _, record = self.install([''], profile={'CreationDate': now - timedelta(days=6), 'ExpirationDate': now + timedelta(days=1)})
        self.assertEqual((code, record['team_kind']), (0, 'free'))
        self.assertIn(f"The signature still ends on {record['expires'][:10]}", self.said)
        self.install([''], profile={'CreationDate': now, 'ExpirationDate': now + timedelta(days=7)})
        self.assertNotIn('still ends', self.said)

    def test_a_tool_that_never_ends_is_stopped_and_named(self):
        self.assertIn('45 minutes', ci.exit_reason(di.TIMED_OUT, ci.SIGN_LIMIT, 'xcodebuild', 'x'))
        self.assertEqual(ci.exit_reason(65, ci.SIGN_LIMIT, 'xcodebuild', 'x'), 'x')

    def test_a_refusal_that_no_retry_can_pass_stops_with_its_fix(self):
        free_limit = 'error: maximum number of apps for free development profiles reached'
        code, ran, record = self.install([free_limit])
        self.assertEqual(code, 1)
        self.assertEqual(len(ran), 1)
        self.assertIsNone(record)   # nothing installed, no record

    def test_the_stand_ins_never_reach_the_real_xcodebuild_with_account_updates(self):
        # every run above went through the stand-in of di.stream: the list of commands is what would have run
        code, ran, _ = self.install([''])
        self.assertEqual([c[0] for c in ran], ['xcodebuild', 'xcrun'])
        self.assertTrue(all(c[0] == 'xcodebuild' or c[1] == 'devicectl' for c in ran))


class Ipa(unittest.TestCase):
    def test_the_zip_holds_the_app_and_its_widget_with_modes_and_without_resource_forks(self):
        with tempfile.TemporaryDirectory(prefix='aethernx-ipa-zip-') as tmp:
            root = Path(tmp) / 'Payload' / ci.APP_NAME
            (root / 'PlugIns' / 'W.appex').mkdir(parents=True)
            exe = root / 'AetherNXCompanion'; exe.write_bytes(b'\xcf\xfa\xed\xfe'); exe.chmod(0o755)
            (root / 'PlugIns' / 'W.appex' / 'W').write_bytes(b'x')
            out = Path(tmp) / 'out.ipa'
            ci.write_zip(Path(tmp) / 'Payload', out)
            with zipfile.ZipFile(out) as z:
                names = z.namelist()
                self.assertIsNone(z.testzip())
                self.assertFalse(any(n.startswith('__MACOSX') for n in names))
                self.assertIn(f'Payload/{ci.APP_NAME}/PlugIns/W.appex/W', names)
                mode = z.getinfo(f'Payload/{ci.APP_NAME}/AetherNXCompanion').external_attr >> 16
                self.assertEqual(mode & 0o777, 0o755)

    def test_a_person_s_folder_in_a_file_is_found_and_the_shipped_check_names_it(self):
        with tempfile.TemporaryDirectory(prefix='aethernx-ipa-paths-') as tmp:
            app = Path(tmp) / ci.APP_NAME
            app.mkdir()
            (app / 'ok.txt').write_text('nothing here')
            self.assertEqual(ci.personal_paths(app), [])
            (app / 'leak.txt').write_text(f'built in {ci.ROOT}/companion')
            self.assertEqual(ci.personal_paths(app), ['leak.txt'])
            (app / 'leak.txt').write_text('built in /Volumes/Someone/work/derived-ipa')
            self.assertEqual(ci.personal_paths(app, '/Volumes/Someone/work'), ['leak.txt'])

    def test_the_ipa_carries_no_signature_and_a_stop_leaves_no_half_of_one(self):
        '''A signed build and the unsigned one never share a folder: Xcode would leave the person's profile (their name, team and devices) in what the IPA is made of'''
        self.assertNotEqual(ci.built_app('/w'), ci.built_app('/w', unsigned=True))
        with tempfile.TemporaryDirectory(prefix='aethernx-ipa-signed-') as tmp:
            app = ci.built_app(Path(tmp), unsigned=True)
            for name in ('Info.plist', 'embedded.mobileprovision', '_CodeSignature/CodeResources', 'PlugIns/W.appex/Info.plist', 'PlugIns/W.appex/embedded.mobileprovision'):
                (app / name).parent.mkdir(parents=True, exist_ok=True); (app / name).write_bytes(b'x')
            with mock.patch.object(ci, 'work_root', return_value=Path(tmp)), mock.patch.object(ci, 'generate_project', return_value=ci.PROJECT), \
                 mock.patch.object(di, 'stream', return_value=(0, '')), contextlib.redirect_stdout(io.StringIO()):
                out = ci.build_ipa(tmp)   # a folder: the IPA goes into it under its own name
                with zipfile.ZipFile(out) as z: names = z.namelist()
                self.assertEqual(sorted(names), [f'Payload/{ci.APP_NAME}/Info.plist', f'Payload/{ci.APP_NAME}/PlugIns/W.appex/Info.plist'])
                out.unlink()
                with mock.patch.object(zipfile.ZipFile, 'writestr', side_effect=OSError(28, 'No space left on device')):
                    with self.assertRaises(ci.CompanionError): ci.build_ipa(tmp)
            self.assertEqual([p.name for p in Path(tmp).iterdir() if p.is_file() and p.suffix != '.log'], [])

    def test_the_unsigned_build_refuses_a_missing_widget_and_names_the_stop(self):
        work = Path(tempfile.mkdtemp(prefix='aethernx-ipa-widget-'))
        self.addCleanup(lambda: __import__('shutil').rmtree(work, ignore_errors=True))
        ci.built_app(work, unsigned=True).mkdir(parents=True)
        with mock.patch.object(ci, 'work_root', return_value=work), mock.patch.object(ci, 'generate_project', return_value=ci.PROJECT), \
             mock.patch.object(di, 'stream', return_value=(0, '')), contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaises(ci.CompanionError) as cm: ci.build_ipa(None)
        self.assertIn('widget', str(cm.exception))


class Cli(unittest.TestCase):
    def test_the_subcommands_are_routed_and_status_json_prints_the_report(self):
        buf = io.StringIO()
        with mock.patch.object(ci, 'status', return_value={'version': 1, 'ok': True, 'items': [], 'device': None, 'companion': None}), \
             contextlib.redirect_stdout(buf):
            code = ci.main(['status', '--json'])
        self.assertEqual(code, 0)
        self.assertEqual(json.loads(buf.getvalue())['version'], 1)

    def test_a_stop_and_an_error_are_told_as_the_other_commands_tell_them(self):
        for stop, code in ((KeyboardInterrupt(), 130), (di.Stopped(15), 143), (di.Stopped(1), 129)):
            with mock.patch.object(ci, 'build_ipa', side_effect=stop): self.assertEqual(ci.main(['ipa']), code)
        out, err = io.StringIO(), io.StringIO()
        with mock.patch.object(ci, 'build_ipa', side_effect=ci.CompanionError(ci.T('companion.no_xcodegen'))), mock.patch.dict('os.environ', {'AETHERNX_JSON_ERRORS': '1'}), \
             contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            self.assertEqual(ci.main(['ipa', '--progress', 'json']), 1)
        self.assertEqual(json.loads(out.getvalue())['msg_i18n']['code'], 'companion.no_xcodegen')
        self.assertEqual(json.loads(err.getvalue().splitlines()[-1])['msg_i18n']['code'], 'companion.no_xcodegen')
        with mock.patch.object(ci, 'build_ipa', side_effect=PermissionError(13, 'Permission denied')), contextlib.redirect_stderr(err): self.assertEqual(ci.main(['ipa']), 1)

    def test_a_missing_xcodegen_is_a_named_step_not_a_crash(self):
        with mock.patch.object(ci, 'xcodegen_path', return_value=None):
            with self.assertRaises(ci.CompanionError) as cm: ci.generate_project()
        self.assertIn('brew install xcodegen', str(cm.exception))


if __name__ == '__main__':
    unittest.main()
