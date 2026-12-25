#!/usr/bin/env python3
"""End-to-end tests for ClipOut: drives a REAL interactive pwsh (PSReadLine and
all) inside tmux, types commands, types `cot`, and checks what reached the clipboard.

Linux/macOS only (needs tmux). Set-Clipboard is replaced by a function that writes
to a file, because a headless box has no clipboard.

    python3 tests/e2e_tmux.py [path-to-pwsh] [pty|transcript]

The second argument picks the engine (default: pty, the terminal recorder). A few
expectations differ between the two and are marked with `PTY`.
"""
import os, re, subprocess, sys, time, tempfile, textwrap

PWSH = sys.argv[1] if len(sys.argv) > 1 else "pwsh"
ENGINE = (sys.argv[2] if len(sys.argv) > 2 else "pty").lower()
PTY = ENGINE == "pty"
HERE = os.path.dirname(os.path.abspath(__file__))
MODULE = os.path.join(os.path.dirname(HERE), "src", "ClipOut", "ClipOut.psd1")
WORK = tempfile.mkdtemp(prefix="cltest-")
CLIP = os.path.join(WORK, "clip.txt")
SESSION = "cltest"

open(os.path.join(WORK, "profile.ps1"), "w").write(textwrap.dedent(f"""
    function prompt {{ "PS> " }}
    $env:CLIPOUT_CONFIG_DIR = '{WORK}/config'
    $env:CLIPOUT_SETTLE = "{os.environ.get("CLIPOUT_SETTLE", "")}"
    $env:CLIPOUT_ENGINE = '{"Pty" if PTY else "Transcript"}'
    function global:Set-Clipboard {{ param($Value) [IO.File]::WriteAllText('{CLIP}', ($Value -join "`n")) }}
    Set-Location '{WORK}'
    Import-Module '{MODULE}'
    # What real profiles do AFTER the ClipOut block (it sits at the top): import
    # PSReadLine again, which re-defines the global PSConsoleHostReadLine, and let a
    # theme replace the prompt function.
    Import-Module PSReadLine
    Set-PSReadLineOption -PredictionSource None
    function global:prompt {{ "PS> " }}
"""))
open(os.path.join(WORK, "mixed.ps1"), "w").write(
    "'from script'\n/bin/echo native-in-script\n[pscustomobject]@{A=1;B='two'}\n")


def tmux(*a):
    return subprocess.run(["tmux", *a], capture_output=True, text=True).stdout


def start():
    # a second session keeps the tmux server alive across the kill below; without it the
    # server can be shutting down just as the new session is created, and the session is lost
    tmux("new-session", "-d", "-s", SESSION + "-keep", "sleep 3600")
    tmux("kill-session", "-t", SESSION)
    tmux("new-session", "-d", "-s", SESSION, "-x", "120", "-y", "30",
         f"{PWSH} -NoLogo -NoProfile -NoExit -File {WORK}/profile.ps1")
    time.sleep(4)


def screen():
    return tmux("capture-pane", "-t", SESSION, "-p", "-S", "-3000")


def wait_prompt(timeout=20):
    """Wait until the last non-empty screen line is an empty prompt."""
    end = time.time() + timeout
    while time.time() < end:
        lines = [l for l in screen().split("\n") if l.strip()]
        if lines and lines[-1].rstrip().endswith("PS>"):
            return
        time.sleep(0.15)
    raise RuntimeError("prompt did not come back:\n" + screen()[-600:])


def run(line, wait=True):
    for part in line.split("\n"):
        tmux("send-keys", "-t", SESSION, "-l", "--", part)
        tmux("send-keys", "-t", SESSION, "Enter")
        time.sleep(0.25)
    if wait:
        time.sleep(0.2)
        wait_prompt()


def clip():
    try:
        return open(CLIP, encoding="utf-8").read().replace("\r\n", "\n")
    except FileNotFoundError:
        return None


def cl(command="cot"):
    """Type the clipboard command; return (clipboard-or-None, message it printed)."""
    if os.path.exists(CLIP):
        os.remove(CLIP)
    run(command)
    lines = [l for l in screen().split("\n") if l.strip()]
    msg = next((l.strip() for l in reversed(lines[-5:]) if "Copied!" in l or "Nothing to copy!" in l),
               lines[-2].strip() if len(lines) >= 2 else "")
    return clip(), msg


