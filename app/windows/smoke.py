"""Starts the built app on an empty profile and tries what only the running app
can show: its window, its lock, its recording pill and its way out.

    python smoke.py <folder of Offhand.exe> <folder for screenshots>

It runs on GitHub's machines. It refuses to touch a profile that has something
in it.
"""

import ctypes
import json
import os
import sqlite3
import subprocess
import sys
import time
from ctypes import wintypes
from pathlib import Path

user32 = ctypes.WinDLL("user32", use_last_error=True)
user32.SendMessageTimeoutW.argtypes = [
    wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM,
    wintypes.UINT, wintypes.UINT, ctypes.POINTER(ctypes.c_size_t),
]
user32.PostMessageW.argtypes = [
    wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM,
]
user32.GetForegroundWindow.restype = wintypes.HWND
EnumProc = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)

WM_CLOSE, WM_QUERYENDSESSION, WM_ENDSESSION, WM_COMMAND = 0x10, 0x11, 0x16, 0x111
# The menu of the notification area icon, in runner/tray.h.
MENU_TOGGLE, MENU_QUIT = 2, 4
MAIN, PILL = "OffhandWindow", "OffhandPill"

FOLDER = Path(sys.argv[1]).resolve()
SHOTS = Path(sys.argv[2]).resolve()
PROFILE = Path(os.environ["LOCALAPPDATA"], "io.github.samuelhe52.offhand")
if FOLDER.name == "Debug":
    PROFILE = PROFILE.with_name(PROFILE.name + ".dev")

started = []


def start(*arguments):
    app = subprocess.Popen([FOLDER / "Offhand.exe", *arguments], cwd=SHOTS)
    started.append(app)
    return app


def text_of(window):
    text = ctypes.create_unicode_buffer(2048)
    # A window that hangs must not hang this script.
    user32.SendMessageTimeoutW(
        window, 0x0D, len(text), ctypes.addressof(text), 2, 2000, None)
    return text.value


def class_of(window):
    name = ctypes.create_unicode_buffer(256)
    user32.GetClassNameW(window, name, len(name))
    return name.value


def children(parent=None):
    found = []
    add = EnumProc(lambda window, _: found.append(window) or True)
    if parent:
        user32.EnumChildWindows(parent, add, 0)
    else:
        user32.EnumWindows(add, 0)
    return found


def windows_of(app):
    def owner(window):
        process = wintypes.DWORD()
        user32.GetWindowThreadProcessId(window, ctypes.byref(process))
        return process.value
    return [window for window in children() if owner(window) == app.pid]


def window_of(app, kind=MAIN):
    return next((w for w in windows_of(app) if class_of(w) == kind), None)


def shown(app, kind=MAIN):
    window = window_of(app, kind)
    return bool(window and user32.IsWindowVisible(window))


def title_bar(app):
    """How much taller the window is than what is in it."""
    outer, inner = wintypes.RECT(), wintypes.RECT()
    user32.GetWindowRect(window_of(app), ctypes.byref(outer))
    user32.GetClientRect(window_of(app), ctypes.byref(inner))
    return outer.bottom - outer.top - inner.bottom


def message(app):
    """What a message box of the app says, or nothing."""
    for window in windows_of(app):
        if class_of(window) == "#32770":
            return " / ".join(filter(None, map(text_of, [window, *children(window)])))


def until(what, true, app, seconds=60):
    """Waits for something that `app` should do. Its end counts as a failure."""
    print("-", what, flush=True)
    end = time.monotonic() + seconds
    while not true():
        if (code := app.poll()) is not None:
            raise SystemExit(f"The app ended with {code:#x}, waiting for: {what}")
        if problem := message(app):
            raise SystemExit(f"The app shows a message: {problem}")
        if time.monotonic() > end:
            raise SystemExit(f"Did not happen in {seconds} seconds: {what}")
        time.sleep(0.2)


def ended(what, app, seconds=60):
    print("-", what, flush=True)
    try:
        code = app.wait(seconds)
    except subprocess.TimeoutExpired:
        raise SystemExit(f"Did not end in {seconds} seconds: {message(app) or what}")
    if code:
        raise SystemExit(f"Ended with {code:#x}: {what}")


def check(what, true):
    print("-", what, flush=True)
    if not true:
        raise SystemExit(f"Not so: {what}")


