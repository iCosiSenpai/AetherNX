#!/usr/bin/env python3
"""AetherNX Companion on an iPhone or iPad: ./aethernx companion status | install | ipa (docs/companion.md, Install it on your iPhone or iPad).

status  says what the guide needs, one item at a time (Xcode, its license, the iOS platform, an Apple account, a device and its Developer Mode, the
        Companion on it, and until when its signature works), each with a state, a reason and a fix, as JSON for Studio's guide.
install builds the Companion for the device, signs it with the person's own Apple team and installs it: the same signing and install route as a game's
        (scripts/device_install.py: sign_command, classify, pick_device, pick_team, Report). The App Group is asked for first and left out when the team
        cannot carry it; the widgets then show their neutral state.
ipa     builds an unsigned IPA for a sideloading tool (SideStore, AltStore, Sideloadly), which signs it with the user's own account.

Nothing is signed or installed unless the person runs install. The records of an install (device, date, version, expiry, team kind) are kept in the
companion's build folder, beside its Xcode project, never in the person's preferences.
"""
import contextlib
import json
import os
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path: sys.path.insert(0, str(HERE))
import device_install as di   # noqa: E402 (the game install's devices, teams, signing and failures, shared)
from tool_messages import T   # noqa: E402 (the tool's messages by code, Messages in the person's language)
import messages   # noqa: E402 (dm/tools, put on the path by tool_messages)

COMPANION = ROOT / 'companion'
SPEC = COMPANION / 'project.yml'
PROJECT = COMPANION / 'AetherNXCompanion.xcodeproj'
SCHEME = 'AetherNXCompanion'
APP_NAME = 'AetherNXCompanion.app'
BUNDLE_ID = 'io.github.icosisenpai.aethernx.companion'
ENTITLEMENTS = COMPANION / 'Entitlements'
# What the app and its widgets are signed with, by what the team can sign: the App Group for the widgets, and the memory limit for the games that run in the app
APP_ENTITLEMENTS = {(True, True): 'Player.entitlements', (True, False): 'AppGroup.entitlements', (False, True): 'Memory.entitlements', (False, False): ''}   # (group, memory)
MIN_OS = (26, 0)               # the Companion's deployment target (companion/project.yml)
FREE_LIFETIME = timedelta(days=7)   # a Personal Team's provisioning profile (developer.apple.com, compare memberships)
EXPIRY_WARNING = timedelta(days=2)  # Studio's one gentle notice starts this long before the end
RECORD = 'install.json'
# A team that cannot carry the App Group: its profile lacks it, a free team is refused the capability, or the group belongs to another team (an identifier has one owner,
# so for every team but the first the Companion's own group is "not available")
APP_GROUP_FAILURE = (r"doesn't (?:include|support) the App Groups capability|do not support the App Groups capability|"
                     r"doesn't include the com\.apple\.security\.application-groups entitlement|"
                     r"doesn't match the entitlements file's value for the com\.apple\.security\.application-groups entitlement|"
                     r"(?:App|Application) Group with Identifier '[^'\n]*' is not available|application-groups.*(?:is not available|cannot be)")
PLATFORM_MISSING = r'platform:iOS,[^\n]*error: ?iOS [\d.]+ is not installed'   # xcodebuild -showdestinations, with the SDK there and its platform not downloaded
# How long a tool may take before it is stopped: a first build waits for Xcode to prepare the device and for the person to answer the keychain's question
SIGN_LIMIT, INSTALL_LIMIT, IPA_LIMIT = 45 * 60, 10 * 60, 30 * 60


class CompanionError(Exception):
    """A message that stops a command: its text is a Message (T), so a front end shows it in the person's language"""


def work_root():   # the build folders of the companion's device builds (beside the project, never committed: build/ is ignored)
    return Path(os.environ.get('AETHERNX_COMPANION_WORK') or ROOT / 'build' / 'companion-device').expanduser()


def run(cmd, timeout=60):
    return di.run_text(cmd, timeout=timeout)


# ---- the tools ----

def xcode_version():
    """The version of the Xcode the command-line tools use ('27.3'), or '' when xcodebuild does not answer: no Xcode, or one that is not selected (xcode_app says which)"""
    code, out, _ = run(['xcodebuild', '-version'], timeout=40)
    m = re.match(r'\s*Xcode\s+(\S+)', out) if code == 0 else None
    return m[1] if m else ''


