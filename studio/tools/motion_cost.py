#!/usr/bin/env python3
"""What AetherNX Studio's motion costs: the app's CPU and the GPU while the setup rests on each step, while its steps change, while a
theme is chosen, and while the window is covered, in the Dock, hidden or behind another app (animated setup spec §3.1, §3.4).

    studio/tools/motion_cost.py <AetherNX.app> <work folder> [--size 1280x860] [--span 8] [--phases first,reduced,again,walk,themes]
                                [--themes applePremium,nextGenConsole,luxuryGaming,neoJapanese] [--ambients]

It never runs the app as itself: it copies the app under its own bundle ID (io.github.icosisenpai.aethernx.motiontest), gives it a home
folder in <work folder> (CFFIXED_USER_HOME) and runs it in a sandbox with no outgoing network and no writes in the real home folder. It
starts with no engine, no library and no keys, so nothing of this Mac's games is read, and with App Nap off so nothing is throttled. It
moves through the steps with View › Previous Step / Next Step through the accessibility interface (the terminal running this needs
Accessibility access), and deletes the test preferences domain at the end.

The themes phase gives the copy a library of fictional games (PFS0 headers that name only a ticket, no game data; generated banners in its
own artwork cache) and the engine folder this tool sits in, then measures each theme at rest, while the selection moves in the library
(a cover pressed every 1.2 s) and while the page changes (Home, Library), then hidden. `--ambients` turns on the two ambients a theme has
only when asked for (Settings › Appearance: Apple Premium's banner light, Luxury Gaming's gold dust).

The changes phase measures the setup's step changes alone, at each motion level, three runs each and their median (spec §3.1's budget).

With the screen locked the window is not drawn: the rest and hidden numbers then show the gate closed, the GPU numbers mean nothing,
and only the step changes (SwiftUI's own work, which runs for a window that is not seen) measure what a person would cost.

CPU is the change of the process's CPU time (`ps -o time=`) over the span, exact where `%cpu` is a decaying average; the peak is the
busiest half second. GPU is IOAccelerator's "Device Utilization %" (the whole GPU, so other apps count), sampled every 0.25 s.
"""
import argparse
import os
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import time
from pathlib import Path

BUNDLE_ID = 'io.github.icosisenpai.aethernx.motiontest'

