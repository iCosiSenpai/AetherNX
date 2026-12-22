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
import json
import plistlib
import re
import shutil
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
ENTITLEMENTS = COMPANION / 'Entitlements' / 'AppGroup.entitlements'
MIN_OS = (26, 0)               # the Companion's deployment target (companion/project.yml)
FREE_LIFETIME = timedelta(days=7)   # a Personal Team's provisioning profile (developer.apple.com, compare memberships)
EXPIRY_WARNING = timedelta(days=2)  # Studio's one gentle notice starts this long before the end
RECORD = 'install.json'
APP_GROUP_FAILURE = (r"doesn't include the com\.apple\.security\.application-groups entitlement|doesn't include the App Groups capability|"
                     r'application-groups.*(?:is not available|cannot be)')


class CompanionError(Exception):
    """A message that stops a command: its text is a Message (T), so a front end shows it in the person's language"""


def work_root():   # the build folders of the companion's device builds (beside the project, never committed: build/ is ignored)
    return Path(__import__('os').environ.get('AETHERNX_COMPANION_WORK') or ROOT / 'build' / 'companion-device').expanduser()


def run(cmd, timeout=60):
    return di.run_text(cmd, timeout=timeout)


# ---- the tools ----

def xcode_version():
    """(version line, '') or ('', reason): Xcode itself, not the command-line tools"""
    code, out, err = run(['xcodebuild', '-version'], timeout=40)
    if code or not out.strip(): return '', (err or out).strip().splitlines()[-1] if (err or out).strip() else ''
    return out.splitlines()[0].strip(), ''


def xcode_selected():
    code, out, _ = run(['xcode-select', '-p'], timeout=20)
    return out.strip() if code == 0 else ''


def first_launch_done():
    code, _, _ = run(['xcodebuild', '-checkFirstLaunchStatus'], timeout=90)
    return code == 0


def ios_platform_installed():
    code, _, _ = run(['xcrun', '--sdk', 'iphoneos', '--show-sdk-version'], timeout=40)
    return code == 0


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


def sdk_facts(work):
    """The facts sign_command reads of a project: its scheme and the folder its build goes to"""
    return {'scheme': SCHEME, 'output': Path(work) / 'derived'}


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
    work = Path(work); work.mkdir(parents=True, exist_ok=True)
    path = work / RECORD
    tmp = path.with_suffix('.tmp'); tmp.write_text(json.dumps(facts, indent=1) + '\n'); tmp.replace(path)


def record_from(profile, device, version, team):
    expires = profile.get('ExpirationDate')
    return {'device': device['udid'], 'device_name': device['name'], 'version': version,
            'installed': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
            'expires': expires.strftime('%Y-%m-%dT%H:%M:%SZ') if isinstance(expires, datetime) else None,
            'team_kind': team_kind(profile), 'team_name': team.get('name', '') if team else ''}