def xcode_app(folder='/Applications'):
    """(path, version) of the newest Xcode on this Mac, selected or not, or None: in Applications, else where Spotlight knows one"""
    apps = list(Path(folder).glob('Xcode*.app'))
    if not apps:
        _, out, _ = run(['/usr/bin/mdfind', "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'"], timeout=15)
        apps = [Path(x) for x in out.splitlines() if x.endswith('.app')]
    found = []
    for app in apps:
        try: info = plistlib.loads((app / 'Contents' / 'Info.plist').read_bytes())
        except (OSError, ValueError, plistlib.InvalidFileException): continue
        if info.get('CFBundleIdentifier') == 'com.apple.dt.Xcode': found.append((parse_version(info.get('CFBundleShortVersionString')) or (0, 0), str(app), str(info.get('CFBundleShortVersionString') or '')))
    return max(found)[1:] if found else None


def xcode_selected():
    code, out, _ = run(['xcode-select', '-p'], timeout=20)
    return out.strip() if code == 0 else ''


def first_launch_done():
    code, _, _ = run(['xcodebuild', '-checkFirstLaunchStatus'], timeout=90)
    return code == 0


def ios_platform_installed():
    """Whether Xcode can build for a device. The SDK is inside Xcode and says nothing: the platform is a download of its own, with the runtime of the SDK's version in it.
    Where that runtime is not listed, xcodebuild is asked, since it is the one that refuses"""
    code, sdk, _ = run(['xcrun', '--sdk', 'iphoneos', '--show-sdk-version'], timeout=40)
    if code: return False
    _, out, _ = run(['xcrun', 'simctl', 'list', 'runtimes', '--json'], timeout=40)
    with contextlib.suppress(ValueError, AttributeError):
        if any(r.get('isAvailable') and '.iOS-' in str(r.get('identifier')) and (str(r.get('version')) + '.').startswith(sdk.strip() + '.') for r in json.loads(out).get('runtimes') or []): return True
    if not PROJECT.is_dir():
        try: generate_project()
        except CompanionError: return True   # nothing to ask with: XcodeGen is an item of its own
    _, out, err = run(['xcodebuild', '-project', str(PROJECT), '-scheme', SCHEME, '-showdestinations'], timeout=60)
    return not re.search(PLATFORM_MISSING, out + err)


def xcodegen_path():
    return shutil.which('xcodegen')


def generate_project(xcodegen=None):
    """Writes companion/AetherNXCompanion.xcodeproj from project.yml (build.sh does the same). A missing XcodeGen is a named, fixable step, not a crash"""
    tool = xcodegen or xcodegen_path()
    if not tool: raise CompanionError(T('companion.no_xcodegen'))
    try: r = subprocess.run([tool, 'generate', '--quiet'], cwd=COMPANION, capture_output=True, text=True, timeout=120)
    except (OSError, subprocess.SubprocessError) as e: raise CompanionError(T('companion.xcodegen_failed', reason=str(e))) from e
    code, out, err = r.returncode, r.stdout, r.stderr
    if code: raise CompanionError(T('companion.xcodegen_failed', reason=(err or out).strip().splitlines()[-1] if (err or out).strip() else ''))
    return PROJECT


def built_app(work, unsigned=False):
    """Where a build leaves the app. The unsigned one has a folder of its own: beside a signed build Xcode keeps what it signed, and the IPA would carry the person's
    certificate and profile (their name, their team, their devices)"""
    return derived(work, unsigned) / 'Build' / 'Products' / 'Release-iphoneos' / APP_NAME


def derived(work, unsigned=False): return Path(work) / ('derived-ipa' if unsigned else 'derived')


def release_version():   # the release's version (VERSION), which is the Companion's: its What's New shows the entry of that version. build.sh gives it the same way
    return (ROOT / 'VERSION').read_text(encoding='utf-8').strip()


# ---- the device, the account and the signature ----

def parse_version(text):
    m = re.match(r'\s*(\d+)(?:\.(\d+))?', text or '')
    return (int(m[1]), int(m[2] or 0)) if m else None


def decode_profile(path):
    """The provisioning profile's plist (embedded.mobileprovision is a CMS message around one): {} when it cannot be read"""
    code, out, _ = run(['/usr/bin/security', 'cms', '-D', '-i', str(path)], timeout=30)
    if code: return {}
    try: data = plistlib.loads(out.encode() if isinstance(out, str) else out)
    except (ValueError, plistlib.InvalidFileException): return {}
    return data if isinstance(data, dict) else {}


def team_kind(profile):
    """'free' for a Personal Team (its profile lasts seven days), 'paid' for a developer program team (a year), else None: never guessed"""
    created, expires = profile.get('CreationDate'), profile.get('ExpirationDate')
    if not isinstance(created, datetime) or not isinstance(expires, datetime): return None
    life = expires - created
    if life <= FREE_LIFETIME + timedelta(hours=1): return 'free'
    if timedelta(days=300) <= life <= timedelta(days=400): return 'paid'
    return None


def installed_profile(app):
    """The profile an app was signed with, read from the build folder's copy (the record's source)"""
    path = Path(app) / 'embedded.mobileprovision'
    return decode_profile(path) if path.is_file() else {}