def tail(n=6):
    return "\n".join([l for l in screen().split("\n") if l.strip()][-n:])


results = []


def check(name, ok, detail=""):
    results.append((name, ok))
    print(("PASS  " if ok else "FAIL  ") + name)
    if not ok and detail:
        print(textwrap.indent(detail, "        "))


def case(name, commands, expect, message="Copied!"):
    """expect: exact string, compiled regex, or callable(text) -> bool."""
    for c in commands:
        run(c)
    got, msg = cl()
    if isinstance(expect, str):
        ok = got == expect
    elif hasattr(expect, "search"):
        ok = got is not None and expect.search(got) is not None
    elif expect is None:
        ok = got is None
    else:
        ok = got is not None and expect(got)
    ok = ok and msg.startswith(message)
    check(name, ok, f"clipboard: {got!r}\nmessage:   {msg!r}")
    return got


start()

# --- nothing captured yet ----------------------------------------------------
got, msg = cl()
check("cl before any command -> Nothing to copy!", got is None and msg == "Nothing to copy!", f"{got!r} {msg!r}")

# --- native executables --------------------------------------------------------
case("native: single line (like `node -v`)", ["/bin/echo v24.14.0"], "v24.14.0")
case("native: 300 lines, far more than one screen", ["seq 1 300"],
     "\n".join(str(i) for i in range(1, 301)))
case("native: stdout + stderr, non-zero exit", ["bash -c 'echo out; echo err >&2; exit 3'"],
     lambda t: sorted(t.split("\n")) == ["err", "out"])
case("exit code survives the command AND cl", ['"LEC=$LASTEXITCODE"'], "LEC=3")
case("native: each stderr line appears once (transcript writes them twice)",
     ["bash -c 'echo e1 >&2; echo e1 >&2; echo e2 >&2'"], "e1\ne1\ne2")
case("native: genuinely repeated stdout lines are kept",
     ["bash -c 'echo X; echo X; echo X; echo X'"], "X\nX\nX\nX")
case("native: ANSI colours are stripped", [r"/bin/echo -e '\e[31mred\e[0m plain'"], "red plain")
case("native: carriage-return progress " + ("shows its final state" if PTY else "becomes separate lines (PowerShell splits on CR)"),
     [r"printf '10%%\r50%%\r100%%\n'; /bin/echo done"], "100%\ndone" if PTY else "10%\n50%\n100%\ndone")
case("native: non-ASCII text", ["/bin/echo 'héllo مرحبا 日本'"], "héllo مرحبا 日本")
case("native: blank lines inside output are kept", ["bash -c 'echo a; echo; echo b'"], "a\n\nb")

# --- PowerShell commands -------------------------------------------------------
case("PS: Get-Location (formatted table)", ["Get-Location"], f"Path\n----\n{WORK}")
case("PS: Get-ChildItem", ["Get-ChildItem"],
     lambda t: "Directory:" in t and "mixed.ps1" in t and "profile.ps1" in t and "UnixMode" in t)
case("PS: Get-Process table", ["Get-Process | Select-Object -First 5"],
     lambda t: "ProcessName" in t and len(t.split("\n")) >= 7)
case("PS: Format-List", ["[pscustomobject]@{Name='a';Value=42} | Format-List"], "Name  : a\nValue : 42")
case("PS: Write-Host / warning / verbose streams", ["Write-Host hi; Write-Warning careful; Write-Verbose v -Verbose"],
     "hi\nWARNING: careful\nVERBOSE: v")
case("PS: semicolon-separated statements", ["'one'; 'two'; 3"], "one\ntwo\n3")