def days_left(expires, now=None):
    if not expires: return None
    end = datetime.strptime(expires, '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=timezone.utc)
    return (end - (now or datetime.now(timezone.utc))).total_seconds() / 86400


def installed_on(device_udid):
    """The Companion on the device: {'version', 'bundle'} or None. devicectl's app list, read as JSON"""
    with tempfile.TemporaryDirectory(prefix='aethernx-companion-apps-') as tmp:
        out = Path(tmp) / 'apps.json'
        code, _, _ = run(['xcrun', 'devicectl', 'device', 'info', 'apps', '--device', device_udid, '--json-output', str(out)], timeout=60)
        if code or not out.is_file(): return None
        try: data = json.loads(out.read_text())
        except ValueError: return None
    for app in (data.get('result') or {}).get('apps') or []:
        if app.get('bundleIdentifier') == BUNDLE_ID:
            return {'version': str(app.get('bundleVersion') or app.get('version') or ''), 'bundle': BUNDLE_ID}
    return None


# ---- status ----

def item(key, state, code, args=None, fix=None, fix_args=None):
    """One line of the guide: state is ok, missing, unknown or blocked; its reason and fix are Messages (…_i18n beside them)"""
    out = {'key': key, 'state': state, 'ok': state == 'ok', 'code': code, 'reason': T(code, **(args or {}))}
    if state != 'ok' and fix: out['fix'] = T(fix, **(fix_args or {}))
    return out


OPTIONAL_ITEMS = ('team_kind', 'expiry')   # what the guide tells a person, not what a build needs


def status(devices=None, teams=None, now=None):
    """The guide's facts, in order. Each item stands for one thing the person does, and blocked means an earlier item must be done first"""
    items = []
    version, why = xcode_version()
    items.append(item('xcode', 'ok' if version else 'missing', 'companion.xcode_ok' if version else 'companion.xcode_missing', {'version': version} if version else None,
                      'companion.fix_xcode'))
    sel = xcode_selected()
    selected = '.app/' in sel
    items.append(item('xcode_selected', 'ok' if selected else ('missing' if version else 'blocked'), 'companion.xcode_selected' if selected else 'companion.xcode_not_selected',
                      {'path': sel or '-'}, 'companion.fix_xcode_selected'))
    if version:
        lic = first_launch_done()
        items.append(item('xcode_license', 'ok' if lic else 'missing', 'companion.license_ok' if lic else 'companion.license_missing', None,
                          'companion.fix_license'))
        plat = ios_platform_installed()
        items.append(item('ios_platform', 'ok' if plat else 'missing', 'companion.platform_ok' if plat else 'companion.platform_missing', None,
                          'companion.fix_platform'))
    else:
        items.append(item('xcode_license', 'blocked', 'companion.license_missing', None, 'companion.fix_license'))
        items.append(item('ios_platform', 'blocked', 'companion.platform_missing', None, 'companion.fix_platform'))
    xg = xcodegen_path()
    items.append(item('xcodegen', 'ok' if xg else 'missing', 'companion.xcodegen_ok' if xg else 'companion.xcodegen_missing', None, 'companion.fix_xcodegen'))

    teams = teams() if teams is not None else di.signing_teams()
    if teams:
        names = ', '.join(sorted({t['name'] for t in teams}))
        items.append(item('account', 'ok', 'companion.account_ok', {'name': names}))
    else:
        items.append(item('account', 'missing', 'companion.account_missing', None, 'companion.fix_account'))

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
        if on: items.append(item('companion', 'ok', 'companion.installed', {'device': dev['name'], 'version': on['version']}))
        else: items.append(item('companion', 'missing', 'companion.not_installed', {'device': dev['name']}, 'companion.fix_install'))
    else:
        for key in ('os', 'developer_mode', 'companion'):
            items.append(item(key, 'blocked', 'companion.waits_for_device', None, 'companion.fix_device'))

    expires = (record or {}).get('expires')
    left = days_left(expires, now)
    if expires is None: items.append(item('expiry', 'unknown', 'companion.expiry_unknown', None, 'companion.fix_install'))
    elif left is None or left <= 0: items.append(item('expiry', 'missing', 'companion.expired', {'date': expires[:10]}, 'companion.fix_renew'))
    else: items.append(item('expiry', 'ok', 'companion.expires', {'date': expires[:10], 'days': str(int(left))}))

    report = {'version': 1, 'ok': all(i['state'] == 'ok' for i in items if i['key'] not in OPTIONAL_ITEMS),
              'items': items, 'device': ({'udid': dev['udid'], 'name': dev['name'], 'os': dev['os']} if dev else None),
              'companion': ({'version': (record or {}).get('version', ''), 'expires': expires, 'days_left': None if left is None else round(left, 2),
                             'team_kind': kind, 'device_name': (record or {}).get('device_name', ''),
                             'warn': bool(left is not None and left <= EXPIRY_WARNING.total_seconds() / 86400)} if record else None)}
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
    derived = str(sdk_facts(work)['output'])
    if unsigned:
        return ['xcodebuild', '-project', str(PROJECT), '-scheme', SCHEME, '-configuration', 'Release', '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS',
                '-derivedDataPath', derived, 'CODE_SIGNING_ALLOWED=NO', 'build']
    cmd = ['xcodebuild', '-project', str(PROJECT), '-scheme', SCHEME, '-configuration', 'Release', '-destination', f'id={device}', '-derivedDataPath', derived,
           '-allowProvisioningUpdates', '-allowProvisioningDeviceRegistration', *auth, f'DEVELOPMENT_TEAM={team}']
    if identifier: cmd.append(f'COMPANION_BUNDLE_ID={identifier}')
    if entitlements is not None: cmd.append(f'CODE_SIGN_ENTITLEMENTS={entitlements}')
    return cmd + ['build']


def classify(output, bundle_id=''):
    """(kind, message): the App Group first (a team's profile may not carry it), then the game install's own kinds (device_install.classify)"""
    if re.search(APP_GROUP_FAILURE, output): return 'app_group', None
    return di.classify(output, bundle_id)


def install(*, device=None, team=None, as_json=False, api_key=None, api_key_id=None, api_issuer=None, environ=None):
    """Build the Companion for the device, sign it with the team and install it. Returns the exit code"""
    import os
    environ = dict(os.environ if environ is None else environ)
    work = work_root(); work.mkdir(parents=True, exist_ok=True)
    report = di.Report(as_json, 2)
    dev = di.pick_device(di.list_devices(), device)
    team_id = di.pick_team(team or environ.get('AETHERNX_TEAM') or environ.get('DM_TEAM_ID'), saved=(read_record(work) or {}).get('team'))
    auth = di.api_key_args(api_key or environ.get('AETHERNX_ASC_KEY'), api_key_id or environ.get('AETHERNX_ASC_KEY_ID'), api_issuer or environ.get('AETHERNX_ASC_ISSUER'))
    generate_project()
    report.say(T('companion.installing', device=dev['name'], model=dev['model'] or dev['kind'], os=dev['os'] or '-'))

    report.stage(T('companion.stage_sign'))
    bundle = BUNDLE_ID
    attempt = {'entitlements': str(ENTITLEMENTS), 'bundle': None}
    tried, notes = set(), []
    while True:
        report.step(T('install.step_starting'))
        code, output = di.stream(compile_app(work, team=team_id, identifier=attempt['bundle'], entitlements=attempt['entitlements'], device=dev['udid'], auth=auth),
                                 lambda ln: (s := di.xcode_step(ln)) and report.step(s), log=work / 'device_build.log')
        if code == 0: break
        kind, message = classify(output, attempt['bundle'] or bundle)
        if kind == 'bundle' and 'bundle' not in tried and di.team_variant(bundle, team_id) != (attempt['bundle'] or bundle):
            tried.add('bundle'); attempt['bundle'] = di.team_variant(bundle, team_id)
            report.say(T('companion.other_team_bundle', bundle_id=bundle, other=attempt['bundle']))
            continue
        if kind == 'app_group' and 'app_group' not in tried:
            tried.add('app_group'); attempt['entitlements'] = ''
            notes.append(T('companion.note_no_app_group'))
            report.say(T('companion.no_app_group'))
            continue
        if kind == 'account' and di.screen_locked(): message = T('install.screen_locked')
        reason = message or T('install.xcodebuild_exit', status=str(code))
        report.end(False, reason)
        if as_json: report.emit('failure', kind=kind or 'other')   # the kind (device_install.FAILURES, or app_group): Studio explains it in the person's language
        report.say(messages.wrap('[RED] ', T('companion.sign_failed', device=dev['name'], reason=reason, log=work / 'device_build.log')))
        return 1
    report.end(True)
    app = work / 'derived' / 'Build' / 'Products' / 'Release-iphoneos' / APP_NAME
    if not app.is_dir(): raise CompanionError(T('install.no_app', app=app))

    report.stage(T('companion.stage_install'))
    code, output = di.stream(['xcrun', 'devicectl', 'device', 'install', 'app', '--device', dev['udid'], str(app)],
                             lambda ln: (f := di.percent_in(ln)) is not None and report.progress(f), log=work / 'device_install.log')
    if code:
        why = next((ln.strip() for ln in reversed(output.splitlines()) if 'error' in ln.lower()), '') or T('install.devicectl_exit', status=str(code))
        report.end(False, why)
        report.say(messages.wrap('[RED] ', T('companion.install_failed', device=dev['name'], reason=why, log=work / 'device_install.log')))
        return 1
    report.end(True)

    profile = installed_profile(app)
    write_record(work, **record_from(profile, dev, _version_of(app), {'name': team_name(team_id)}))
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

def build_ipa(out=None, *, as_json=False):
    """An unsigned IPA of the Companion, for a sideloading tool: Payload/AetherNXCompanion.app with its widget extension in PlugIns, and no person's
    path inside it. Returns the path written"""
    work = work_root(); work.mkdir(parents=True, exist_ok=True)
    report = di.Report(as_json, 2)
    generate_project()
    report.stage(T('companion.stage_build_ipa'))
    code, output = di.stream(compile_app(work, unsigned=True), lambda ln: (s := di.xcode_step(ln)) and report.step(s), log=work / 'ipa_build.log')
    if code:
        report.end(False, T('install.xcodebuild_exit', status=str(code)))
        raise CompanionError(T('companion.ipa_failed', log=work / 'ipa_build.log'))
    report.end(True)
    app = work / 'derived' / 'Build' / 'Products' / 'Release-iphoneos' / APP_NAME
    if not app.is_dir(): raise CompanionError(T('install.no_app', app=app))
    if not (app / 'PlugIns').is_dir() or not any((app / 'PlugIns').glob('*.appex')): raise CompanionError(T('companion.no_widget'))
    out = Path(out).expanduser() if out else ROOT / 'build' / f'AetherNXCompanion-{_version_of(app) or "unsigned"}-unsigned.ipa'
    out.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix='aethernx-ipa-'))
    try:
        payload = staging / 'Payload'; payload.mkdir()
        shutil.copytree(app, payload / APP_NAME, symlinks=True)
        # Shipped binaries carry no debug sections: they name the source folders of the build machine otherwise (AGENTS.md, Shader chain and shipped tools)
        for macho in [payload / APP_NAME / 'AetherNXCompanion', *(payload / APP_NAME / 'PlugIns').glob('*.appex/*')]:
            if macho.is_file() and not macho.is_symlink() and macho.read_bytes()[:4] in MACHO_MAGIC:
                run(['xcrun', 'strip', '-S', '-x', str(macho)], timeout=120)
        leaks = personal_paths(payload / APP_NAME)
        if leaks: raise CompanionError(T('companion.personal_path', file=leaks[0]))
        try: write_zip(payload, out)
        except OSError as e: raise CompanionError(T('companion.ipa_zip_failed', reason=str(e))) from e
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    if as_json: print(json.dumps(messages.annotate({'ev': 'done', 'path': str(out)}), ensure_ascii=False), flush=True)
    else: print(T('companion.ipa_written', path=out))
    return out


