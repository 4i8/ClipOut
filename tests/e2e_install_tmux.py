#!/usr/bin/env python3
"""Whole life cycle as a user sees it, in a REAL interactive pwsh inside tmux, with a
throw-away HOME: `irm | iex` install -> use -> new window -> rename -> update ->
uninstall -> reinstall. The repository is served from a local web server standing in
for raw.githubusercontent.com.

Linux/macOS only (needs tmux).   python3 tests/e2e_install_tmux.py [path-to-pwsh]
"""
import os, subprocess, sys, time, tempfile, shutil, socket, textwrap

PWSH = shutil.which(sys.argv[1] if len(sys.argv) > 1 else "pwsh") or sys.argv[1]
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOME = tempfile.mkdtemp(prefix="clhome-")
CLIP = os.path.join(HOME, "clip.txt")
PROFILE = os.path.join(HOME, ".config/powershell/Microsoft.PowerShell_profile.ps1")
MODULE = os.path.join(HOME, ".local/share/powershell/Modules/ClipLast")
SESSION = "clinstall"

sock = socket.socket(); sock.bind(("127.0.0.1", 0)); PORT = sock.getsockname()[1]; sock.close()
server = subprocess.Popen([sys.executable, "-m", "http.server", str(PORT), "--bind", "127.0.0.1", "--directory", ROOT],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
BASE = f"http://127.0.0.1:{PORT}"

# The user's existing profile (also provides a file-backed clipboard for the headless box).
USER_PROFILE = textwrap.dedent(f"""\
    # existing user configuration
    Import-Module PSReadLine
    function prompt {{ "PS> " }}
    function global:Set-Clipboard {{ param($Value) [IO.File]::WriteAllText('{CLIP}', ($Value -join "`n")) }}
    $env:MY_SETTING = 'keep me'
    """)
os.makedirs(os.path.dirname(PROFILE))
open(PROFILE, "w").write(USER_PROFILE)

ENV = dict(os.environ, HOME=HOME, NO_PROXY="127.0.0.1,localhost", no_proxy="127.0.0.1,localhost",
           POWERSHELL_TELEMETRY_OPTOUT="1", CLIPLAST_BASE_URL=BASE,
           CLIPLAST_DATA_DIR=os.path.join(HOME, "cl-data"))
for k in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "CLIPLAST_CONFIG_DIR"):
    ENV.pop(k, None)


def tmux(*a):
    return subprocess.run(["tmux", *a], capture_output=True, text=True, env=ENV).stdout


def new_window(_retry=True):
    """A brand-new PowerShell window: normal start-up, profile and all."""
    # a second session keeps the tmux server alive across the kill below; without it the
    # server can be shutting down just as the new session is created, and the session is lost
    tmux("new-session", "-d", "-s", SESSION + "-keep", "sleep 3600")
    tmux("kill-session", "-t", SESSION)
    envs = " ".join(f"{k}='{v}'" for k, v in ENV.items() if k in
                    ("HOME", "NO_PROXY", "no_proxy", "POWERSHELL_TELEMETRY_OPTOUT", "CLIPLAST_BASE_URL", "CLIPLAST_DATA_DIR"))
    tmux("new-session", "-d", "-s", SESSION, "-x", "140", "-y", "40", f"env {envs} {PWSH} -NoLogo")
    end = time.time() + 30          # wait for the first prompt instead of guessing a delay
    while time.time() < end and "PS>" not in screen():
        time.sleep(0.3)
    if "PS>" not in screen() and _retry:
        new_window(_retry=False)    # tmux occasionally loses a session created right after a kill
        return
    time.sleep(1)


def screen():
    return tmux("capture-pane", "-t", SESSION, "-p", "-S", "-3000")