# The accessibility helper: presses buttons and menu items by their title, puts the app in front, miniaturizes, hides, and covers the
# window with a panel that does not take the focus.
HELPER = r'''
import AppKit
import ApplicationServices

let args = CommandLine.arguments
let pid = pid_t(args[2])!
let app = AXUIElementCreateApplication(pid)

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
    var value: AnyObject?
    return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
}
func children(_ element: AXUIElement) -> [AXUIElement] { (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func titles(_ element: AXUIElement) -> [String] {
    var out = [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { attribute(element, $0) as? String }
    for child in children(element) where (attribute(child, kAXRoleAttribute) as? String) == kAXStaticTextRole {
        if let value = attribute(child, kAXValueAttribute) as? String { out.append(value) }
    }
    return out
}
func find(_ element: AXUIElement, role: String, title: String, depth: Int = 0) -> AXUIElement? {
    if depth > 40 { return nil }
    if (attribute(element, kAXRoleAttribute) as? String) == role, titles(element).contains(title) { return element }
    for child in children(element) { if let found = find(child, role: role, title: title, depth: depth + 1) { return found } }
    return nil
}
func window() -> AXUIElement? { (attribute(app, kAXWindowsAttribute) as? [AXUIElement])?.first }

switch args[1] {
case "press":
    guard let target = window().flatMap({ find($0, role: kAXButtonRole, title: args[3]) }) ?? find(app, role: kAXButtonRole, title: args[3]) else {
        print("no button \(args[3])"); exit(1)
    }
    exit(AXUIElementPerformAction(target, kAXPressAction as CFString) == .success ? 0 : 1)
case "menu":
    guard let bar = attribute(app, kAXMenuBarAttribute).map({ $0 as! AXUIElement }),
          let item = find(bar, role: kAXMenuItemRole, title: args[3]) else { print("no menu item \(args[3])"); exit(1) }
    exit(AXUIElementPerformAction(item, kAXPressAction as CFString) == .success ? 0 : 1)
case "windows":
    print(((attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []).count)
case "front":
    exit(AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success ? 0 : 1)
case "active":
    print((attribute(app, kAXFrontmostAttribute) as? Bool) == true ? "active" : "inactive")
case "minimize":
    guard let window = window() else { exit(1) }
    exit(AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, (args[3] == "1" ? kCFBooleanTrue : kCFBooleanFalse)) == .success ? 0 : 1)
case "hide":
    _ = NSRunningApplication(processIdentifier: pid)?.hide()
case "unhide":
    _ = NSRunningApplication(processIdentifier: pid)?.unhide()
case "serve":
    // One process for a whole run: each menu item is looked up once, then pressed from the cache. A lookup walks the menu bar through the
    // accessibility interface, which the app answers on its main thread: done at every press, it added a few points of the app's CPU.
    var cache: [String: AXUIElement] = [:]
    while let line = readLine() {
        let isMenu = line.hasPrefix("menu "), isButton = line.hasPrefix("press ")
        guard isMenu || isButton else { print("?"); fflush(stdout); continue }
        let title = String(line.dropFirst(isMenu ? 5 : 6))
        let key = (isMenu ? "m:" : "b:") + title
        var pressed = false
        for _ in 0..<2 where !pressed {   // a menu or a view the app built again leaves a stale element: look it up once more
            if cache[key] == nil {
                if isMenu, let bar = attribute(app, kAXMenuBarAttribute).map({ $0 as! AXUIElement }) {
                    cache[key] = find(bar, role: kAXMenuItemRole, title: title)
                } else if !isMenu, let window = window() {
                    cache[key] = find(window, role: kAXButtonRole, title: title)
                }
            }
            guard let item = cache[key] else { break }
            pressed = AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
            if !pressed { cache[key] = nil }
        }
        print(pressed ? "ok" : "not found: \(title)")
        fflush(stdout)
    }
case "cover":
    // An opaque panel over the app's window, from a process that never becomes active: the app stays in front, its window is covered
    guard let window = window(), let position = attribute(window, kAXPositionAttribute), let size = attribute(window, kAXSizeAttribute) else { exit(1) }
    var origin = CGPoint.zero, extent = CGSize.zero
    AXValueGetValue(position as! AXValue, .cgPoint, &origin)
    AXValueGetValue(size as! AXValue, .cgSize, &extent)
    let screen = NSScreen.screens[0].frame
    NSApplication.shared.setActivationPolicy(.accessory)
    let panel = NSPanel(contentRect: NSRect(x: origin.x - 20, y: screen.height - origin.y - extent.height - 20, width: extent.width + 40, height: extent.height + 40),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .floating
    panel.backgroundColor = .black
    panel.isOpaque = true
    panel.orderFrontRegardless()
    RunLoop.main.run(until: Date().addingTimeInterval(Double(args[3])!))
default:
    exit(2)
}
'''


def run(*args, check=True, **kw):
    return subprocess.run([str(a) for a in args], capture_output=True, text=True, check=check, **kw)


def cpu_seconds(pid):
    out = run('ps', '-o', 'time=', '-p', pid, check=False).stdout.strip()
    if not out:
        return None
    seconds = 0.0
    for part in out.split(':'):
        seconds = seconds * 60 + float(part)
    return seconds


def rss_mb(pid):
    out = run('ps', '-o', 'rss=', '-p', pid, check=False).stdout.strip()
    return int(out) // 1024 if out else 0


def screen_locked():
    """The console session's screen is locked: no window of it is drawn."""
    out = subprocess.run(['ioreg', '-n', 'Root', '-d1', '-a'], capture_output=True).stdout
    try:
        users = plistlib.loads(out).get('IOConsoleUsers', [])
    except Exception:
        return False
    return any(user.get('CGSSessionScreenIsLocked') for user in users)


def gpu():
    out = run('ioreg', '-r', '-c', 'IOAccelerator', '-d', '1', '-w', '0', check=False).stdout
    found = re.search(r'"Device Utilization %"=(\d+)', out)
    return int(found.group(1)) if found else None


