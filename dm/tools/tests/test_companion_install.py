"""./aethernx companion (scripts/companion_install.py): the status items and their states, the signing command and its retries (App Group, another team's
identifier), the install's record and expiry, the unsigned IPA's contents and its check for a person's paths. Stand-ins for xcodebuild, devicectl, security and
xcrun only: no device, account, keychain or Xcode is used, and no command reaches xcodebuild with -allowProvisioningUpdates except as a stub's argument."""
import contextlib
import importlib.util
import io
import json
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
    tools = {'version': ('Xcode 27.3', ''), 'selected': '/Applications/Xcode.app/Contents/Developer', 'license': True, 'platform': True,
             'xcodegen': '/opt/homebrew/bin/xcodegen', 'teams': [{'id': TEAM, 'name': 'Fixture Person', 'identity': 'Apple Development: x'}],
             'devices': [device()], 'installed': {'version': '0.2.0', 'bundle': ci.BUNDLE_ID}}
    tools.update(over)
    return tools


def run_status(tools, record=None):
    with contextlib.ExitStack() as st:
        st.enter_context(mock.patch.object(ci, 'xcode_version', return_value=tools['version']))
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
        rep = run_status(ready(version=('', 'no Xcode'), selected='/Library/Developer/CommandLineTools', license=False, platform=False, xcodegen=None,
                               teams=[], devices=[], installed=None))
        items = by_key(rep)
        self.assertEqual(items['xcode']['state'], 'missing')
        self.assertEqual(items['xcode']['code'], 'companion.xcode_missing')
        self.assertEqual(items['xcode_selected']['state'], 'blocked')   # without Xcode there is no selection to check yet
        self.assertEqual(items['xcode_license']['state'], 'blocked')
        self.assertEqual(items['ios_platform']['state'], 'blocked')
        self.assertEqual(items['xcodegen']['code'], 'companion.xcodegen_missing')
        self.assertEqual(items['xcodegen']['fix'], 'brew install xcodegen')
        self.assertEqual(items['account']['code'], 'companion.account_missing')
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
        self.assertEqual(items['xcode_license']['code'], 'companion.license_missing')
        self.assertEqual(items['ios_platform']['code'], 'companion.platform_missing')
        self.assertFalse(rep['ok'])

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
        self.assertEqual(by_key(rep)['expiry']['code'], 'companion.expires')
        ended = (NOW - timedelta(days=1)).strftime('%Y-%m-%dT%H:%M:%SZ')
        rep = run_status(ready(), record={'device': UDID, 'expires': ended, 'team_kind': 'free'})
        self.assertEqual(by_key(rep)['expiry']['state'], 'missing')
        self.assertEqual(by_key(rep)['expiry']['code'], 'companion.expired')
        far = (NOW + timedelta(days=6)).strftime('%Y-%m-%dT%H:%M:%SZ')
        rep = run_status(ready(), record={'expires': far, 'team_kind': 'paid'})
        self.assertFalse(rep['companion']['warn'])
        self.assertEqual(by_key(rep)['team_kind']['code'], 'companion.team_paid')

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
        cmd = ci.compile_app(Path('/tmp/work'), team=TEAM, identifier=None, entitlements=str(ci.ENTITLEMENTS), device=UDID)
        self.assertIn('-allowProvisioningUpdates', cmd)
        self.assertIn(f'id={UDID}', cmd)
        self.assertIn(f'DEVELOPMENT_TEAM={TEAM}', cmd)
        self.assertIn(f'CODE_SIGN_ENTITLEMENTS={ci.ENTITLEMENTS}', cmd)
        self.assertFalse([c for c in cmd if c.startswith('COMPANION_BUNDLE_ID=')])
        self.assertEqual(cmd[-1], 'build')

    def test_the_unsigned_ipa_build_asks_for_no_account_at_all(self):
        cmd = ci.compile_app(Path('/tmp/work'), unsigned=True)
        self.assertIn('CODE_SIGNING_ALLOWED=NO', cmd)
        self.assertIn('iphoneos', cmd)
        self.assertNotIn('-allowProvisioningUpdates', cmd)
        self.assertFalse([c for c in cmd if c.startswith('DEVELOPMENT_TEAM=')])

    def test_the_app_group_refusal_is_its_own_kind_and_other_refusals_keep_the_game_kinds(self):
        out = "error: Provisioning profile doesn't include the com.apple.security.application-groups entitlement."
        self.assertEqual(ci.classify(out)[0], 'app_group')
        self.assertEqual(ci.classify('error: Provisioning profile doesn\'t include the Increased Memory Limit capability')[0], 'memory')
        self.assertEqual(ci.classify('nothing known')[0], '')