def shoot(name):
    time.sleep(3)  # for animations, and for pages that load
    subprocess.run(["powershell", "-NoProfile", "-Command", f"""
        Add-Type -AssemblyName System.Windows.Forms, System.Drawing
        $area = [Windows.Forms.SystemInformation]::VirtualScreen
        $image = New-Object Drawing.Bitmap $area.Width, $area.Height
        [Drawing.Graphics]::FromImage($image).CopyFromScreen($area.Location, [Drawing.Point]::Empty, $area.Size)
        $image.Save('{SHOTS / name}.png')
    """], check=True)


def finish_welcome():
    with sqlite3.connect(PROFILE / "profile.sqlite3") as db:
        row = db.execute("SELECT data FROM kv WHERE name='settings'").fetchone()
        settings = json.loads(row[0]) if row else {}
        settings["onboardingComplete"] = True
        db.execute("INSERT OR REPLACE INTO kv VALUES('settings', ?)",
                   [json.dumps(settings)])
    db.close()


def run():
    two = [start(), start()]
    print("- of two that start together, one stays", flush=True)
    end = time.monotonic() + 60
    while not (gone := [app for app in two if app.poll() is not None]):
        if time.monotonic() > end:
            raise SystemExit("Both kept running")
        time.sleep(0.1)
    ended("the other leaves in peace", gone[0])
    app = next(app for app in two if app is not gone[0])
    until("the window opens", lambda: shown(app), app)
    check("it has a title bar", title_bar(app) > 20)
    shoot("1-first-start")

    user32.PostMessageW(window_of(app), WM_CLOSE, 0, 0)
    until("closing the window hides it", lambda: not shown(app), app)
    time.sleep(2)
    check("the app goes on without it", app.poll() is None)
    ended("starting it again ends by itself", start())
    until("and shows the window", lambda: shown(app), app)
    check("one copy runs", [a for a in started if a.poll() is None] == [app])
    user32.PostMessageW(window_of(app), WM_COMMAND, MENU_QUIT, 0)
    ended("Quit ends the app", app)

    finish_welcome()
    app = start("--background")
    until("it starts in the background", lambda: window_of(app), app)
    ended("a second background start changes nothing", start("--background"))
    time.sleep(5)
    check("the window stays hidden", app.poll() is None and not shown(app))
    other = subprocess.Popen(["charmap.exe"])
    started.append(other)
    seen = lambda: [w for w in windows_of(other) if user32.IsWindowVisible(w)]
    until("another app is open", seen, other)
    time.sleep(2)
    user32.SetForegroundWindow(seen()[0])
    time.sleep(1)
    before = user32.GetForegroundWindow()
    print("  in front:", text_of(before), flush=True)
    # There is no microphone, so this ends with a message.
    user32.PostMessageW(window_of(app), WM_COMMAND, MENU_TOGGLE, 0)
    until("dictating shows the pill", lambda: shown(app, PILL), app)
    shoot("2-pill")
    check("without the main window", not shown(app))
    check("the keyboard stays with the other app",
          user32.GetForegroundWindow() == before)
    until("the pill leaves", lambda: not shown(app, PILL), app)
    ended("a normal start ends by itself", start())
    until("and shows the window", lambda: shown(app), app)
    shoot("3-home")

    window, answer = window_of(app), ctypes.c_size_t()
    user32.SendMessageTimeoutW(
        window, WM_QUERYENDSESSION, 0, 0, 2, 10000, ctypes.byref(answer))
    check("it lets Windows sign out", answer.value == 1)
    user32.PostMessageW(window, WM_ENDSESSION, 1, 0)
    ended("and ends by itself", app)


def explain():
    for app in started:
        code = app.poll()
        print(f"\nProcess {app.pid}:", "running" if code is None else f"{code:#x}")
        for window in windows_of(app) if code is None else []:
            if user32.IsWindowVisible(window):
                print(f"  {class_of(window)}: {text_of(window)}")
    shoot("failure")
    for log in PROFILE.glob("logs/*"):
        print(f"\n{log}\n" + log.read_text("utf-8", "replace")[-4000:])
    print("\nWhat Windows says about crashes:", flush=True)
    subprocess.run(["powershell", "-NoProfile", "-Command", """
        Get-WinEvent -MaxEvents 3 -FilterHashtable @{
          LogName = 'Application'; ProviderName = 'Application Error'
        } | Format-List TimeCreated, Message
    """])


if PROFILE.exists():
    raise SystemExit(f"{PROFILE} is in use")
SHOTS.mkdir(parents=True, exist_ok=True)
try:
    run()
except BaseException:
    explain()
    raise
finally:
    for app in started:
        if app.poll() is None:
            app.kill()