def write_zip(folder, out):
    """The folder as a zip with its own top folder (Payload/), the modes kept (an executable stays one) and no resource-fork files: an IPA for a sideloading tool"""
    import zipfile
    tmp = out.with_suffix('.tmp')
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
    tmp.replace(out)


HOME = str(Path.home())
MACHO_MAGIC = (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe')   # 64-bit little-endian Mach-O, and a fat (universal) one


def personal_paths(app):
    """Files in the bundle that name this person's folders (the home folder, the repository's checkout): none may ship"""
    hits = []
    needles = [s.encode() for s in {HOME, str(ROOT)} if s and len(s) > 6]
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
    p = sub.add_parser('status', help='what the install guide needs, one item at a time'); p.add_argument('--json', action='store_true')
    p = sub.add_parser('install', help='build the Companion, sign it with your Apple team and install it on a paired iPhone or iPad')
    p.add_argument('--device'); p.add_argument('--team'); p.add_argument('--progress', choices=('plain', 'json'), default='plain')
    p.add_argument('--api-key'); p.add_argument('--api-key-id'); p.add_argument('--api-issuer')
    p = sub.add_parser('ipa', help='an unsigned IPA of the Companion, for SideStore, AltStore or Sideloadly')
    p.add_argument('--out'); p.add_argument('--progress', choices=('plain', 'json'), default='plain')
    args = ap.parse_args(argv)
    try:
        if args.cmd == 'status': return cmd_status(args.json)
        if args.cmd == 'install':
            return install(device=args.device, team=args.team, as_json=args.progress == 'json', api_key=args.api_key, api_key_id=args.api_key_id,
                           api_issuer=args.api_issuer)
        build_ipa(args.out, as_json=args.progress == 'json'); return 0
    except (CompanionError, di.InstallError) as e:
        print(f'aethernx: {e}', file=sys.stderr); return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