def sample(pid, span, during=None):
    """CPU % over the span, the busiest half second's CPU %, and the GPU's mean; `during(t)` runs between samples (a press, say)."""
    times, gpus = [], []
    start = time.time()
    while True:
        now = time.time() - start
        times.append((now, cpu_seconds(pid)))
        value = gpu()
        if value is not None:
            gpus.append(value)
        if now >= span:
            break
        if during:
            during(now)
        time.sleep(0.25)
    total = 100 * (times[-1][1] - times[0][1]) / (times[-1][0] - times[0][0])
    peak = 0.0
    for i in range(2, len(times)):
        dt = times[i][0] - times[i - 2][0]
        if dt > 0:
            peak = max(peak, 100 * (times[i][1] - times[i - 2][1]) / dt)
    return total, peak, (sum(gpus) / len(gpus) if gpus else float('nan'))


class Studio:
    def __init__(self, app, work, size):
        self.work, self.size = work, size
        self.copy = work / 'AetherNX-MotionTest.app'
        self.home = work / 'home'
        self.helper = work / 'axhelper'
        if self.copy.exists():
            shutil.rmtree(self.copy)
        shutil.copytree(app, self.copy, symlinks=True)
        info = self.copy / 'Contents/Info.plist'
        values = plistlib.loads(info.read_bytes())
        values['CFBundleIdentifier'] = BUNDLE_ID
        values['CFBundleName'] = 'AetherNX MotionTest'
        info.write_bytes(plistlib.dumps(values))
        run('codesign', '--force', '--sign', '-', self.copy)
        (work / 'axhelper.swift').write_text(HELPER)
        if not self.helper.exists() or self.helper.stat().st_mtime < (work / 'axhelper.swift').stat().st_mtime:
            run('xcrun', 'swiftc', '-O', work / 'axhelper.swift', '-o', self.helper)
        self.sandbox = work / 'sandbox.sb'
        self.sandbox.write_text(f'(version 1)\n(allow default)\n(deny network-outbound (remote ip))\n'
                                f'(deny file-write* (subpath "{Path.home()}"))\n(allow file-write* (subpath "{work.resolve()}"))\n')
        self.process = None
        self.server = None

    def ax(self, *args, check=False):
        return run(self.helper, *args, check=check)

    def reset(self, prefs):
        self.quit()
        run('defaults', 'delete', BUNDLE_ID, check=False)
        shutil.rmtree(self.home, ignore_errors=True)
        self.home.mkdir(parents=True)
        for key, value in dict(prefs, NSAppSleepDisabled=True).items():
            kind = '-bool' if isinstance(value, bool) else '-int' if isinstance(value, int) else '-string'
            run('defaults', 'write', BUNDLE_ID, key, kind, str(value).lower() if isinstance(value, bool) else str(value))

    def launch(self, *extra):
        env = dict(os.environ, HOME=str(self.home), CFFIXED_USER_HOME=str(self.home))
        self.process = subprocess.Popen(['sandbox-exec', '-f', str(self.sandbox), str(self.copy / 'Contents/MacOS/AetherNX'), '-StudioWindowSize', self.size,
                                         '-AppleLanguages', '(en)', '-AppleLocale', 'en_US', *extra],
                                        env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(5)
        self.front()
        time.sleep(1.5)
        return self.process.pid

    @property
    def pid(self):
        return self.process.pid

    def front(self):
        self.ax('front', self.pid)

    def press(self, title):
        result = self.ax('press', self.pid, title)
        if result.returncode:
            print(f'      (could not press {title!r}: {result.stdout.strip()})')
        return result.returncode == 0

    def menu(self, title):
        return self.serve('menu', title)

    def press_cover(self, title):
        """Presses a button of the window by its accessible name (a cover, a row): the selection moves to it."""
        return self.serve('press', title)

    def serve(self, kind, title):
        if self.server is None or self.server.poll() is not None:
            self.server = subprocess.Popen([str(self.helper), 'serve', str(self.pid)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        self.server.stdin.write(f'{kind} {title}\n')
        self.server.stdin.flush()
        answer = self.server.stdout.readline().strip()
        if answer != 'ok':
            print(f'      ({kind} {title!r}: {answer or "no answer"})')
        return answer == 'ok'

    @property
    def window_seen(self):
        return self.ax('windows', self.pid).stdout.strip() not in ('', '0') and not screen_locked()

    def quit(self):
        if self.server and self.server.poll() is None:
            self.server.stdin.close()
            self.server.wait(timeout=5)
        self.server = None
        if self.process and self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.process.kill()
        self.process = None

    def cleanup(self):
        self.quit()
        run('defaults', 'delete', BUNDLE_ID, check=False)
        Path.home().joinpath(f'Library/Preferences/{BUNDLE_ID}.plist').unlink(missing_ok=True)


def report(label, result, pid):
    total, peak, mean_gpu = result
    print(f'{label:44s} CPU {total:5.1f} %  peak {peak:5.1f} %  GPU {mean_gpu:5.1f} %  RSS {rss_mb(pid)} MB', flush=True)


def rest(studio, label, span, settle=2.5):
    studio.front()
    time.sleep(settle)
    report(label, sample(studio.pid, span), studio.pid)


def changes(studio, label, span):
    """The steps change every 1.2 s, forward then back."""
    studio.front()
    time.sleep(1)
    state = {'next': 1.2, 'forward': True}

    def press(now):
        if now >= state['next']:
            studio.menu('Next Step' if state['forward'] else 'Previous Step')
            state['forward'] = not state['forward']
            state['next'] += 1.2

    report(label, sample(studio.pid, span, press), studio.pid)


def hidden_states(studio, prefix, span):
    if not studio.window_seen:
        print(f'{prefix}: covered, miniaturized and hidden not measured: the window is not on screen (screen locked?)')
        return
    cover = subprocess.Popen([str(studio.helper), 'cover', str(studio.pid), str(span + 3)])
    time.sleep(2)
    report(f'{prefix} covered by another window', sample(studio.pid, span), studio.pid)
    cover.wait()
    studio.front()
    time.sleep(1)
    studio.ax('minimize', studio.pid, '1')
    time.sleep(2)
    report(f'{prefix} miniaturized', sample(studio.pid, span), studio.pid)
    studio.ax('minimize', studio.pid, '0')
    time.sleep(1.5)
    studio.ax('hide', studio.pid)
    time.sleep(2)
    report(f'{prefix} hidden (ordered out)', sample(studio.pid, span), studio.pid)
    studio.ax('unhide', studio.pid)
    time.sleep(1.5)
    studio.front()


# Fictional games for the themes phase: names and title IDs made up here (application IDs end in 000, or the scan drops them)
GAMES = [('Lanterns of Vael', '0100A11100010000'), ('Orbit Gardeners', '0100A11100020000'), ('Redline Courier', '0100A11100030000'),
         ('Jade Valley Sketchbook', '0100A11100040000'), ('After Hours Arcade', '0100A11100050000'), ('Glass Harbor', '0100A111000A0000'),
         ('Ember and Ash', '0100A111000B0000'), ('Quiet Satellite', '0100A111000C0000')]
THEMES = [('applePremium', 'Apple Premium'), ('nextGenConsole', 'Next-Gen Console'), ('luxuryGaming', 'Luxury Gaming'), ('neoJapanese', 'Neo Japanese')]


def make_library(work):
    """A folder of fictional games: a PFS0 header naming only a ticket, and nothing else."""
    library = work / 'library'
    shutil.rmtree(library, ignore_errors=True)
    for name, tid in GAMES:
        strings = (tid + '0' * 16).encode() + b'.tik\0'
        strings += b'\0' * ((-len(strings)) % 16)
        header = b'PFS0' + struct.pack('<III', 1, len(strings), 0) + struct.pack('<QQII', 0, 0x2C0, 0, 0) + strings
        path = library / name / f'{name} [{tid}][v0].nsp'
        path.parent.mkdir(parents=True)
        path.write_bytes(header + b'\0' * 0x2C0)
    return library


def make_artwork(home):
    """A generated banner per game (two colours and a disc, not game art) in the copy's own artwork cache, so the themes draw pictures."""
    cache = home / 'Library/Caches' / BUNDLE_ID / 'Artwork'
    width, height = 480, 228
    for index, (_, tid) in enumerate(GAMES):
        top, bottom = [(40 + 25 * index) % 256, 70, 140 - 10 * index], [230, (120 + 30 * index) % 256, 90]
        cx, cy, r = 200 + 20 * index, 90, 60
        pixels = bytearray()
        for y in range(height):
            t = y / height
            sky = bytes(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
            row = bytearray(sky * width)
            for x in range(max(0, cx - r), min(width, cx + r)):
                if (x - cx) ** 2 + (y - cy) ** 2 < r * r:
                    row[3 * x:3 * x + 3] = b'\xf5\xe6\xc8'
            pixels += row
        folder = cache / tid
        folder.mkdir(parents=True, exist_ok=True)
        ppm = folder / 'banner.ppm'
        ppm.write_bytes(b'P6 %d %d 255\n' % (width, height) + pixels)
        run('sips', '-s', 'format', 'jpeg', ppm, '--out', folder / 'banner.jpg')
        ppm.unlink()
        (folder / 'art.json').write_text('{"source": "motiontest", "hasIcon": false, "hasBanner": true, "hasCover": false, "fetched": 0}')


def alternate(studio, label, span, first, second, press):
    """`press(first)`, then `press(second)`, every 1.2 s."""
    studio.front()
    time.sleep(1)
    state = {'next': 1.2, 'flip': True}

    def step(now):
        if now >= state['next']:
            press(first if state['flip'] else second)
            state['flip'] = not state['flip']
            state['next'] += 1.2

    report(label, sample(studio.pid, span, step), studio.pid)


FIRST_RUN = {'checkUpdatesAtLaunch': False, 'companionLink': False, 'onlinePlay': False, 'showsMenuBarItem': False, 'notifyBuilds': False}
STEPS = ['Welcome', 'Network', 'Engine', 'Keys', 'Library', 'Builds', 'Theme', 'Companion', 'Done']


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('app', type=Path)
    parser.add_argument('work', type=Path)
    parser.add_argument('--size', default='1280x860')
    parser.add_argument('--span', type=float, default=8)
    parser.add_argument('--phases', default='first,reduced,again')
    parser.add_argument('--themes', default=','.join(key for key, _ in THEMES), help='the themes the themes phase measures (their IDs)')
    parser.add_argument('--ambients', action='store_true', help='the themes phase with the banner light and the gold dust turned on')
    options = parser.parse_args()
    options.work.mkdir(parents=True, exist_ok=True)
    studio = Studio(options.app.resolve(), options.work.resolve(), options.size)
    span = options.span
    phases = options.phases.split(',')
    print(f'GPU at idle before launch: {sum(gpu() or 0 for _ in range(8)) / 8:.1f} %; screen locked: {screen_locked()}', flush=True)
    try:
        if 'first' in phases:
            print('-- first run, full motion')
            studio.reset(FIRST_RUN)
            studio.launch()
            print(f'   app {studio.ax("active", studio.pid).stdout.strip()}, window seen: {studio.window_seen}')
            rest(studio, 'Welcome at rest', span)
            changes(studio, 'steps changing every 1.2 s (Welcome, Network)', span)
            hidden_states(studio, 'Welcome', span)
            for step in STEPS[1:]:
                studio.menu('Next Step')
                rest(studio, f'{step} at rest', span)
            studio.menu('Previous Step')
            time.sleep(1.5)
            changes(studio, 'steps changing every 1.2 s (Companion, Done)', span)
            time.sleep(1.5)
            studio.menu('Next Step')   # Start, at Done
            time.sleep(0.1)
            report('the hand-off (Start), its first 2 s', sample(studio.pid, 2), studio.pid)
            rest(studio, 'the theme after the setup, at rest', span, settle=4)
        if 'reduced' in phases:
            print('-- first run, Motion reduced (the path Reduce Motion, Low Power Mode and a hot Mac take)')
            studio.reset(FIRST_RUN)
            studio.launch('-studioMotion', 'reduced')
            rest(studio, 'Welcome at rest', span)
            changes(studio, 'steps changing every 1.2 s (Welcome, Network)', span)
        if 'again' in phases:
            print('-- the setup again, over Next-Gen Console (Help › Setup Assistant…)')
            studio.reset(dict(FIRST_RUN, setupCompleted=True, setupVersion=2, studioTheme='nextGenConsole'))
            studio.launch()
            rest(studio, 'the theme alone, at rest', span, settle=3)
            studio.menu('Setup Assistant…')
            rest(studio, 'Welcome over the theme, at rest', span)
            for _ in range(6):
                studio.menu('Next Step')
                time.sleep(0.8)
            rest(studio, 'Theme step, at rest', span)
            state = {'next': 1.0, 'index': 0}
            themes = ['Apple Premium', 'Luxury Gaming', 'Neo Japanese', 'Next-Gen Console']

            def choose(now):
                if now >= state['next']:
                    studio.menu(themes[state['index'] % len(themes)])
                    state['index'] += 1
                    state['next'] += 2

            report('choosing a theme every 2 s (View › Theme)', sample(studio.pid, span, choose), studio.pid)
            rest(studio, 'Theme step after the choices, at rest', span)
            hidden_states(studio, 'Theme step', span)
        if 'changes' in phases:
            # The step-change budget (spec §3.1: ≤ 5 % averaged, ≤ 15 % peak), three runs each and the median, at each motion level
            for level in ('full', 'reduced', 'off'):
                print(f'-- step changes, Motion {level}: three runs of {span:g} s each, the median')
                studio.reset(FIRST_RUN)
                studio.launch('-studioMotion', level)
                rest(studio, 'Welcome at rest', span)
                runs = []
                for _ in range(3):
                    studio.front()
                    time.sleep(1)
                    state = {'next': 1.2, 'forward': True}

                    def press(now):
                        if now >= state['next']:
                            studio.menu('Next Step' if state['forward'] else 'Previous Step')
                            state['forward'] = not state['forward']
                            state['next'] += 1.2

                    runs.append(sample(studio.pid, span, press))
                    if not state['forward']:
                        studio.menu('Previous Step')
                total = sorted(r[0] for r in runs)[1]
                peak = sorted(r[1] for r in runs)[1]
                print(f'   runs: ' + ', '.join(f'{r[0]:.1f} % (peak {r[1]:.1f} %)' for r in runs))
                report(f'Motion {level}: Welcome <-> Network, median', (total, peak, sorted(r[2] for r in runs)[1]), studio.pid)
        if 'walk' in phases:
            print('-- first run, a walk forward through the nine steps, one every 1.2 s (each step seen for the first time)')
            studio.reset(FIRST_RUN)
            studio.launch()
            rest(studio, 'Welcome at rest', span)
            state = {'next': 1.2}

            def forward(now):
                if now >= state['next'] and state['next'] < 1.2 * 9:
                    studio.menu('Next Step')
                    state['next'] += 1.2

            report('Welcome to Done, a step every 1.2 s', sample(studio.pid, 1.2 * 8 + 0.5, forward), studio.pid)
        if 'themes' in phases:
            library = make_library(options.work.resolve())
            engine = Path(__file__).resolve().parents[2]
            for key, title in [theme for theme in THEMES if theme[0] in options.themes.split(',')]:
                print(f'-- {title}, a library of {len(GAMES)} fictional games')
                ambients = {'studioBannerLight': True, 'studioGoldDust': True} if options.ambients else {}
                studio.reset(dict(FIRST_RUN, setupCompleted=True, setupVersion=2, studioTheme=key, enginePath=str(engine), downloadArtwork=True, **ambients))
                run('defaults', 'write', BUNDLE_ID, 'libraryFolders', '-array', library)
                make_artwork(studio.home)
                studio.launch()
                time.sleep(4)   # the scan
                rest(studio, f'{title} at rest', span, settle=4)
                studio.menu('Library')
                time.sleep(1.5)
                if studio.window_seen:
                    alternate(studio, f'{title}: the selection moving, a cover every 1.2 s', span, GAMES[1][0], GAMES[2][0], studio.press_cover)
                    rest(studio, f'{title}: the library at rest after it', span, settle=2)
                else:
                    # A cover is pressed through the window's accessibility elements, which a locked screen does not list
                    print(f'{title}: the selection moving not measured: the window is not on screen (screen locked?)')
                alternate(studio, f'{title}: the page changing every 1.2 s (Home, Library)', span, 'Home', 'Library', studio.menu)
                rest(studio, f'{title}: at rest after the changes', span, settle=2)
                hidden_states(studio, title, span)
    finally:
        studio.cleanup()
        print('test preferences deleted')


if __name__ == '__main__':
    sys.exit(main())