# --- pipelines, aliases, functions, scripts ------------------------------------
case("pipeline: PS -> PS", ["1..5 | ForEach-Object { $_ * 2 }"], "2\n4\n6\n8\n10")
case("pipeline: native -> PS", ["bash -c 'echo b; echo a; echo c' | Sort-Object"], "a\nb\nc")
case("pipeline: PS -> native -> PS", ["'x','y' | cat | ForEach-Object { $_ }"], "x\ny")
case("capturing into a variable still works", ["$v = /bin/echo captured; \"v=$v\""], "v=captured")
case("alias to a native program", ["Set-Alias say /bin/echo", "say via-alias"], "via-alias")
case("function wrapping a native program", ["function gs { /bin/echo from-func; 'and-ps' }", "gs"], "from-func\nand-ps")
case("script file mixing PS objects and a native program", ["./mixed.ps1"],
     lambda t: t.startswith("from script\nnative-in-script\n") and re.search(r"A B\n- -\n1 two$", t))
case("multi-line command (continuation prompt)", ["1..3 |\n  ForEach-Object { \"n$_\" }"], "n1\nn2\nn3")
case("same command line twice in a row", ["/bin/echo again", "/bin/echo again"], "again")
case("stream merge 2>&1", ["bash -c 'echo o; echo e >&2' 2>&1 | ForEach-Object { \"<$_>\" }"],
     lambda t: sorted(t.split("\n")) == ["<e>", "<o>"])

# --- errors --------------------------------------------------------------------
case("error: non-terminating cmdlet error, once", ["Get-Item /nope"],
     "Get-Item: Cannot find path '/nope' because it does not exist.")
case("error: followed by normal output", ["Get-Item /nope; 'after'"],
     "Get-Item: Cannot find path '/nope' because it does not exist.\nafter")
case("error: Write-Error inside a function", ["function f { [CmdletBinding()]param() Write-Error 'in f' }", "f"],
     "f: in f")
case("error: throw", ["throw 'kaboom'"], "Exception: kaboom")
case("error: .NET exception", ["1/0"], "RuntimeException: Attempted to divide by zero.")
case("error: multi-line message", ['Write-Error "two`nlines"'], "Write-Error: two\nlines")
case("error: command not found", ["no-such-command-xyz"],
     lambda t: t.count("no-such-command-xyz") >= 1 and t.count("is not recognized") == 1)
case("error: native failure text", ["ls /definitely/not/here"],
     lambda t: t.count("No such file or directory") == 1)

# --- cl itself -----------------------------------------------------------------
run("/bin/echo keep-me")
a, _ = cl(); b, _ = cl(); c, _ = cl()
check("cl three times in a row copies the same output", a == b == c == "keep-me", f"{a!r} {b!r} {c!r}")
case("no output -> Nothing to copy!, clipboard untouched", ["$quiet = 1"], None, message="Nothing to copy!")
case("output is found again after an empty command", ["/bin/echo back"], "back")
got = case("cl -PassThru also copies", ["/bin/echo pt"], "pt")
run("$r = cot -PassThru")
run('"r=[$r]"')
got, _ = cl()
check("cl -PassThru returns the text; a line that only *contains* cl is a normal command", got == "r=[pt]", repr(got))

# --- prompts that draw with Write-Host (themes) -----------------------------------
run('function prompt { $q = $?; Write-Host "@me [$q] ~" -ForegroundColor Cyan; Write-Host "extra " -NoNewline; "PS> " }')
case("themed prompt: its text is not copied", ["/bin/echo themed"], "themed")
case("themed prompt: PowerShell output", ["Get-Location"], f"Path\n----\n{WORK}")
run("Get-Item /nope")
check("themed prompt still sees $? of the user's command", "@me [False] ~" in screen().rstrip().split("\n")[-2], screen()[-300:])
run("/bin/echo ok")
check("themed prompt sees $? = True after success", "@me [True] ~" in screen().rstrip().split("\n")[-2], screen()[-300:])
case("themed prompt: errors", ["Get-Item /nope"], "Get-Item: Cannot find path '/nope' because it does not exist.")
run('function prompt { "PS> " }')
run("/bin/echo plain-again")

# --- pasted / very fast input ----------------------------------------------------
run("/bin/echo fast1\n/bin/echo fast2\n/bin/echo fast3")
got, _ = cl()
check("three commands sent back-to-back -> last one", got == "fast3", repr(got))

