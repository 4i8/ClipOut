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
MODULE = os.path.join(HOME, ".local/share/powershell/Modules/ClipOut")
SESSION = "clinstall"

sock = socket.socket(); sock.bind(("127.0.0.1", 0)); PORT = sock.getsockname()[1]; sock.close()
server = subprocess.Popen([sys.executable, "-m", "http.server", str(PORT), "--bind", "127.0.0.1", "--directory", ROOT],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
BASE = f"http://127.0.0.1:{PORT}"

# The user's existing profile (also provides a file-backed clipboard for the headless box).
USER_PROFILE = textwrap.dedent(f"""\
    # existing user configuration
    Import-Module PSReadLine
    Set-PSReadLineOption -EditMode Windows
    function prompt {{ "PS> " }}
    function global:Set-Clipboard {{ param($Value) [IO.File]::WriteAllText('{CLIP}', ($Value -join "`n")) }}
    $env:MY_SETTING = 'keep me'
    """)
os.makedirs(os.path.dirname(PROFILE))
open(PROFILE, "w").write(USER_PROFILE)

ENV = dict(os.environ, HOME=HOME, NO_PROXY="127.0.0.1,localhost", no_proxy="127.0.0.1,localhost",
           POWERSHELL_TELEMETRY_OPTOUT="1", CLIPOUT_BASE_URL=BASE,
           CLIPOUT_DATA_DIR=os.path.join(HOME, "cl-data"))
for k in ("XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME", "CLIPOUT_CONFIG_DIR"):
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
                    ("HOME", "NO_PROXY", "no_proxy", "POWERSHELL_TELEMETRY_OPTOUT", "CLIPOUT_BASE_URL", "CLIPOUT_DATA_DIR"))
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


def wait_prompt(timeout=40):
    end = time.time() + timeout
    while time.time() < end:
        lines = [l for l in screen().split("\n") if l.strip()]
        if lines and lines[-1].rstrip() == "PS>":
            return True
        time.sleep(0.2)
    return False


def start(line):
    """Type a line and press Enter, without waiting for the prompt (the installer asks questions)."""
    tmux("send-keys", "-t", SESSION, "-l", "--", line)
    tmux("send-keys", "-t", SESSION, "Enter")


def wait_for(text, timeout=40):
    end = time.time() + timeout
    while time.time() < end:
        if text in tail(8):
            time.sleep(0.4)
            return True
        time.sleep(0.2)
    return False


def key(name):
    tmux("send-keys", "-t", SESSION, name)
    time.sleep(0.15)


def type_text(text):
    tmux("send-keys", "-t", SESSION, "-l", "--", text)


def press(name, settle=0.9):
    """Press a shortcut at the prompt; return what landed on the clipboard (or None)."""
    if os.path.exists(CLIP):
        os.remove(CLIP)
    tmux("send-keys", "-t", SESSION, name)
    time.sleep(settle)
    return open(CLIP).read() if os.path.exists(CLIP) else None


def tail(n=8):
    return "\n".join([l for l in screen().split("\n") if l.strip()][-n:])