def read_record(work):
    try: data = json.loads((Path(work) / RECORD).read_text())
    except (OSError, ValueError): return None
    return data if isinstance(data, dict) else None


def write_record(work, **facts):
    """The record of this install, whole or not at all; the last one of each other device stays beside it (others): each has its own end"""
    work = Path(work); work.mkdir(parents=True, exist_ok=True)
    others = [r for r in records(read_record(work)) if r.get('device') != facts.get('device')]
    path = work / RECORD
    tmp = path.with_suffix('.tmp'); tmp.write_text(json.dumps({**facts, 'others': others}, indent=1) + '\n'); tmp.replace(path)


def records(record):
    """The record of each device, the last install's first"""
    if not record: return []
    return [{k: v for k, v in record.items() if k != 'others'}, *(r for r in record.get('others') or [] if isinstance(r, dict))]


def record_for(record, udid=None, now=None):
    """The record of the device connected; with none connected, of the one whose signature ends first of those that still work, else the last install's"""
    known = records(record)
    if udid: return next((r for r in known if r.get('device') == udid), None)
    alive = [(left, i) for i, r in enumerate(known) if (left := days_left(r.get('expires'), now)) is not None and left > 0]
    return known[min(alive)[1]] if alive else next(iter(known), None)


def signed_before(work):
    """{'team', 'bundle'} of the app the last signed build left, from the app itself (the record names no team): a renewal by another team, or under another
    identifier, would be a second app beside the first"""
    app = built_app(work)
    team = next(iter(installed_profile(app).get('TeamIdentifier') or []), None)
    try: bundle = plistlib.loads((app / 'Info.plist').read_bytes()).get('CFBundleIdentifier')
    except (OSError, ValueError, AttributeError, plistlib.InvalidFileException): bundle = None
    return {'team': team, 'bundle': bundle} if team and bundle else {}


def record_from(profile, device, version, team):
    expires = profile.get('ExpirationDate')
    return {'device': device['udid'], 'device_name': device['name'], 'version': version,
            'installed': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
            'expires': expires.strftime('%Y-%m-%dT%H:%M:%SZ') if isinstance(expires, datetime) else None,
            'team_kind': team_kind(profile), 'team_name': team.get('name', '') if team else ''}