# --- recovery ------------------------------------------------------------------
run("Stop-Transcript | Out-Null")     # kills our private transcript
run("/bin/echo lost")                 # not recorded; the hook notices on the next line
run("/bin/echo recovered")
got, _ = cl()
check("recovers after the user runs Stop-Transcript", got == "recovered", repr(got))

# --- `all` and history ----------------------------------------------------------
run("Clear-ClipboardOutputHistory")
got, msg = cl()
check("after Clear-ClipboardOutputHistory there is nothing to copy", got is None and msg == "Nothing to copy!", f"{got!r} {msg!r}")
got, msg = cl("cot all")
check("`cot all` on an empty history -> Nothing to copy!", got is None and msg == "Nothing to copy!", f"{got!r} {msg!r}")

run("/bin/echo one"); run("$q = 5"); run("Get-Location")
last, _ = cl()
ALL = f"PS> /bin/echo one\none\n\nPS> $q = 5\n\nPS> Get-Location\nPath\n----\n{WORK}"
got, msg = cl("cot all")
check("`cot all` copies every command in order, with boundaries", got == ALL and msg == "Copied!", f"{got!r} {msg!r}")
check("`cot all` reports how much it copied", "(3 commands, 9 lines)" in tail(), tail())
got2, _ = cl("cot all")
check("`cot all` twice is identical (clipboard commands are never part of history)", got2 == ALL, repr(got2))
got, _ = cl()
check("`cot` after `cot all` is still the last command only", got == last == f"Path\n----\n{WORK}", repr(got))
got, _ = cl("cot all -NoCommand")
check("`cot all -NoCommand` is outputs only", got == f"one\n\nPath\n----\n{WORK}", repr(got))
run("1..2 |\n  ForEach-Object { \"m$_\" }")
got, _ = cl("cot all")
check("`cot all` shows multi-line commands with >> continuation",
      got is not None and got.endswith("PS> 1..2 |\n>>   ForEach-Object { \"m$_\" }\nm1\nm2"), repr(got))
run("cot bogus", wait=True)
check("unknown argument is rejected, not silently treated as `last`", "bogus" in tail(8) and "Copied!" not in tail(3), tail(8))

run("Clear-ClipboardOutputHistory")
run("$ClipOut.HistoryLimit = 2")
run("/bin/echo a"); run("/bin/echo b"); run("/bin/echo c")
got, msg = cl("cot all")
check("history limit: only the newest N commands are kept",
      got == "PS> /bin/echo b\nb\n\nPS> /bin/echo c\nc", repr(got))
check("history limit: the drop is announced, never silent",
      "2 older commands not included" in tail() and "last 2" in tail(), tail())
run("$ClipOut.HistoryLimit = 100")
run("Clear-ClipboardOutputHistory")

# --- choosing the command name ----------------------------------------------------
run("Set-ClipboardOutputCommand -Name 9bad")
check("rename: invalid name is refused", "cannot be used as a command name" in tail(8), tail(8))
run("Set-ClipboardOutputCommand -Name if")
check("rename: keyword is refused", "is a PowerShell keyword" in tail(8), tail(8))
run("Set-ClipboardOutputCommand -Name gci")
check("rename: existing alias is a conflict", "already in use (alias for Get-ChildItem)" in tail(8).replace("\n", " ").replace("  ", " "), tail(8))
run("Set-ClipboardOutputCommand -Name ls")
check("rename: existing program is a conflict", "already in use" in tail(8) and "program" in tail(8), tail(8))
run("Get-ClipboardOutputCommand")
check("rename: failed attempts change nothing", tail(2).split("\n")[0].strip() == "cot", tail(3))

run("Set-ClipboardOutputCommand -Name copyout")
check("rename: confirmation", "Clipboard command: cot -> copyout" in tail(3), tail(3))
run("/bin/echo renamed")
got, msg = cl("copyout")
check("rename: new name works immediately", got == "renamed" and msg == "Copied!", f"{got!r} {msg!r}")
got, msg = cl("copyout all")
check("rename: `copyout all` works", got is not None and got.endswith("PS> /bin/echo renamed\nrenamed"), repr(got))
run("cot")
check("rename: old name is gone", "is not recognized" in tail(8), tail(8))