def copy(command="cot"):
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
    run("cot")
    check("before install: no cot command", "is not recognized" in tail(), tail())
    start(f"irm {BASE}/install.ps1 | iex")
    check("first install in a terminal asks for the command name, filled in with cot",
          wait_for("Enter to accept") and "? Command name  cot  Enter to accept, or edit it" in tail(2), tail(4))
    key("Enter")
    asked = wait_for("No shortcuts")
    q = tail(5)
    check("the answer collapses to one ticked line", "\u2714 Command name  cot" in q, q)
    check("then one list for the shortcuts, the defaults first and selected",
          asked and "? Keyboard shortcuts" in q and "\u276f Use Alt+C and Alt+O" in q and "    Choose my own keys" in q and "    No shortcuts" in q, q)
    key("Enter")
    asked = wait_for("No variable")
    check("then one list for the variable, $__ first", asked and "? Last output as a variable" in tail(5) and "\u276f Use $__" in tail(5) and "    Another name" in tail(5), tail(6))
    key("Enter")
    wait_prompt()
    out = tail(14)
    check("the variable is reported", "\u2714 Last output as a variable  $__" in out and "Variable: $__ holds the last output as lines of text." in out, out)
    check("Enter three times finishes the install with the defaults", "is installed." in out and "\u2714 Keyboard shortcuts  Alt+C copies the last output, Alt+O copies everything" in out
          and "Shortcuts: Alt+C copies the last output, Alt+O copies everything." in out, out)
    out = screen()
    check("fresh install via `irm | iex` succeeds", "is installed." in out and "Module installed" in out, tail(14))
    check("installer says it is active in this window", "It is active in this window" in out, out)
    check("module files landed in the user module folder", os.path.exists(os.path.join(MODULE, "ClipOut.psd1")))
    check("profile: one marked block at the top, then the original content untouched",
          profile().endswith(USER_PROFILE) and profile().startswith("# >>> ClipOut >>>") and profile().count("Import-Module ClipOut") == 1, profile())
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
    check("new window: cot copies the last output", copy() == "v24.14.0", tail())
    check("new window: Alt+C copies the last output", press("M-c") == "v24.14.0", tail())
    run("Get-Location")
    loc = copy() or ""
    check("new window: cot with a PowerShell command", loc.startswith("Path\n----\n/"), repr(loc))
    got = copy("cot all")
    check("new window: cot all", got == f"PS> $env:MY_SETTING\nkeep me\n\nPS> /bin/echo v24.14.0\nv24.14.0\n\nPS> Get-Location\n{loc}", repr(got))

    # 3. repeated install = update, no duplicate profile entry
    before = profile()
    run(f"irm {BASE}/install.ps1 | iex")
    check("an update asks nothing", "Command name" not in tail(10) and "Keyboard shortcuts" not in tail(10), tail(10))
    check("second install reports an update and leaves the profile alone",
          "Module updated" in tail(10) and "Profile already loads ClipOut" in tail(10) and profile() == before, tail(10))
    check("updating in the window that is being recorded raises no error",
          "Remove-Item" not in screen() and "being used by another process" not in screen(), tail(14))
    run("/bin/echo after-update")
    check("still works after updating in place", copy() == "after-update", tail())
    run("(Get-ClState).Engine")
    check("after updating in a recorded window the recorder is still in use", tail(2).split("\n")[0].strip() == "Pty", tail(3))
    run("python3 -c \"import sys; print(sys.stdout.isatty())\"")
    check("programs still see a real terminal after the update", copy() == "True", tail())
    run("Import-Module ClipOut -Force")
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
    run("cot")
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
    check("uninstall via `irm | iex` succeeds", "ClipOut is uninstalled." in out, out)
    check("uninstall: profile is exactly the user's original", profile() == USER_PROFILE, profile())
    check("uninstall: module folder is gone", not os.path.exists(MODULE))
    check("uninstall: settings are gone", not os.path.exists(os.path.join(HOME, ".config/ClipOut/config.json")))
    run("copyout")
    check("uninstall: command is gone from the window that ran it", "is not recognized" in tail(), tail())
    new_window()
    run("$env:MY_SETTING")
    check("after uninstall a new window starts cleanly with the user's profile", "keep me" in tail(3) and "ClipOut" not in screen(), screen()[-400:])
    run("cot")
    check("after uninstall: no cot", "is not recognized" in tail(), tail())

    # 6. reinstall, with a name chosen at install time: only the shortcuts are asked
    start(f"$env:CLIPOUT_COMMAND = 'c'; irm {BASE}/install.ps1 | iex")
    asked = wait_for("No shortcuts")
    check("a name given up front is not asked for again", asked and "Command name" not in tail(6), tail(8))
    key("Down"); key("Down"); time.sleep(0.4)
    check("the arrow keys move the selection", "\u276f No shortcuts" in tail(4) and "    Use Alt+C and Alt+O" in tail(4), tail(5))
    key("Enter")
    wait_for("No variable"); key("Down"); key("Down"); key("Enter")
    wait_prompt()
    check("reinstall succeeds", "is installed." in tail(14) and "Module installed" in screen(), tail(14))
    check("choosing no shortcuts is reported", "\u2714 Keyboard shortcuts  none" in tail(14) and "Shortcuts are off." in tail(14), tail(14))
    check("choosing no variable is reported", "\u2714 Last output as a variable  none" in tail(14) and "The last-output variable is off." in tail(14), tail(14))
    new_window()
    run("/bin/echo again")
    check("reinstall: command name chosen through CLIPOUT_COMMAND", copy("c") == "again", tail())
    check("reinstall: one profile entry", profile().count("Import-Module ClipOut") == 1, profile())
    check("no shortcuts: Alt+C copies nothing in a new window", press("M-c") is None, tail())
    key("Escape")
    run("'[' + $__ + ']'")
    check("no variable: $__ is empty in a new window", tail(2).split("\n")[0].strip() == "[]", tail(3))
    key("Escape")
    run("$env:CLIPOUT_COMMAND = $null")

    # 7. -Configure asks again: edit the name, press my own keys
    start(f"& ([scriptblock]::Create((irm {BASE}/install.ps1))) -Configure")
    check("-Configure shows the current name", wait_for("Enter to accept") and "? Command name  c  Enter to accept" in tail(2), tail(4))
    key("BSpace"); type_text("copy"); key("Enter"); time.sleep(0.6)
    check("a name that is already a command is refused with the reason", "'copy' already exists here (alias for Copy-Item)" in tail(2), tail(4))
    key("BSpace"); type_text("out"); time.sleep(0.3)
    check("the name can be edited in place", "? Command name  copout" in tail(3), tail(4))
    key("Enter"); wait_for("No shortcuts"); key("Down"); key("Enter")
    check("choosing my own keys asks for the first one", wait_for("press the keys") and "? Copy the last output  press the keys, or Enter for Alt+C" in tail(2), tail(4))
    key("x"); time.sleep(0.4)
    check("a plain letter is not accepted as a shortcut", "Hold Ctrl or Alt" in tail(2), tail(4))
    key("C-r"); time.sleep(0.4)
    check("a key PowerShell already uses is not accepted", "Ctrl+R already runs ReverseSearchHistory" in tail(2), tail(4))
    key("C-g"); time.sleep(0.4)
    check("pressing a free key takes it", "\u2714 Copy the last output  Ctrl+G" in tail(3) and "? Copy everything  press the keys, or Enter for Alt+O" in tail(3), tail(4))
    key("C-g"); time.sleep(0.4)
    check("the second key must differ from the first", "Ctrl+G is the other shortcut" in tail(2), tail(4))
    key("M-g")
    wait_for("No variable"); key("Down"); key("Enter")
    check("another name: asked without the $, with a suggestion", wait_for("Enter to accept") and "? Variable name, without the $  out  Enter to accept" in tail(2), tail(4))
    key("BSpace"); key("BSpace"); key("BSpace"); type_text("PID"); key("Enter"); time.sleep(0.5)
    check("a name PowerShell uses is refused", "$PID belongs to PowerShell." in tail(2), tail(4))
    key("BSpace"); key("BSpace"); key("BSpace"); type_text("last"); key("Enter")
    wait_prompt()
    out = tail(16)
    check("-Configure reports the variable", "\u2714 Variable name, without the $  last" in out and "Variable: $last holds the last output" in out, out)
    check("-Configure finishes and reports the choices", "is installed." in out and "\u2714 Copy everything  Alt+G" in out
          and "Shortcuts: Ctrl+G copies the last output, Alt+G copies everything." in out and "type: copout" in out, out)
    run("/bin/echo same-window")
    check("the chosen keys work at once in the same window", press("C-g") == "same-window", tail())
    new_window()
    run("/bin/echo first"); run("/bin/echo second")
    check("new window: the chosen name", copy("copout") == "second", tail())
    check("new window: my key for the last output", press("C-g") == "second", tail())
    check("new window: my key for everything", press("M-g") == "PS> /bin/echo first\nfirst\n\nPS> /bin/echo second\nsecond", tail())
    check("new window: the default keys are not taken", press("M-c") is None, tail())
    key("Escape")
    run("/bin/echo named"); run("'<' + $last + '> <' + $__ + '>'")
    check("new window: the variable has the chosen name, and $__ is not created", tail(2).split("\n")[0].strip() == "<named> <>", tail(3))
    key("Escape")

    # 8. coming from ClipLast, the earlier name
    run(f"irm {BASE}/uninstall.ps1 | iex")
    old_mod = os.path.join(HOME, ".local/share/powershell/Modules/ClipLast/0.3.1")
    os.makedirs(old_mod); open(os.path.join(old_mod, "ClipLast.psd1"), "w").write("@{ ModuleVersion = '0.3.1' }\n")
    os.makedirs(os.path.join(HOME, ".config/ClipLast"))
    open(os.path.join(HOME, ".config/ClipLast/config.json"), "w").write('{ "CommandName": "cl", "HistoryLimit": 55 }')
    open(PROFILE, "w").write("# >>> ClipLast >>>\nImport-Module ClipLast\n# <<< ClipLast <<<\n" + USER_PROFILE)
    start(f"irm {BASE}/install.ps1 | iex")
    check("coming from ClipLast: the questions are asked, with cot filled in", wait_for("Enter to accept") and "? Command name  cot  " in tail(2), tail(4))
    key("Enter"); wait_for("No shortcuts"); key("Enter"); wait_for("No variable"); key("Enter"); wait_prompt()
    check("coming from ClipLast: it is replaced", "ClipLast (the earlier name) was removed" in screen() and "is installed." in tail(10), tail(14))
    check("coming from ClipLast: profile holds the ClipOut block and the user's lines only", profile() == "# >>> ClipOut >>>\nImport-Module ClipOut\n# <<< ClipOut <<<\n" + USER_PROFILE, profile())
    check("coming from ClipLast: old module and settings are gone",
          not os.path.exists(os.path.join(HOME, ".local/share/powershell/Modules/ClipLast")) and not os.path.exists(os.path.join(HOME, ".config/ClipLast")))
    new_window()
    check("coming from ClipLast: a new window starts without errors", "ClipLast" not in screen() and "rror" not in screen(), screen()[-600:])
    run("/bin/echo moved")
    check("coming from ClipLast: cot works", copy() == "moved", tail())
    check("coming from ClipLast: Alt+C works", press("M-c") == "moved", tail())
    run("$ClipOut.HistoryLimit")
    check("coming from ClipLast: the history limit came along", tail(2).split("\n")[0].strip() == "55", tail(3))

    # 9. installed the way the PowerShell Gallery does it: files and one profile line, no questions
    run(f"irm {BASE}/uninstall.ps1 | iex")
    import shutil
    shutil.copytree(os.path.join(ROOT, "src", "ClipOut"), os.path.join(HOME, ".local/share/powershell/Modules/ClipOut"))
    open(PROFILE, "w").write("Import-Module ClipOut\n" + USER_PROFILE)
    new_window()
    check("Gallery-style install: the first window says how to use it and where the settings are",
          "ClipOut is on: run a command, then type cot (or press Alt+C). To choose the name and the shortcuts: cot config" in screen().replace("\n", " "), screen()[-500:])
    run("/bin/echo gallery")
    check("Gallery-style install: cot and Alt+C work with the defaults", copy() == "gallery" and press("M-c") == "gallery", tail())
    start("cot config")
    check("cot config asks the same questions", wait_for("Enter to accept") and "? Command name  cot  Enter to accept" in tail(2), tail(4))
    key("BSpace"); key("BSpace"); key("BSpace"); type_text("cpo"); key("Enter")
    wait_for("No shortcuts"); key("Down"); key("Enter"); wait_for("press the keys")
    key("M-k"); time.sleep(0.4); key("M-l")
    wait_for("No variable"); key("Enter")
    wait_prompt()
    out = tail(10)
    check("cot config: the answers are ticked off", "\u2714 Command name  cpo" in out and "\u2714 Copy the last output  Alt+K" in out and "\u2714 Copy everything  Alt+L" in out, out)
    run("/bin/echo configured")
    check("cot config: new name and keys work at once, and config itself is never 'the last command'", copy("cpo") == "configured" and press("M-k") == "configured", tail())
    new_window()
    check("the hint is shown once only", "ClipOut is on" not in screen(), screen()[-300:])
    run("/bin/echo later")
    check("cot config: remembered in a new window", copy("cpo") == "later" and press("M-K") == "later", tail())
finally:
    server.terminate()
    tmux("kill-session", "-t", SESSION)
    tmux("kill-session", "-t", SESSION + "-keep")
    shutil.rmtree(HOME, ignore_errors=True)

failed = [n for n, ok in results if not ok]
print(f"\n{len(results) - len(failed)}/{len(results)} passed")
sys.exit(1 if failed else 0)
