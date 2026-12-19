#!/usr/bin/env python3
"""What AetherNX Studio's motion costs: the app's CPU and the GPU while the setup rests on each step, while its steps change, while a
theme is chosen, and while the window is covered, in the Dock, hidden or behind another app (animated setup spec §3.1, §3.4).

    studio/tools/motion_cost.py <AetherNX.app> <work folder> [--size 1280x860] [--span 8] [--phases first,reduced,again]

It never runs the app as itself: it copies the app under its own bundle ID (io.github.icosisenpai.aethernx.motiontest), gives it a home
folder in <work folder> (CFFIXED_USER_HOME) and runs it in a sandbox with no outgoing network and no writes in the real home folder. It
starts with no engine, no library and no keys, so nothing of this Mac's games is read, and with App Nap off so nothing is throttled. It
moves through the steps with View › Previous Step / Next Step through the accessibility interface (the terminal running this needs
Accessibility access), and deletes the test preferences domain at the end.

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
        result = self.ax('menu', self.pid, title)
        if result.returncode:
            print(f'      (no menu item {title!r})')
        return result.returncode == 0

    @property
    def window_seen(self):
        return self.ax('windows', self.pid).stdout.strip() not in ('', '0') and not screen_locked()

    def quit(self):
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


FIRST_RUN = {'checkUpdatesAtLaunch': False, 'companionLink': False, 'onlinePlay': False, 'showsMenuBarItem': False, 'notifyBuilds': False}
STEPS = ['Welcome', 'Network', 'Engine', 'Keys', 'Library', 'Builds', 'Theme', 'Companion', 'Done']


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('app', type=Path)
    parser.add_argument('work', type=Path)
    parser.add_argument('--size', default='1280x860')
    parser.add_argument('--span', type=float, default=8)
    parser.add_argument('--phases', default='first,reduced,again')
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
    finally:
        studio.cleanup()
        print('test preferences deleted')


if __name__ == '__main__':
    sys.exit(main())