run("exit", wait=False); time.sleep(1); start()
run("Get-ClipboardOutputCommand")
check("rename: persists into a new session", tail(2).split("\n")[0].strip() == "copyout", tail(3))
run("/bin/echo persisted")
got, msg = cl("copyout")
check("rename: new session copies with the chosen name", got == "persisted", repr(got))
run("Set-ClipboardOutputCommand cot")
run("/bin/echo back-to-cl")
got, _ = cl()
check("rename: switching back to cl", got == "back-to-cl", repr(got))

# --- known limitation, asserted so it stays documented ----------------------------
run("'x','y' | cat")
got, msg = cl()
if PTY:
    check("a native program that ends a pipeline is captured", got == "x\ny", f"{got!r} {msg!r}")
else:
    check("LIMITATION (transcript engine, non-Windows): a native program that ends a pipeline writes straight to the terminal",
          got is None and "Nothing to copy!" in "\n".join(screen().rstrip().split("\n")[-4:]), f"{got!r} {msg!r}")
run("bash -c 'echo visible; echo hidden >&2' 2>$null")
got, msg = cl()
if PTY:
    check("native with only `2>` redirected: what was displayed is captured", got == "visible", f"{got!r} {msg!r}")
else:
    check("LIMITATION (transcript engine): native stdout with only `2>` redirected bypasses PowerShell",
          got is not None and "visible" not in got, f"{got!r} {msg!r}")

# --- things only a real terminal gives (terminal recorder) -------------------------
run("(Get-ClState).Engine")
check("engine in use: " + ENGINE, tail(2).split("\n")[0].strip().lower() == ENGINE, tail(3))
case("native programs " + ("see a real terminal" if PTY else "see redirected output"),
     ['python3 -c "import sys; print(sys.stdout.isatty(), sys.stdin.isatty())"'], "True True" if PTY else "False True")
if PTY:
    run("(Get-ClState).Markers")
    check("boundary marks reach the recording", tail(2).split("\n")[0].strip() == "True", tail(3))
    case("colour from a tool that only colours for a terminal is shown, and stripped from the copy",
         ["ls --color=auto -d /tmp"], "/tmp")
    case("a line longer than the window is copied as one line", ['python3 -c "print(\'x\' * 300)"'], "x" * 300)
    case("a long line with spaces keeps them", ['python3 -c "print(\'ab \' * 60)"'], ("ab " * 60).rstrip())
    # a prompt without a line break is visible while the program waits, and the answer can be typed
    tmux("send-keys", "-t", SESSION, "-l", "--", "bash -c 'printf \"name: \"; read x; echo got $x'")
    tmux("send-keys", "-t", SESSION, "Enter"); time.sleep(1.2)
    visible = "name:" in screen().rstrip().split("\n")[-1]
    tmux("send-keys", "-t", SESSION, "-l", "--", "bob"); tmux("send-keys", "-t", SESSION, "Enter"); time.sleep(0.6); wait_prompt()
    got, _ = cl()
    check("an interactive prompt without a newline appears immediately", visible, screen()[-200:])
    check("...and the exchange is copied as it appeared", got == "name: bob\ngot bob", repr(got))
    case("a full-screen program leaves no residue in the copy",
         ["bash -c 'printf \"before\\n\"; tput smcup; printf \"FULL SCREEN UI\"; sleep 0.3; tput rmcup; printf \"after\\n\"'"], "before\nafter")
    case("progress drawn by moving the cursor up shows its final state",
         [r"""bash -c 'printf "a 10%%\nb 10%%\n"; sleep 0.1; printf "\033[2A\033[Ka 100%%\n\033[Kb 100%%\n"'"""], "a 100%\nb 100%")
    case("Clear-Host inside a command: only what follows is copied", ["'gone'; Clear-Host; 'kept'"], "kept")
    run("/bin/echo before-nested")
    run(f"{PWSH} -NoProfile -NoLogo -Command \"'from a nested pwsh'\"")
    got, _ = cl()
    check("a nested non-interactive pwsh is just another program", got == "from a nested pwsh", repr(got))
    case("output taller than the window (300 lines) with colours", ["1..300 | ForEach-Object { \"$($PSStyle.Foreground.Green)row $_$($PSStyle.Reset)\" }"],
         "\n".join(f"row {i}" for i in range(1, 301)))

