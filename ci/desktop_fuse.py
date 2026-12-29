"""Exercise published Linux x86_64 packages in a new desktop and user profile."""
from pathlib import Path
import os
import subprocess as sp
import sys
import time
import traceback

from PIL import ImageGrab

out = Path("proof").resolve()
packages = Path(sys.argv[1])
home = Path.home()
report = (out / "observations.txt").open("w", buffering=1)


def note(*args):
    print(*args)
    print(*args, file=report)


def run(*args):
    return sp.check_output(args, text=True, timeout=10).strip()


def wait_until(fn, seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if result := fn():
            return result
        time.sleep(.3)
    raise RuntimeError(f"Timeout waiting for {fn.__name__}")


def desktop():
    try:
        wm = run("wmctrl", "-m")
    except sp.CalledProcessError:
        return False
    return "xfwm4" in wm.lower() and all(sp.call(["pgrep", "-x", name], stdout=sp.DEVNULL) == 0
                                 for name in ("xfdesktop", "xfce4-panel"))


def window_for(pid):
    for line in run("wmctrl", "-lpG").splitlines():
        cols = line.split()
        if len(cols) >= 8 and cols[2] == str(pid) and int(cols[5]) >= 700:
            return cols[0]


def client_rect(wid):
    props = dict(s.split("=") for s in run("xdotool", "getwindowgeometry", "--shell", wid).splitlines())
    return tuple(int(props[n]) for n in ("X", "Y", "WIDTH", "HEIGHT"))


def capture(stem, wid):
    time.sleep(1)
    img = ImageGrab.grab()
    img.save(out / (stem + ".png"))
    x, y, w, h = client_rect(wid)
    client = img.crop((x+10, y+35, x+w-10, y+h-10))
    assert client.convert("L").getextrema()[1] - client.convert("L").getextrema()[0] > 70
    return client


def check(name, version, binary):
    file = packages / f"Blazium{name}-{version}-x86_64.AppImage"
    note(name, version, "normal launch as uid", os.getuid())
    with (home / (name + ".log")).open("w") as log:
        app = sp.Popen([str(file)], cwd=packages, stdout=log, stderr=sp.STDOUT)
    try:
        def find_window():
            assert app.poll() is None, f"{name} exited early ({app.returncode})"
            return window_for(app.pid)
        wid = wait_until(find_window, 40)
        exe = Path(os.readlink(f"/proc/{app.pid}/exe"))
        mount = exe.parents[2]
        note("window", wid, "process", app.pid, "actual executable", exe)
        assert exe == mount / "usr/bin" / binary
        assert mount.is_mount() and mount.name.startswith(".mount_")
        fs = run("findmnt", "-n", "-M", str(mount), "-o", "FSTYPE,OPTIONS")
        note("mounted", fs)
        assert fs.split()[0].startswith("fuse") and "ro" in fs.split()[1].split(",")
        assert (exe.parent / ".blazium-appimage").is_file()
        assert (exe.parent / "VERSION").read_text().strip().lstrip("v") == version
        time.sleep(7)
        run("wmctrl", "-ia", wid)
        run("xdotool", "mousemove", "16", "500")
        note("visible", run("xdotool", "getwindowname", wid), client_rect(wid))
        initial = capture(name + "-start", wid)
        initial.save(home / "client.png")
        words = run("tesseract", str(home / "client.png"), "stdout", "--psm", "11")
        note("screen text", " ".join(words.split())[:370])
        assert len(words.strip()) > 12, "No readable client content"
        run("xdotool", "key", "Tab", "Tab")
        time.sleep(.5)
        run("wmctrl", "-ir", wid, "-e", "0,100,85,1240,805")
        time.sleep(2)
        assert client_rect(wid)[2] > 1150
        resized = capture(name + "-keyboard-resize", wid)
        note("after keyboard and resize", client_rect(wid))
        assert resized.size != initial.size
        run("xdotool", "windowminimize", wid)
        time.sleep(1)
        assert "IsUnMapped" in run("xwininfo", "-id", wid)
        run("wmctrl", "-ia", wid)
        time.sleep(1)
        assert "IsViewable" in run("xwininfo", "-id", wid)
        capture(name + "-restored", wid)
        note("minimized and restored")
        run("wmctrl", "-ic", wid)
        code = app.wait(timeout=18)
        wait_until(lambda: not mount.is_mount(), 12)
        note("window close", code, "mount gone", not mount.is_mount())
        assert code == 0
        logs = (home / (name + ".log")).read_text(errors="replace")
        assert not any(x in logs for x in ("SCRIPT ERROR", "Failed to load project", "Cannot open display", "Segmentation fault"))
        note(name, "PASS")
    finally:
        if app.poll() is None:
            app.terminate()
            try:
                app.wait(timeout=6)
            except sp.TimeoutExpired:
                app.kill()
                app.wait()
        for line in (home / (name + ".log")).read_text(errors="replace").splitlines()[:35]:
            if any(x in line for x in ("ERROR:", "WARNING:", "OpenGL", "libfuse", "AppImage", "Engine v")):
                print(line[:180])


assert os.getuid() != 0
session = sp.Popen(["xfce4-session"], stdout=(home / "session.log").open("w"), stderr=sp.STDOUT)
failures = []
try:
    wait_until(desktop, 25)
    time.sleep(3)
    note(run("lsb_release", "-ds"), run("wmctrl", "-m"), run("glxinfo", "-B"))
    for item in [("Launcher", "0.2.77", "BlaziumLauncher"), ("Hub", "0.1.52", "blazium-hub")]:
        try:
            check(*item)
        except Exception:
            traceback.print_exc()
            failures.append(item[0])
            ImageGrab.grab().save(out / (item[0] + "-failure.png"))
            print(run("wmctrl", "-lpG"))
    assert not failures, failures
finally:
    session.terminate()