class Install(unittest.TestCase):
    def install(self, outputs, *, mode_ok=True, profile=None):
        """Runs install() with stand-ins: each xcodebuild run gives the next output (its exit code 1 when it has error text); the app folder is made by the
        last successful run; devicectl's install succeeds. Returns (exit code, the commands run, the record written)"""
        ran = []
        work = Path(tempfile.mkdtemp(prefix='aethernx-companion-install-'))
        self.addCleanup(lambda: __import__('shutil').rmtree(work, ignore_errors=True))
        app = work / 'derived' / 'Build' / 'Products' / 'Release-iphoneos' / ci.APP_NAME
        (app / 'PlugIns').mkdir(parents=True)
        queue = list(outputs)

        def fake_stream(cmd, on_line, log=None, env=None):
            ran.append(cmd)
            if cmd[0] == 'xcrun':   # devicectl install
                return 0, 'installed'
            text = queue.pop(0) if queue else ''
            if not text: (app / 'Info.plist').write_bytes(b'')   # a success makes the app
            return (1 if text else 0), text

        with mock.patch.object(ci, 'work_root', return_value=work), mock.patch.object(ci, 'generate_project', return_value=ci.PROJECT), \
             mock.patch.object(di, 'list_devices', return_value=[device()]), mock.patch.object(di, 'pick_team', return_value=TEAM), \
             mock.patch.object(di, 'stream', side_effect=fake_stream), mock.patch.object(ci, 'team_name', return_value='Fixture Person'), \
             mock.patch.object(ci, 'installed_profile', return_value=profile or {}), mock.patch.object(ci, '_version_of', return_value='0.2.0'), \
             mock.patch.object(di, 'screen_locked', return_value=False), mock.patch.object(di, 'api_key_args', return_value=[]), \
             contextlib.redirect_stdout(io.StringIO()):
            code = ci.install(device=None, team=TEAM, environ={})
            record = ci.read_record(work)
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
        self.assertIn('CODE_SIGN_ENTITLEMENTS=', ran[1])   # the second run signs with no entitlements file: no App Group
        self.assertNotIn(f'CODE_SIGN_ENTITLEMENTS={ci.ENTITLEMENTS}', ran[1])

    def test_a_bundle_identifier_of_another_team_is_signed_with_the_team_variant(self):
        taken = "error: Bundle identifier 'io.github.icosisenpai.aethernx.companion' cannot be registered to your development team"
        code, ran, _ = self.install([taken, ''])
        self.assertEqual(code, 0)
        variant = di.team_variant(ci.BUNDLE_ID, TEAM)
        self.assertIn(f'COMPANION_BUNDLE_ID={variant}', ran[1])
        self.assertEqual(variant, ci.BUNDLE_ID + '.' + TEAM.lower())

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

    def test_the_unsigned_build_refuses_a_missing_widget_and_names_the_stop(self):
        work = Path(tempfile.mkdtemp(prefix='aethernx-ipa-widget-'))
        self.addCleanup(lambda: __import__('shutil').rmtree(work, ignore_errors=True))
        (work / 'derived' / 'Build' / 'Products' / 'Release-iphoneos' / ci.APP_NAME).mkdir(parents=True)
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

    def test_a_missing_xcodegen_is_a_named_step_not_a_crash(self):
        with mock.patch.object(ci, 'xcodegen_path', return_value=None):
            with self.assertRaises(ci.CompanionError) as cm: ci.generate_project()
        self.assertIn('brew install xcodegen', str(cm.exception))


if __name__ == '__main__':
    unittest.main()