# --- the last output as a variable ---------------------------------------------------------------
run("/bin/sh -c 'echo alpha; echo beta error; echo gamma'")
run("$__ | Select-String error | ForEach-Object { 'found ' + $_.Line }")
got, _ = cl()
check("$__ holds the last output as lines, usable in a pipeline", got == "found beta error", repr(got))
run("/bin/sh -c 'echo one; echo two; echo three'")
run("'' + $__.Count + ' ' + $__[2]")
got, _ = cl()
check("$__ is an array of lines for several lines", got == "3 three", repr(got))
run("/bin/echo solo")
run("$__.GetType().Name + ':' + $__")
got, _ = cl()
check("$__ is a plain string for one line", got == "String:solo", repr(got))
run("Get-Date | Out-Null")
run("'[' + $__ + ']' + ($null -eq $__)")
got, _ = cl()
check("$__ is $null after a command that printed nothing", got == "[]True", repr(got))
run("/bin/echo keep")
run("$__ = 'mine'; $__")
got, _ = cl()
check("assigning to $__ does not stick", got == "keep", repr(got))
run("/bin/echo same")
cl(); cl()
run("'still ' + $__")
got, _ = cl()
check("the clipboard command does not change $__", got == "still same", repr(got))
run("Set-ClipOutVariable -Name lastout | Out-Null")
run("/bin/echo renamed")
run("'<' + $lastout + '> <' + $__ + '>'")
got, _ = cl()
check("the variable can be renamed; the old name is released", got == "<renamed> <>", repr(got))
run("$global:mine = 7")
run("try { Set-ClipOutVariable -Name mine } catch { $_.Exception.Message }")
got, _ = cl()
check("a variable of the user's is not taken", got is not None and "$mine already exists in this session" in got, repr(got))
run("'' + $mine + ' ' + (Get-ClipOutVariable).Variable")
got, _ = cl()
check("...and stays as it was, as does the setting", got == "7 $lastout", repr(got))
run("try { Set-ClipOutVariable -Name PID } catch { $_.Exception.Message }")
got, _ = cl()
check("a name PowerShell uses is refused", got == "$PID belongs to PowerShell.", repr(got))
run("Set-ClipOutVariable -Disable | Out-Null")
run("/bin/echo off")
run("'<' + $lastout + '>' + (Get-ClipOutVariable).Note")
got, _ = cl()
check("the variable can be switched off", got == "<>the variable is switched off", repr(got))
run("Set-ClipOutVariable -Default | Out-Null")
run("/bin/echo back")
run("'<' + $__ + '>'")
got, _ = cl()
check("-Default brings $__ back", got == "<back>", repr(got))
run("Remove-Item variable:mine; Clear-ClipboardOutputHistory")

# --- modules loaded later -------------------------------------------------------------------
run("Update-FormatData; Import-Module Microsoft.PowerShell.PSResourceGet -Force; 'formats ' + [bool](Get-Command Publish-PSResource)")
got, _ = cl()
check("a module with format files of its own still loads after ClipOut (PowerShell re-reads every format file)", got == "formats True", repr(got))

# --- keyboard shortcuts ---------------------------------------------------------------
def press(key, settle=0.8):
    """Press a key chord at the prompt; return (clipboard-or-None, screen tail)."""
    if os.path.exists(CLIP):
        os.remove(CLIP)
    tmux("send-keys", "-t", SESSION, key)
    time.sleep(settle)
    return clip(), tail(6)