def days_left(expires, now=None):
    try: end = datetime.strptime(expires or '', '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=timezone.utc)
    except (TypeError, ValueError): return None
    return (end - (now or datetime.now(timezone.utc))).total_seconds() / 86400


OWN_ID = re.compile(re.escape(BUNDLE_ID) + r'(?:\.[a-z0-9]{10})?', re.I)   # its identifier, or that with a team's ID after it: every team but the first signs it so


def installed_on(device_udid):
    """The Companion on the device: {'version', 'bundle'}, {} when it is not there, None when the device did not say (locked, or gone meanwhile). devicectl's app list, read as JSON"""
    with tempfile.TemporaryDirectory(prefix='aethernx-companion-apps-') as tmp:
        out = Path(tmp) / 'apps.json'
        code, _, _ = run(['xcrun', 'devicectl', 'device', 'info', 'apps', '--device', device_udid, '--json-output', str(out)], timeout=60)
        if code or not out.is_file(): return None
        try: apps = json.loads(out.read_text())['result']['apps']
        except (ValueError, KeyError, TypeError): return None
    app = next((a for a in apps or [] if OWN_ID.fullmatch(str(a.get('bundleIdentifier')))), None)
    return {'version': str(app.get('version') or ''), 'bundle': app['bundleIdentifier']} if app else {}   # bundleVersion is the build's number


# ---- status ----

def item(key, state, code, args=None, fix=None, fix_args=None):
    """One line of the guide: state is ok, missing, unknown or blocked; its reason and fix are Messages (…_i18n beside them)"""
    out = {'key': key, 'state': state, 'ok': state == 'ok', 'code': code, 'reason': T(code, **(args or {}))}
    if state != 'ok' and fix: out['fix'] = T(fix, **(fix_args or {}))
    return out


OPTIONAL_ITEMS = ('team_kind', 'companion', 'expiry')   # what the guide tells a person, not what a build needs


def status(devices=None, teams=None, now=None):
    """The guide's facts, in order. Each item stands for one thing the person does, and blocked means an earlier item must be done first"""
    items = []
    version, sel = xcode_version(), xcode_selected()
    found = None if version else xcode_app()   # there, and not the one the tools use
    here = version or (found[1] if found else '')
    items.append(item('xcode', 'ok' if here else 'missing', 'companion.xcode_ok' if here else 'companion.xcode_missing', {'version': here} if here else None,
                      'companion.fix_xcode'))
    selected = '.app/' in sel and (bool(version) or bool(found) and sel.startswith(found[0] + '/'))
    if selected: items.append(item('xcode_selected', 'ok', 'companion.xcode_selected', {'path': sel}))
    elif here: items.append(item('xcode_selected', 'missing', 'companion.xcode_not_selected', {'path': sel or '-'}, 'companion.fix_xcode_selected_at', {'path': found[0] if found else '/Applications/Xcode.app'}))
    else: items.append(item('xcode_selected', 'blocked', 'companion.waits_for_xcode', None, 'companion.fix_xcode'))
    if selected:
        lic = first_launch_done()
        items.append(item('xcode_license', 'ok' if lic else 'missing', 'companion.license_ok' if lic else 'companion.license_missing', None,
                          'companion.fix_license'))
        plat = ios_platform_installed()
        items.append(item('ios_platform', 'ok' if plat else 'missing', 'companion.platform_ok' if plat else 'companion.platform_missing', None,
                          'companion.fix_platform'))
    else:
        for key in ('xcode_license', 'ios_platform'): items.append(item(key, 'blocked', 'companion.waits_for_xcode', None, 'companion.fix_xcode'))
    xg = xcodegen_path()
    items.append(item('xcodegen', 'ok' if xg else 'missing', 'companion.xcodegen_ok' if xg else 'companion.xcodegen_missing', None, 'companion.fix_xcodegen'))

    teams = teams() if teams is not None else di.signing_teams()
    if teams:
        names = ', '.join(sorted({t['name'] for t in teams}))
        items.append(item('account', 'ok', 'companion.account_ok', {'name': names}))
    else:
        items.append(item('account', 'missing', 'companion.no_certificate', None, 'companion.fix_account'))   # what was looked at: an account with no certificate yet looks the same

    record = read_record(work_root())
    kind = (record or {}).get('team_kind')
    if kind == 'free': items.append(item('team_kind', 'ok', 'companion.team_free'))
    elif kind == 'paid': items.append(item('team_kind', 'ok', 'companion.team_paid'))
    else: items.append(item('team_kind', 'unknown', 'companion.team_unknown'))

    try: devs = devices() if devices is not None else di.list_devices()
    except di.InstallError as e:
        devs = None
        items.append(item('device', 'unknown', 'companion.device_unknown', {'reason': str(e)}, 'companion.fix_device'))
    dev = None
    if devs is not None:
        reachable = [d for d in devs if d['connection'] != 'none']
        if not devs:
            items.append(item('device', 'missing', 'companion.device_none', None, 'companion.fix_device'))
        elif not reachable:
            items.append(item('device', 'missing', 'companion.device_unreachable', {'device': devs[0]['name']}, 'companion.fix_device_cable'))
        else:
            dev = reachable[0]
            items.append(item('device', 'ok', 'companion.device_ok', {'device': dev['name']}))
    if dev:
        os_ok = (parse_version(dev['os']) or (0, 0)) >= MIN_OS
        items.append(item('os', 'ok' if os_ok else 'missing', 'companion.os_ok' if os_ok else 'companion.os_too_old',
                          {'device': dev['name'], 'os': dev['os'] or '-', 'min': f'{MIN_OS[0]}'}, 'companion.fix_os'))
        dm = dev['developer_mode']
        items.append(item('developer_mode', 'ok' if dm else ('missing' if dm is False else 'unknown'),
                          'companion.developer_mode_on' if dm else ('companion.developer_mode_off' if dm is False else 'companion.developer_mode_unknown'),
                          {'device': dev['name']}, 'companion.fix_developer_mode'))
        on = installed_on(dev['udid'])
        if on is None: items.append(item('companion', 'unknown', 'companion.install_unknown', {'device': dev['name']}, 'companion.fix_device'))
        elif on: items.append(item('companion', 'ok', 'companion.installed', {'device': dev['name'], 'version': on['version']}))
        else: items.append(item('companion', 'missing', 'companion.not_installed', {'device': dev['name']}, 'companion.fix_install'))
    else:
        for key in ('os', 'developer_mode', 'companion'):
            items.append(item(key, 'blocked', 'companion.waits_for_device', None, 'companion.fix_device'))

    mine = record_for(record, dev['udid'] if dev else None, now)   # the connected device's own: another device's signature says nothing of this one's
    expires = (mine or {}).get('expires') or ''
    left = days_left(expires, now)
    if left is None: items.append(item('expiry', 'unknown', 'companion.expiry_unknown', None, 'companion.fix_install'))
    elif left <= 0: items.append(item('expiry', 'missing', 'companion.expired', {'date': expires[:10]}, 'companion.fix_renew'))
    elif left < 1: items.append(item('expiry', 'ok', 'companion.expires_today', {'date': expires[:10]}))
    else: items.append(item('expiry', 'ok', 'companion.expires', {'date': expires[:10], 'days': str(int(left))}))
    told = mine or record_for(record, None, now)
    left = days_left((told or {}).get('expires'), now)

    report = {'version': 1, 'ok': all(i['state'] == 'ok' for i in items if i['key'] not in OPTIONAL_ITEMS),
              'items': items, 'device': ({'udid': dev['udid'], 'name': dev['name'], 'os': dev['os']} if dev else None),
              'companion': ({'version': told.get('version', ''), 'expires': None if left is None else told['expires'], 'days_left': None if left is None else round(left, 2),
                             'team_kind': told.get('team_kind'), 'device_name': told.get('device_name', ''),
                             'warn': bool(left is not None and left <= EXPIRY_WARNING.total_seconds() / 86400)} if told else None)}
    return messages.annotate(report)


def cmd_status(as_json=False):
    rep = status()
    if as_json:
        print(json.dumps(rep, ensure_ascii=False, indent=1)); return 0 if rep['ok'] else 1
    for it in rep['items']:
        mark = {'ok': '✓', 'missing': '✗', 'unknown': '?', 'blocked': '–'}[it['state']]
        print(f'  {mark} {it["reason"]}')
        if it['state'] != 'ok' and it.get('fix'): print(f'      {it["fix"]}')
    return 0 if rep['ok'] else 1


# ---- the build and the install ----

def compile_app(work, *, team=None, identifier=None, entitlements=None, device=None, auth=(), unsigned=False):
    """xcodebuild for the Companion. Signed: the arguments device_install.sign_command gives a game (the same retries apply), with COMPANION_BUNDLE_ID for
    the app's identifier (the widget's is that with .widgets, project.yml) and the App Group's entitlements; unsigned: for the iPhone SDK, nothing signed."""
    output, version = str(derived(work, unsigned)), f'MARKETING_VERSION={release_version()}'
    if unsigned:
        return ['xcodebuild', '-project', str(PROJECT), '-scheme', SCHEME, '-configuration', 'Release', '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS',
                '-derivedDataPath', output, version, 'CODE_SIGNING_ALLOWED=NO', 'build']
    cmd = ['xcodebuild', '-project', str(PROJECT), '-scheme', SCHEME, '-configuration', 'Release', '-destination', f'id={device}', '-derivedDataPath', output, version,
           '-allowProvisioningUpdates', '-allowProvisioningDeviceRegistration', *auth, f'DEVELOPMENT_TEAM={team}']
    if identifier: cmd.append(f'COMPANION_BUNDLE_ID={identifier}')
    if entitlements is not None:
        group, memory = entitlements
        named = lambda name: str(ENTITLEMENTS / name) if name else ''   # noqa: E731
        cmd += [f'COMPANION_APP_ENTITLEMENTS={named(APP_ENTITLEMENTS[group, memory])}', f"COMPANION_WIDGET_ENTITLEMENTS={named('AppGroup.entitlements' if group else '')}"]
    return cmd + ['build']


def classify(output, bundle_id=''):
    """(kind, message): the account first, as for a game (without one every capability is refused too, and leaving the App Group out ends in the same failure), then the
    App Group, then the game install's other kinds (device_install.classify)"""
    kind, message = di.classify(output, bundle_id)
    if kind not in ('api_key', 'account') and re.search(APP_GROUP_FAILURE, output): return 'app_group', None
    return kind, message


def exit_reason(code, limit, tool, otherwise):   # why a tool ended, when its own words do not say it
    return T('companion.timed_out', tool=tool, minutes=str(limit // 60)) if code == di.TIMED_OUT else otherwise


def install(*, device=None, team=None, as_json=False, api_key=None, api_key_id=None, api_issuer=None, environ=None):
    """Build the Companion for the device, sign it with the team and install it. Returns the exit code"""
    environ = dict(os.environ if environ is None else environ)
    work = work_root(); work.mkdir(parents=True, exist_ok=True)
    report = di.Report(as_json, 2)
    dev = di.pick_device(di.list_devices(), device)
    team_id = di.pick_team(team or environ.get('AETHERNX_TEAM') or environ.get('DM_TEAM_ID'), saved=(before := signed_before(work)).get('team'))
    auth = di.api_key_args(api_key or environ.get('AETHERNX_ASC_KEY'), api_key_id or environ.get('AETHERNX_ASC_KEY_ID'), api_issuer or environ.get('AETHERNX_ASC_ISSUER'))
    generate_project()
    report.say(T('companion.installing', device=dev['name'], model=dev['model'] or dev['kind'], os=dev['os'] or '-'))

    report.stage(T('companion.stage_sign'))
    bundle = BUNDLE_ID
    attempt = {'entitlements': (True, True), 'bundle': None}   # the App Group, the memory limit
    if before.get('team') == team_id and before['bundle'] == di.team_variant(bundle, team_id): attempt['bundle'] = before['bundle']   # taken last time: not asked for again
    tried, notes = set(), []
    while True:
        report.step(T('install.step_starting'))
        code, output = di.stream(compile_app(work, team=team_id, identifier=attempt['bundle'], entitlements=attempt['entitlements'], device=dev['udid'], auth=auth),
                                 lambda ln: (s := di.xcode_step(ln)) and report.step(s), log=work / 'device_build.log', limit=SIGN_LIMIT)
        if code == 0: break
        kind, message = classify(output, attempt['bundle'] or bundle)
        if kind == 'bundle' and 'bundle' not in tried and di.team_variant(bundle, team_id) != (attempt['bundle'] or bundle):
            tried.add('bundle'); attempt['bundle'] = di.team_variant(bundle, team_id)
            report.say(T('companion.other_team_bundle', bundle_id=bundle, other=attempt['bundle']))
            continue
        if kind == 'app_group' and 'app_group' not in tried:
            tried.add('app_group'); attempt['entitlements'] = (False, attempt['entitlements'][1])
            notes.append(T('companion.note_no_app_group'))
            report.say(T('companion.no_app_group'))
            continue
        if kind == 'memory' and 'memory' not in tried:
            tried.add('memory'); attempt['entitlements'] = (attempt['entitlements'][0], False)
            notes.append(T('install.note_no_memory'))
            report.say(T('install.no_memory'))
            continue
        if kind == 'account' and di.screen_locked(): message = T('install.screen_locked')
        reason = message or exit_reason(code, SIGN_LIMIT, 'xcodebuild', T('install.xcodebuild_exit', status=str(code)))
        report.end(False, reason)
        if as_json: report.emit('failure', kind=kind or 'other')   # the kind (device_install.FAILURES, or app_group): Studio explains it in the person's language
        report.say(messages.wrap('[RED] ', T('companion.sign_failed', device=dev['name'], reason=reason, log=work / 'device_build.log')))
        return 1
    report.end(True)
    app = built_app(work)
    if not app.is_dir(): raise CompanionError(T('install.no_app', app=app))
    facts = record_from(installed_profile(app), dev, _version_of(app), {'name': team_name(team_id)})   # read before the install, so its record follows it at once

    report.stage(T('companion.stage_install'))
    code, output = di.stream(['xcrun', 'devicectl', 'device', 'install', 'app', '--device', dev['udid'], str(app)],
                             lambda ln: (f := di.percent_in(ln)) is not None and report.progress(f), log=work / 'device_install.log', limit=INSTALL_LIMIT)
    if code:
        kind, message = di.classify(output)
        if kind != 'free_limit': kind, message = 'other', None   # the only refusal of the device's own: a free account's three apps. The rest is devicectl's last word
        why = message or next((ln.strip() for ln in reversed(output.splitlines()) if 'error' in ln.lower()), '') or exit_reason(code, INSTALL_LIMIT, 'devicectl', T('install.devicectl_exit', status=str(code)))
        report.end(False, why)
        if as_json: report.emit('failure', kind=kind)
        report.say(messages.wrap('[RED] ', T('companion.install_failed', device=dev['name'], reason=why, log=work / 'device_install.log')))
        return 1
    write_record(work, **facts)
    report.end(True)
    if (left := days_left(facts['expires'])) is not None and left <= EXPIRY_WARNING.total_seconds() / 86400:   # Xcode keeps a profile that still works: a renewal can change nothing
        notes.append(T('companion.note_same_end', date=facts['expires'][:10]))
    for note in notes: report.say(note)
    report.say(T('companion.done', device=dev['name']))
    return 0


def _version_of(app):
    try: info = plistlib.loads((Path(app) / 'Info.plist').read_bytes())
    except (OSError, ValueError): return ''
    return str(info.get('CFBundleShortVersionString') or '')


def team_name(team_id):
    for t in di.signing_teams():
        if t['id'] == team_id: return t['name']
    return ''


# ---- the IPA ----

def build_ipa(out=None, *, as_json=False, games=(), report=None):
    """An unsigned IPA of the Companion, for a sideloading tool: Payload/AetherNXCompanion.app with its widget extension in PlugIns, and no person's
    path inside it. games: (framework, the game's files image or None) of each game to put inside (game_module.build), in the app's Frameworks, where the tool signs
    them with the app. Returns the path written"""
    work = work_root(); work.mkdir(parents=True, exist_ok=True)
    report = report or di.Report(as_json, 1)
    generate_project()
    report.stage(T('companion.stage_build_ipa'))
    code, _ = di.stream(compile_app(work, unsigned=True), lambda ln: (s := di.xcode_step(ln)) and report.step(s), log=work / 'ipa_build.log', limit=IPA_LIMIT)
    if code:
        report.end(False, exit_reason(code, IPA_LIMIT, 'xcodebuild', T('install.xcodebuild_exit', status=str(code))))
        raise CompanionError(T('companion.ipa_failed', log=work / 'ipa_build.log'))
    report.end(True)
    app = built_app(work, unsigned=True)
    if not app.is_dir(): raise CompanionError(T('install.no_app', app=app))
    if not (app / 'PlugIns').is_dir() or not any((app / 'PlugIns').glob('*.appex')): raise CompanionError(T('companion.no_widget'))
    name = f'AetherNXCompanion-{_version_of(app) or "unsigned"}{"-games" if games else ""}-unsigned.ipa'
    out = Path(out).expanduser() if out else ROOT / 'build' / name
    if out.is_dir(): out = out / name
    out.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix='aethernx-ipa-'))
    try:
        payload = staging / 'Payload'; payload.mkdir()
        shutil.copytree(app, payload / APP_NAME, symlinks=True, ignore=shutil.ignore_patterns('embedded.mobileprovision', '_CodeSignature'))   # nobody's signature, whatever the folder held
        # Shipped binaries carry no debug sections: they name the source folders of the build machine otherwise (AGENTS.md, Shader chain and shipped tools)
        for macho in [payload / APP_NAME / 'AetherNXCompanion', *(payload / APP_NAME / 'PlugIns').glob('*.appex/*')]:
            if macho.is_file() and not macho.is_symlink() and macho.read_bytes()[:4] in MACHO_MAGIC:
                run(['xcrun', 'strip', '-S', '-x', str(macho)], timeout=120)
        leaks = personal_paths(payload / APP_NAME, work)
        if leaks: raise CompanionError(T('companion.personal_path', file=leaks[0]))
        inside = []
        for framework, files in games:   # a person's own games: the IPA is theirs alone, and is never shipped
            top = f'Payload/{APP_NAME}/Frameworks/{Path(framework).name}'
            inside += [(f'{top}/{p.relative_to(framework).as_posix()}', p) for p in sorted(Path(framework).rglob('*')) if p.is_file() and '_CodeSignature' not in p.parts]
            if files: inside.append((f'{top}/romfs.img', Path(files)))
        if games:   # the request for more memory, in an ad-hoc signature a sideloading tool replaces and takes the entitlements from (dm/ios/tools/build_ipa.sh does the same)
            code, _, err = run(['/usr/bin/codesign', '--force', '--sign', '-', '--entitlements', str(ENTITLEMENTS / 'Memory.entitlements'), str(payload / APP_NAME / 'AetherNXCompanion')], timeout=120)
            if code: raise CompanionError(T('companion.ipa_zip_failed', reason=err.strip()))
            shutil.rmtree(payload / APP_NAME / '_CodeSignature', ignore_errors=True)   # the seal of the resources, which the tool makes again
        try: write_zip(payload, out, inside)
        except OSError as e: raise CompanionError(T('companion.ipa_zip_failed', reason=str(e))) from e
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    if as_json: print(json.dumps(messages.annotate({'ev': 'done', 'path': str(out)}), ensure_ascii=False), flush=True)
    else: print(T('companion.ipa_written', path=out))
    return out


def write_zip(folder, out, extra=()):
    """The folder as a zip with its own top folder (Payload/), the modes kept (an executable stays one) and no resource-fork files: an IPA for a sideloading tool.
    extra: (name in the zip, file) pairs taken from where they are"""
    import zipfile
    tmp = out.with_suffix('.tmp')
    try: _zip(zipfile, folder, tmp, extra)
    except BaseException:   # a full disk, or a stop: no half an IPA is left
        tmp.unlink(missing_ok=True)
        raise
    tmp.replace(out)


STORED = 32 << 20   # a file this large is an image already compressed inside (the game's files, its shader libraries): stored, not deflated for minutes


def _zip(zipfile, folder, tmp, extra=()):
    with zipfile.ZipFile(tmp, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for p in sorted(Path(folder).rglob('*')):
            arc = p.relative_to(folder.parent).as_posix()
            if p.is_dir() and not p.is_symlink(): continue
            info = zipfile.ZipInfo(arc, date_time=time.gmtime(p.lstat().st_mtime)[:6])
            info.external_attr = (p.lstat().st_mode & 0xFFFF) << 16
            if p.is_symlink():
                info.external_attr |= 0o120000 << 16
                z.writestr(info, str(p.readlink()))
            else:
                with p.open('rb') as f: z.writestr(info, f.read(), compress_type=zipfile.ZIP_DEFLATED)
        for arc, p in extra:
            st = p.stat()
            info = zipfile.ZipInfo(arc, date_time=max(time.gmtime(st.st_mtime)[:6], (1980, 1, 1, 0, 0, 0)))
            info.external_attr, info.file_size = (st.st_mode & 0xFFFF) << 16, st.st_size
            info.compress_type = zipfile.ZIP_STORED if st.st_size >= STORED else zipfile.ZIP_DEFLATED
            with p.open('rb') as src, z.open(info, 'w', force_zip64=st.st_size >= 1 << 31) as dst: shutil.copyfileobj(src, dst, 8 << 20)


HOME = str(Path.home())
MACHO_MAGIC = (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe')   # 64-bit little-endian Mach-O, and a fat (universal) one


def personal_paths(app, work=None):
    """Files in the bundle that name this person's folders (the home folder, the repository's checkout, the folder it was built in): none may ship"""
    hits = []
    folders = {HOME, str(ROOT), *((str(work), str(Path(work).resolve())) if work else ())}
    needles = [s.encode() for s in folders if s and len(s) > 6]
    for p in Path(app).rglob('*'):
        if not p.is_file() or p.is_symlink(): continue
        try: data = p.read_bytes()
        except OSError: continue
        if any(n in data for n in needles): hits.append(str(p.relative_to(app)))
    return hits


def main(argv):
    import argparse
    ap = argparse.ArgumentParser(prog='aethernx companion', description='AetherNX Companion on an iPhone or iPad')
    sub = ap.add_subparsers(dest='cmd', required=True)
    p = sub.add_parser('status', help='what the install guide needs, one item at a time'); p.add_argument('--json', action='store_true', help='as JSON: one item per step, with its state, reason and fix')
    p = sub.add_parser('install', help='build the Companion, sign it with your Apple team and install it on a paired iPhone or iPad')
    p.add_argument('--device', help='the device: its UDID or its name (default: the only one connected; ./aethernx devices lists them)')
    p.add_argument('--team', help='your Apple team ID (default: $AETHERNX_TEAM, else the team the Companion was last signed with, else the only one with a certificate on this Mac)')
    p.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line (docs/frontends.md)')
    p.add_argument('--api-key', help='an App Store Connect API key file (AuthKey_<ID>.p8) for signing, when Xcode has no Apple ID signed in (default: $AETHERNX_ASC_KEY)')
    p.add_argument('--api-key-id', help="the API key's ID (default: from the file's name, else $AETHERNX_ASC_KEY_ID)")
    p.add_argument('--api-issuer', help="the API key's issuer ID (default: $AETHERNX_ASC_ISSUER)")
    p = sub.add_parser('ipa', help='an unsigned IPA of the Companion, for SideStore, AltStore or Sideloadly')
    p.add_argument('--out', help='the IPA to write, or the folder to put it in (default: build/AetherNXCompanion-<version>-unsigned.ipa)')
    p.add_argument('--game', action='append', default=[], metavar='FOLDER', help="a game's folder to put inside the Companion, which then runs it (once per game). The IPA is for you alone: it holds your games")
    p.add_argument('--files', choices=('bundle', 'separate'), default='bundle', help="with --game: bundle = the games' files inside the IPA (default); separate = without them, for you to copy as "
                   'AetherNX/Games/<title ID>/romfs.img with the Files app or the Finder')
    p.add_argument('-k', '--keys', help='with --game: your prod.keys (default: $AETHERNX_KEYS, else ~/.switch/prod.keys)')
    p.add_argument('--progress', choices=('plain', 'json'), default='plain', help='json = one JSON event per line (docs/frontends.md)')
    args = ap.parse_args(argv)
    as_json = getattr(args, 'progress', None) == 'json'
    try:
        if args.cmd == 'status': return cmd_status(args.json)
        if args.cmd == 'install':
            return install(device=args.device, team=args.team, as_json=as_json, api_key=args.api_key, api_key_id=args.api_key_id,
                           api_issuer=args.api_issuer)
        if args.game:
            import game_module
            return game_module.ipa(args.game, args.out, files=args.files, keys=args.keys, as_json=as_json)
        build_ipa(args.out, as_json=as_json); return 0
    except (CompanionError, di.InstallError, OSError) as e:   # as the other commands (aethernx_cli.main): a sentence on every channel a front end reads, never a traceback
        msg = e.args[0] if e.args and isinstance(e.args[0], messages.Message) else str(e)
        if as_json: print(json.dumps(messages.annotate({'ev': 'say', 't': round(time.time(), 3), 'msg': messages.wrap('[RED] ', msg)}), ensure_ascii=False), flush=True)
        print(f'aethernx: {msg}', file=sys.stderr)
        if os.environ.get('AETHERNX_JSON_ERRORS') == '1': print(json.dumps(messages.annotate({'ev': 'error', 'msg': msg}), ensure_ascii=False), file=sys.stderr)
        return 1
    except KeyboardInterrupt as e:   # a stop (Ctrl-C, a front end's cancel, the terminal closed): the tool it ran is already ended, nothing is recorded
        return 128 + int(getattr(e, 'signum', signal.SIGINT))


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