def run(line, timeout=40):
    tmux("send-keys", "-t", SESSION, "-l", "--", line)
    tmux("send-keys", "-t", SESSION, "Enter")
    time.sleep(0.5)
    end = time.time() + timeout
    while time.time() < end:
        lines = [l for l in screen().split("\n") if l.strip()]
        if lines and lines[-1].rstrip() == "PS>":
            return
        time.sleep(0.2)
    raise RuntimeError("prompt did not come back (line: " + line + ")\n[" + screen()[-1500:] + "]\nsessions: " + tmux("ls"))


def tail(n=8):
    return "\n".join([l for l in screen().split("\n") if l.strip()][-n:])


def copy(command="cl"):
    if os.path.exists(CLIP):
        os.remove(CLIP)
    run(command)
    return open(CLIP).read() if os.path.exists(CLIP) else None


results = []


def check(name, ok, detail=""):
    results.append((name, bool(ok)))
    print(("PASS  " if ok else "FAIL  ") + name)
    if not ok and detail:
        print(textwrap.indent(str(detail), "        "))


def profile():
    return open(PROFILE).read()


try:
    # 1. fresh install with the documented one-liner
    new_window()
    run("cl")
    check("before install: no cl command", "is not recognized" in tail(), tail())
    run(f"irm {BASE}/install.ps1 | iex")
    out = tail(10)
    check("fresh install via `irm | iex` succeeds", "is installed." in out and "Module installed" in out, out)
    check("installer says it is active in this window", "It is active in this window" in out, out)
    check("module files landed in the user module folder", os.path.exists(os.path.join(MODULE, "ClipLast.psd1")))
    check("profile: one marked block at the top, then the original content untouched",
          profile().endswith(USER_PROFILE) and profile().startswith("# >>> ClipLast >>>") and profile().count("Import-Module ClipLast") == 1, profile())
    run("(Get-ClState).Engine")
    check("the window that ran the installer is not re-hosted: it uses the transcript engine", tail(2).split("\n")[0].strip() == "Transcript", tail(3))
    run("/bin/echo right-away")
    check("works in the same window, no restart", copy() == "right-away", tail())

    # 2. clean new session
    new_window()
    run("(Get-ClState).Engine")
    check("new window runs inside the terminal recorder", tail(2).split("\n")[0].strip() == "Pty", tail(3))
    run("Clear-ClipboardOutputHistory")
    run("$env:MY_SETTING")
    check("new window: user's own profile settings still load", "keep me" in tail(3), tail())
    run("/bin/echo v24.14.0")
    check("new window: cl copies the last output", copy() == "v24.14.0", tail())
    run("Get-Location")
    loc = copy() or ""
    check("new window: cl with a PowerShell command", loc.startswith("Path\n----\n/"), repr(loc))
    got = copy("cl all")
    check("new window: cl all", got == f"PS> $env:MY_SETTING\nkeep me\n\nPS> /bin/echo v24.14.0\nv24.14.0\n\nPS> Get-Location\n{loc}", repr(got))

    # 3. repeated install = update, no duplicate profile entry
    before = profile()
    run(f"irm {BASE}/install.ps1 | iex")
    check("second install reports an update and leaves the profile alone",
          "Module updated" in tail(10) and "Profile already loads ClipLast" in tail(10) and profile() == before, tail(10))
    check("updating in the window that is being recorded raises no error",
          "Remove-Item" not in screen() and "being used by another process" not in screen(), tail(14))
    run("/bin/echo after-update")
    check("still works after updating in place", copy() == "after-update", tail())
    run("(Get-ClState).Engine")
    check("after updating in a recorded window the recorder is still in use", tail(2).split("\n")[0].strip() == "Pty", tail(3))
    run("python3 -c \"import sys; print(sys.stdout.isatty())\"")
    check("programs still see a real terminal after the update", copy() == "True", tail())
    run("Import-Module ClipLast -Force")
    run("/bin/echo forced")
    check("Import-Module -Force in a live window keeps working", copy() == "forced", tail())

    # 4. command customization, persisted
    run("Set-ClipboardOutputCommand -Name copyout")
    run("/bin/echo custom")
    check("renamed command works at once", copy("copyout") == "custom", tail())
    new_window()
    run("/bin/echo custom-persisted")
    check("renamed command survives a new window", copy("copyout") == "custom-persisted", tail())
    check("renamed command: `copyout all`", (copy("copyout all") or "").endswith("PS> /bin/echo custom-persisted\ncustom-persisted"), tail())
    run("cl")
    check("old name is not defined in the new window", "is not recognized" in tail(), tail())
    run(f"irm {BASE}/install.ps1 | iex")
    new_window()
    run("/bin/echo kept")
    check("update keeps the chosen name", copy("copyout") == "kept", tail())

    # 4b. the transcript engine as an explicit choice, and back
    run("Set-ClEngine Transcript")
    new_window()
    run("(Get-ClState).Engine")
    check("Set-ClEngine Transcript: new windows use the transcript engine", tail(2).split("\n")[0].strip() == "Transcript", tail(3))
    run("/bin/echo via-transcript")
    check("...and copying works there", copy("copyout") == "via-transcript", tail())
    run("Set-ClEngine Auto")
    new_window()
    run("(Get-ClState).Engine")
    check("Set-ClEngine Auto: back to the recorder", tail(2).split("\n")[0].strip() == "Pty", tail(3))

    # 4c. an interactive shell started inside a recorded window shares the recording
    run("/bin/echo outer-before")
    tmux("send-keys", "-t", SESSION, "-l", "--", f"{PWSH} -NoLogo"); tmux("send-keys", "-t", SESSION, "Enter"); time.sleep(5)
    run("(Get-ClState).Engine")
    check("nested interactive pwsh: uses the recorder it is already inside", tail(2).split("\n")[0].strip() == "Pty", tail(3))
    run("/bin/echo inner-output")
    check("nested interactive pwsh: copy works", copy("copyout") == "inner-output", tail())
    run("exit")
    run("/bin/echo outer-after")
    check("back in the outer shell: copy still works", copy("copyout") == "outer-after", tail())

    # 5. uninstall with the documented one-liner
    run(f"irm {BASE}/uninstall.ps1 | iex")
    out = tail(10)
    check("uninstall via `irm | iex` succeeds", "ClipLast is uninstalled." in out, out)
    check("uninstall: profile is exactly the user's original", profile() == USER_PROFILE, profile())
    check("uninstall: module folder is gone", not os.path.exists(MODULE))
    check("uninstall: settings are gone", not os.path.exists(os.path.join(HOME, ".config/ClipLast/config.json")))
    run("copyout")
    check("uninstall: command is gone from the window that ran it", "is not recognized" in tail(), tail())
    new_window()
    run("$env:MY_SETTING")
    check("after uninstall a new window starts cleanly with the user's profile", "keep me" in tail(3) and "ClipLast" not in screen(), screen()[-400:])
    run("cl")
    check("after uninstall: no cl", "is not recognized" in tail(), tail())

    # 6. reinstall, with a name chosen at install time
    run(f"$env:CLIPLAST_COMMAND = 'c'; irm {BASE}/install.ps1 | iex")
    check("reinstall succeeds", "is installed." in tail(10) and "Module installed" in tail(10), tail(10))
    new_window()
    run("/bin/echo again")
    check("reinstall: command name chosen through CLIPLAST_COMMAND", copy("c") == "again", tail())
    check("reinstall: one profile entry", profile().count("Import-Module ClipLast") == 1, profile())
finally:
    server.terminate()
    tmux("kill-session", "-t", SESSION)
    tmux("kill-session", "-t", SESSION + "-keep")
    shutil.rmtree(HOME, ignore_errors=True)

failed = [n for n, ok in results if not ok]
print(f"\n{len(results) - len(failed)}/{len(results)} passed")
sys.exit(1 if failed else 0)