run("(Get-ClipOutKey | ForEach-Object { \"$($_.Key)=$($_.Active)\" }) -join ','")
check("shortcuts: in Emacs mode Alt+c already does something, so only Alt+o is taken", tail(2).split("\n")[0].strip() == "Alt+c=False,Alt+o=True", tail(3))
run("Set-PSReadLineOption -EditMode Windows")      # the Windows key map; this wipes custom bindings
run("(Get-ClipOutKey | ForEach-Object { \"$($_.Key)=$($_.Active)\" }) -join ','")
check("shortcuts: in Windows mode both are bound, and they survive the reset of the key map", tail(2).split("\n")[0].strip() == "Alt+c=True,Alt+o=True", tail(3))
run("Clear-ClipboardOutputHistory")
run("/bin/echo key-one")
got, scr = press("M-c")
check("Alt+C copies the last output straight from the prompt", got == "key-one" and "Copied!" in scr, f"{got!r}\n{scr}")
got, scr = press("M-c")
check("Alt+C again copies the same output", got == "key-one", f"{got!r}\n{scr}")
got, scr = press("M-C")
check("the upper-case letter (Caps Lock, Shift) works as well", got == "key-one", f"{got!r}\n{scr}")
got, scr = press("M-O")
check("...for the copy-everything key too", got is not None and got.endswith("key-one"), f"{got!r}\n{scr}")
run("/bin/echo key-two")
tmux("send-keys", "-t", SESSION, "-l", "--", "/bin/echo hal")       # a half-typed line
time.sleep(0.3)
got, scr = press("M-c")
check("Alt+C with a half-typed line copies, and keeps the line", got == "key-two" and scr.rstrip().endswith("/bin/echo hal"), f"{got!r}\n{scr}")
run("f")                                                              # finish the line: /bin/echo half
got, _ = cl()
check("...the finished line then runs normally and is captured", got == "half", repr(got))
got, scr = press("M-o")
check("Alt+O copies everything", got == "PS> /bin/echo key-one\nkey-one\n\nPS> /bin/echo key-two\nkey-two\n\nPS> /bin/echo half\nhalf", f"{got!r}\n{scr}")
got, _ = cl("cot all")
check("the shortcuts never become part of the history", got is not None and "Copied" not in got and got.count("PS> ") == 3, repr(got))
run("Set-ClipOutKey -Last Ctrl+g -All Alt+g | Out-Null")
run("/bin/echo remapped")
got, scr = press("C-g")
got_old, _ = press("M-c")
tmux("send-keys", "-t", SESSION, "Escape")          # an unbound key types a control character: clear the line
check("shortcuts can be changed; the old key is released", got == "remapped" and got_old is None, f"{got!r} {got_old!r}\n{scr}")
run("Set-ClipOutKey -Disable | Out-Null")
got, scr = press("C-g")
tmux("send-keys", "-t", SESSION, "Escape")
check("shortcuts can be switched off", got is None, f"{got!r}\n{scr}")
run("Set-PSReadLineKeyHandler -Chord Alt+c -Function AcceptLine")    # the user's own binding
run("Set-ClipOutKey -Default | Out-Null")
run("(Get-ClipOutKey | ForEach-Object { \"$($_.Key)=$($_.Active)\" }) -join ','")
check("a key the user already bound is never taken", tail(2).split("\n")[0].strip() == "Alt+c=False,Alt+o=True", tail(3))
run("Remove-PSReadLineKeyHandler -Chord Alt+c")
run("Set-ClipOutKey -Default | Out-Null")
run("Clear-ClipboardOutputHistory")

# --- terminal-mode decisions (what Windows would run attached to the console) -----
decide = {
    "vim notes.txt": True, "node": True, "node -v": False, "python": True, "python script.py": False,
    "git status": False, "git commit": True, "git add -p": True, "git log --oneline": False,
    "ssh host": True, "live npm install": True, "npm list": False, "npm init": True,
    "docker run -it ubuntu": True, "docker ps": False, "Get-Process": False, "ipconfig": False,
    "less file.txt": True, "git diff | less": True, "winget upgrade": True,
}
bad = []
for line, want in decide.items():
    run(f"(& (Get-Module ClipOut) {{ Get-ClLineInfo $args[0] }} '{line}').Tty")
    lines = [l for l in screen().split("\n") if l.strip()]
    if lines[-2].strip() != str(want):
        bad.append(f"{line!r}: wanted {want}, got {lines[-2].strip()}")
check("Auto mode picks console-attached execution for interactive programs only", not bad, "\n".join(bad))

run("exit", wait=False)
tmux("kill-session", "-t", SESSION + "-keep")
failed = [n for n, ok in results if not ok]
print(f"\n{len(results) - len(failed)}/{len(results)} passed  (engine: {ENGINE})")
sys.exit(1 if failed else 0)
