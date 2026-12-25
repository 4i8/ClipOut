# ClipOut

**Copy the output of the command you just ran. No re-running, no piping, no mouse.**

<p align="center">
  <img src="docs/demo.gif" alt="ClipOut demo" width="800">
</p>

```text
PS> node -v
v24.14.0
PS> cot
Copied!
```

`Ctrl+V` now pastes `v24.14.0`. Or skip the typing: **`Alt+C`** copies the last output and **`Alt+O`** copies everything.

ClipOut is a PowerShell 7 module. It runs your shell inside a recorded terminal and gives you one command, `Copy-LastOutput`, that puts the output of the previous command on the clipboard. `cot` is its default alias; you can pick another. The command is not executed a second time, and you do not have to wrap it, pipe it or plan ahead.

> **Status:** version 0.5.3. Every feature is covered by automated tests that run on Linux with PowerShell 7.4, 7.6 and 7.7. On Windows it has little mileage so far: one user has confirmed basic use, including the keyboard shortcuts and the installer's questions. Please run the bundled self-test on Windows (see [Testing](#testing)) and report what you see. If the recorder misbehaves, [switch engines](#engines) with one command.

ClipOut was called **ClipLast** up to version 0.3.1. Installing ClipOut with the installer script replaces it and keeps your settings; see [Coming from ClipLast](#coming-from-cliplast).

## Contents

- [Features](#features)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Usage](#usage)
- [Command reference](#command-reference)
- [Configuration](#configuration)
- [How it works](#how-it-works)
- [Known limitations](#known-limitations)
- [Troubleshooting](#troubleshooting)
- [Updating](#updating)
- [Uninstalling](#uninstalling)
- [Testing](#testing)
- [Contributing](#contributing)
- [License](#license)

## Features

- **Copies what you saw.** Tables, lists, errors, warnings, `Write-Host` text and the output of native programs are copied as displayed, without colour codes.
- **No rules per program.** Your shell runs inside a recorded terminal, so `git`, `npm`, `vim`, `ssh`, `claude` and everything else talk to a real terminal: colours, progress bars, prompts and full-screen tools behave as usual.
- **Never runs anything twice.** The text comes from the recording, not from a second execution.
- **Two keys.** `Alt+C` copies the last output, `Alt+O` copies everything. Change them or switch them off; a key you already use is never taken.
- **`$__`** holds the last output as text, for `$__ | Select-String error` without copying and pasting.
- **`cot all`** copies everything captured in the session, in order, with each command line as a heading.
- **A proper cmdlet name with an alias you choose.** The command is `Copy-LastOutput`; `cot` is only the default alias. Prefer `copyout` or `c`? One command, remembered across sessions.
- **Leaves the session alone.** Exit codes, `$?`, pipelines, aliases, functions and scripts behave as before.
- **One-line install, update and uninstall** that edit only a marked block in your profile.
- **No dependencies** beyond PowerShell and the PSReadLine module that ships with it.

## Requirements

| | |
|---|---|
| PowerShell | 7.4 or newer (`pwsh`). Windows PowerShell 5.1 is not supported. |
| PSReadLine | Any version bundled with PowerShell 7.4+ (2.3.6 and 2.4.5 are tested). |
| Host | The normal console host: Windows Terminal, conhost, the VS Code terminal, Linux/macOS terminals. Not the ISE. |
| Windows | Windows 10 version 1809 or newer for the terminal recorder (older builds fall back to the transcript engine). |
| Linux, macOS | The `script` utility for the terminal recorder (part of util-linux / the base system). |
| OS | Windows 10/11 is the primary target. Linux and macOS are supported as well. |

Tested combinations:

| PowerShell | PSReadLine | Linux | Windows |
|---|---|---|---|
| 7.4.22 | 2.3.6 | full automated suite | not yet run |
| 7.6.11 | 2.4.5 | full automated suite | not yet run |
| 7.7.1 | 2.4.5 | full automated suite | 0.3.1: basic use of both engines confirmed by a user. 0.5 shortcuts and questions: basic use confirmed by a user |

## Installation

### From the PowerShell Gallery (recommended)

```powershell
Install-PSResource ClipOut -Repository PSGallery     # or: Install-Module ClipOut
```

Then add this as the **first line** of your profile (`notepad $PROFILE`) and open a new window:

```powershell
Import-Module ClipOut
```

A Gallery install asks nothing: the command is `cot`, the shortcuts are `Alt+C` and `Alt+O`, and the last output is in `$__`. To choose your own, run **`cot config`** in the new window.

It has to come first because the shell is re-hosted inside the terminal recorder at that line (see [How it works](#how-it-works)); anything above it would run twice. `using` statements and `#requires` may stay above it. Naming the repository avoids a harmless `Not Found` message from other registered repositories that are searched first.

### With the installer script

The installer does the same and also edits your profile for you. Download it, read it, then run it:

```powershell
Invoke-WebRequest https://raw.githubusercontent.com/4i8/ClipOut/main/install.ps1 -OutFile install.ps1
notepad .\install.ps1      # read what it does first
.\install.ps1
```

It:

1. checks the PowerShell version and PSReadLine,
2. downloads the module files to a temporary folder and verifies them,
3. copies them to your user module folder (`Documents\PowerShell\Modules\ClipOut` on Windows),
4. puts one marked block at the top of your profile (an existing ClipOut entry is moved there),
5. builds the recorder's helper and activates ClipOut in the current window,
6. on a first install, asks three questions. Enter accepts what is shown:

```text
  ? Command name  cot  Enter to accept, or edit it
  ? Keyboard shortcuts  arrows to move, Enter to choose
  > Use Alt+C and Alt+O  last output / everything
    Choose my own keys
    No shortcuts  only the command
  ? Last output as a variable  arrows to move, Enter to choose
  > Use $__  $__ | Select-String error
    Another name
    No variable  only the clipboard
```

The name is filled in and can be edited. "Choose my own keys" asks you to press the key for each of the two actions; "No shortcuts" asks nothing more. Updates ask nothing. When there is no terminal to ask in (a script, CI), the defaults or the options below are used.

Your profile is backed up to `<profile>.clipout-backup` before it is changed. Nothing else in it is modified. New windows run inside the terminal recorder; the window that ran the installer keeps working with the transcript engine until you close it.

| Option | Meaning |
|---|---|
| `-CommandName <name>` | Name of the clipboard alias (default `cot`); that question is skipped. Also `$env:CLIPOUT_COMMAND`. |
| `-Shortcuts <value>` | `Default`, `None`, or two keys such as `'Ctrl+g,Alt+g'` (last output first); that question is skipped. Also `$env:CLIPOUT_SHORTCUTS`. |
| `-Variable <value>` | Name of the last-output variable without the `$`, `Default` (`$__`) or `None`; that question is skipped. Also `$env:CLIPOUT_VARIABLE`. |
| `-Yes` | Ask nothing. |
| `-Configure` | Ask the questions again on an existing installation. |
| `-NoProfile` | Install the module but do not edit the profile. |
| `-Branch <name>` | Install from another branch or tag. Also `$env:CLIPOUT_BRANCH`. |
| `-Repository <owner/name>` | Install from a fork. Also `$env:CLIPOUT_REPOSITORY`. |
| `-Source <folder>` | Install from a local clone instead of downloading. |
| `-ModuleRoot <folder>`, `-ProfilePath <file>` | Non-default locations. |

If you have already read the script and trust this repository, the same thing in one line is `irm https://raw.githubusercontent.com/4i8/ClipOut/main/install.ps1 | iex`. Piping a remote script into your shell runs whatever the URL serves at that moment, so do not make it a habit.

### From a clone

```powershell
git clone https://github.com/4i8/ClipOut.git
cd ClipOut
./install.ps1
```

### Coming from ClipLast

ClipLast is the same project under its earlier name. The installer script removes it for you: the ClipLast entry in your profile, its module folder and its recordings go, and your history limit, engine and a command name you chose yourself carry over. The old default name `cl` is not carried over; the default is now `cot` (see [Choose the command name](#choose-the-command-name) if you want `cl` back).

By hand, for a Gallery install: `Uninstall-PSResource ClipLast`, replace `Import-Module ClipLast` in your profile with `Import-Module ClipOut`, then `Install-PSResource ClipOut -Repository PSGallery`.

## Quick start

```text
PS> git status
On branch main
nothing to commit, working tree clean
PS> cot
Copied!
```

```text
PS> Get-Location

Path
----
C:\Users\you

PS> cot
Copied!
```

The clipboard holds the table exactly as shown, without the surrounding blank lines.

## Usage

### Copy the last output

```powershell
cot
```

`cot` can be repeated: it never becomes "the last command" itself, so a second `cot` copies the same text again.

When there is nothing to copy (no command yet, or the last command printed nothing) it prints `Nothing to copy!` in yellow and leaves the clipboard untouched.

### Copy everything

```powershell
node -v
git status
Get-Location

cot all
```

The clipboard then contains:

```text
PS> node -v
v24.14.0

PS> git status
On branch main
nothing to commit, working tree clean

PS> Get-Location
Path
----
C:\Users\you
```

What `all` means, precisely:

- It covers the commands run **in the current PowerShell window since it was opened** (or since the last `Clear-ClipboardOutputHistory`), **limited to the most recent 100 commands**. Nothing is stored between sessions.
- Commands appear oldest first. Each starts with its command line behind a neutral `PS> ` (continuation lines behind `>> `), whatever your real prompt looks like. Commands that printed nothing appear as their command line only.
- The clipboard command's own lines (`cot`, `cot all`) and their `Copied!` messages are never included.
- Output is never cut off quietly. If older commands have left the history, `cot all` says so:

  ```text
  Copied!
    (100 commands, 2314 lines)
    (12 older commands not included: history keeps the last 100. Raise $ClipOut.HistoryLimit to keep more.)
  ```

Outputs only, without command lines and without silent commands:

```powershell
cot all -NoCommand
```

Start over:

```powershell
Clear-ClipboardOutputHistory
```

### Keyboard shortcuts

| Key | Does |
|---|---|
| `Alt+C` | Copies the output of the last command (the same as `cot`). |
| `Alt+O` | Copies everything (the same as `cot all`). |

Press them at the prompt. Nothing is typed and nothing lands in your history; a line you are in the middle of writing stays where it is.

```powershell
Set-ClipOutKey -Last Ctrl+g -All Alt+g     # other keys
Set-ClipOutKey -Disable                    # no shortcuts
Set-ClipOutKey -Default                    # Alt+C and Alt+O again
Get-ClipOutKey                             # what is bound in this session, and why not if it is not
```

A shortcut needs `Ctrl` or `Alt` with a letter or a digit, or a function key. Letter case does not matter: `Alt+c` and `Alt+C` are the same shortcut, so it also works with Caps Lock on. ClipOut **never takes a key that already does something** in your session: it leaves that key alone and `Get-ClipOutKey` tells you. This matters in PSReadLine's Emacs mode (the default on Linux and macOS), where `Alt+C` already capitalises a word; there only `Alt+O` is bound until you pick another key. In Windows mode both defaults are free. A `Set-PSReadLineKeyHandler` of your own for the same key, placed after the ClipOut block in your profile, wins.

### The last output as a variable

`$__` holds what the last command displayed, as lines of text: the same text `cot` copies.

```powershell
npm run build
$__ | Select-String error      # search it
$__ > build.log                # save it
$__.Count                      # how many lines
```

- It is **text, not objects**. After `Get-Process`, `$__` is the lines of the table you saw, not processes. For a native program such as `git` or `npm` there never were objects, and this is the output you could not get at before.
- Several lines come as an array of strings, one line as a string, nothing as `$null`. In a string, `"$__"` joins the lines with spaces, as PowerShell does for any array; use `$__ -join "`n"` for the text as one piece.
- It is worked out when you read it, so it costs nothing while you do not use it. Assigning to it has no effect.
- `cot` and the shortcuts do not change it; a command line that uses `$__` is a command like any other, so afterwards `$__` holds what that line displayed.

```powershell
Set-ClipOutVariable -Name out      # $out instead of $__
Set-ClipOutVariable -Disable       # no variable
Set-ClipOutVariable -Default       # $__ again
Get-ClipOutVariable                # the name, and whether it exists in this session
```

A name PowerShell uses itself (`$_`, `$PID`, `$Error`, ...) is refused. A variable of your own with that name is left alone unless you add `-Force`.

### Interactive programs

Nothing special is needed. Editors, REPLs, `ssh`, AI assistants and other interactive tools run on a real terminal. After a full-screen program exits, `cot` copies whatever it left on the normal screen (usually nothing).

## Command reference

`cot` below stands for whatever name you chose.

| Command | Description |
|---|---|
| `cot` | Copy the output of the last command. |
| `cot all` | Copy every command in the session history, with command lines. |
| `cot all -NoCommand` | The same, outputs only. |
| `cot -Raw` | Keep leading and trailing blank lines. |
| `cot -PassThru` | Also return the copied text (`$text = cot -PassThru`). |
| `Set-ClipboardOutputCommand -Name <name> [-Force]` | Rename the clipboard command, now and for future sessions. |
| `cot config` (`Invoke-ClipOutSetup`) | Ask for the command name, the keyboard shortcuts and the variable, as the installer does. |
| `Get-ClipboardOutputCommand` | Show the current name. |
| `Set-ClipOutKey -Last <key> -All <key>`, `-Disable`, `-Enable`, `-Default` | Change, switch off or reset the [keyboard shortcuts](#keyboard-shortcuts). |
| `Get-ClipOutKey` | Show the shortcuts and whether each is bound in this session. |
| `$__` | The last output as lines of text (see [The last output as a variable](#the-last-output-as-a-variable)). |
| `Set-ClipOutVariable -Name <name>`, `-Disable`, `-Enable`, `-Default` | Rename, switch off or reset that variable. |
| `Get-ClipOutVariable` | Show its name and whether it exists in this session. |
| `Clear-ClipboardOutputHistory` | Forget everything captured in this session. |
| `Set-ClEngine Auto\|Pty\|Transcript` | How output is recorded, for new windows (see [Engines](#engines)). |
| `live <command> [args]`, `Set-ClMode Auto\|Redirect\|Tty` | Transcript engine only (see [Engines](#engines)). |
| `Get-ClState` | Diagnostic snapshot: version, engine, command name, history size, file locations. |
| `Copy-LastOutput` | The function behind the alias; `Get-Help Copy-LastOutput` shows its help. |

Messages:

| Message | Meaning |
|---|---|
| `Copied!` (green) | The text is on the clipboard. |
| `Nothing to copy!` (yellow) | No output was captured; the clipboard was not changed. |
| `Could not write to the clipboard: ...` (red) | `Set-Clipboard` failed; the reason follows. |

## Configuration

### The quick way

```powershell
cot config
```

asks three questions and saves the answers: the command name (filled in; edit it or press Enter), the keyboard shortcuts (the defaults, keys of your own that you press, or none) and the variable for the last output (`$__`, another name, or none). Everything below does the same from the command line.

### Choose the command name

```powershell
Set-ClipboardOutputCommand -Name copyout
Set-ClipboardOutputCommand -Name c
Set-ClipboardOutputCommand -Name cot     # back to the default
```

The change applies immediately, the old name stops working, and new sessions use the new name. No reinstall is needed.

Rules:

- 1 to 32 characters: a letter first, then letters, digits, `-` or `_`.
- PowerShell keywords (`if`, `function`, ...) and ClipOut's own command names are refused.
- A name that already belongs to another alias, function, cmdlet or program on your `PATH` is refused with an explanation:

  ```text
  PS> Set-ClipboardOutputCommand -Name gci
  'gci' is already in use (alias for Get-ChildItem). Pick another name, or add -Force to take it over in your sessions.
  ```

  `-Force` takes the name anyway. If you later switch away, an alias that was taken over is restored.

The default `cot` is used without a conflict check at first start. Earlier versions used `cl`, which is also the name of the Microsoft C++ compiler (`cl.exe`); you can still have it with `Set-ClipboardOutputCommand -Name cl` (with `-Force` if the compiler is on your `PATH`, which hides it in your sessions).

### Settings file

`Set-ClipboardOutputCommand`, `Set-ClipOutKey`, `Set-ClipOutVariable` and `Set-ClEngine` write `config.json`:

| OS | Location |
|---|---|
| Windows | `%APPDATA%\ClipOut\config.json` |
| Linux, macOS | `~/.config/ClipOut/config.json` |

```json
{
  "CommandName": "cot",
  "HistoryLimit": 100,
  "Engine": "Auto",
  "Keys": { "Enabled": true, "Last": "Alt+c", "All": "Alt+o" },
  "Variable": { "Enabled": true, "Name": "__" }
}
```

`HistoryLimit` is the number of commands `all` keeps (default 100, minimum 1). `Engine` is set by `Set-ClEngine`, `Keys` by `Set-ClipOutKey` (letters in lower case; either case triggers the shortcut). Edit the file to change them permanently; invalid values fall back to the defaults.

### Session settings

`$ClipOut` holds the live settings. Put changes in your profile **after** the ClipOut block:

```powershell
$ClipOut.HistoryLimit = 500      # keep more for `cot all`
```

The remaining keys (`Mode`, `TtyCommands`, `TtyWhenBare`, `TtyPatterns`, `Utf8`) belong to the transcript engine and are described under [Engines](#engines).

Environment variables: `CLIPOUT_ENGINE` overrides the engine for one process tree; `CLIPOUT_CONFIG_DIR` and `CLIPOUT_DATA_DIR` relocate the settings and the recordings (used by the tests).

## How it works

A console program started at the prompt writes straight to the terminal; PowerShell never sees that text. The only place where everything a session displays passes through is the terminal connection itself, so that is where ClipOut records.

1. **The shell is re-hosted.** When your profile reaches the ClipOut block, the starting `pwsh` creates a pseudo-terminal, starts the real interactive `pwsh` inside it with the same command line, and from then on only relays keystrokes and screen output. It also appends the screen output to a log file. On Windows this is the ConPTY API, hosted by a small C# class that is compiled once and cached; on Linux and macOS it is the standard `script` utility.
2. **Command boundaries.** The inner shell wraps `PSConsoleHostReadLine` (called for every line you enter) and `prompt`. At both points it writes an invisible private escape sequence into the terminal stream. In the log, a command's output is exactly what lies between its two marks. Where a pseudo-terminal filters such sequences, log offsets taken at the same moments are used instead.
3. **Copy.** `cot` cuts that slice out of the log and replays it on a small virtual screen. That turns the raw terminal stream into the text you saw: colours disappear, a progress bar shows its final state, a long line that wrapped in the window becomes one line again, and whatever a full-screen program drew on the alternate screen is dropped.

<a id="engines"></a>
### Engines

| Engine | How it records | Use it when |
|---|---|---|
| `Pty` (terminal recorder) | As described above. | Default. |
| `Transcript` | A private `Start-Transcript`. Native programs are run with their output going through PowerShell so that it is recorded; programs that need a real terminal are recognised from lists and left alone. | The recorder cannot start, or it disturbs your terminal. |
| `Auto` | `Pty`, falling back to `Transcript` if the recorder cannot start. | Default setting. |

```powershell
Set-ClEngine Transcript     # new windows; persisted
Set-ClEngine Auto
```

If the recorder leaves you without a usable prompt, switch from any other shell (for example `cmd`):

```powershell
pwsh -NoProfile -Command "Import-Module ClipOut; Set-ClEngine Transcript"
```

**Transcript engine details.** Native programs lose their terminal: tools that colour only for a terminal print plain text, progress bars arrive line by line, and a prompt without a line break appears late. Interactive programs are detected from `$ClipOut.TtyCommands`, `$ClipOut.TtyWhenBare` and `$ClipOut.TtyPatterns`; add your own there, or prefix a command with `live`. `Set-ClMode Tty` leaves all native programs alone at the cost of incomplete native capture. On Windows this engine relies on two private PowerShell switches (`NativeCommandProcessor.s_supportScreenScrape`, `ConsoleVisibility.AlwaysCaptureApplicationIO`) and sets the console to UTF-8 (`$ClipOut = @{ Utf8 = $false }` before the block turns that off).

## Known limitations

**Terminal recorder**

- **Little Windows mileage.** The Linux/macOS path is tested end to end. The Windows host follows Microsoft's ConPTY sample and one user has confirmed basic use in Windows Terminal; keyboard handling, resizing and rendering in other terminals are unverified.
- Each window runs two `pwsh` processes, and start-up takes a little longer. On Windows a command starts about 40 ms after Enter and its prompt appears about 40 ms later: the time ClipOut waits for the pseudoconsole to deliver what was drawn.
- Lines of the profile above the ClipOut block run twice (once in the process that becomes the relay). The installer therefore puts the block first.
- Windows' pseudoconsole re-renders what programs draw. On older Windows builds it can drop terminal features it does not know, such as inline images or some escape sequences used by prompt themes.
- Resizing the window while a command is printing can make the pseudoconsole repaint, which may show up as repeated lines in the copy.
- Text is copied as displayed: table columns truncated with `...` are truncated in the clipboard too, and what you typed in answer to a program's prompt is part of the copy.
- Full-screen programs have no meaningful output to copy.

**Transcript engine**

- See [Engines](#engines) for its effect on native programs.
- A PowerShell error suppressed with `2>$null` can still appear in the copied text.
- Off Windows, a native program at the end of a pipeline (`... | sort`) or with only `2>` redirected is not captured.
- Running `Stop-Transcript` without a transcript of your own stops ClipOut's; it restarts on the next command.

**Both**

- Only interactive sessions are captured. `pwsh -Command` and `pwsh -File` are left alone.
- The recording is a plain-text file in `%LOCALAPPDATA%\ClipOut` (the temp folder off Windows). It contains everything the window displayed, including secrets you print. The recorder deletes its log when the window closes; leftovers are removed the next time a session starts.
- The variable is created through PowerShell internals (a module has no public way to place a computed variable in the global scope). If a future PowerShell changes them, the variable is not created, `Get-ClipOutVariable` says so, and everything else keeps working.
- The shortcuts work at the prompt only, not while a program is running. They are PSReadLine key handlers, so anything that resets PSReadLine's key bindings removes them until the next prompt, where ClipOut binds them again.

## Troubleshooting

**`... ClipOut.psm1 cannot be loaded. The file ... is not digitally signed.`**
The files were downloaded by a browser and carry the "from the internet" mark. The installer avoids this; for a manual copy run:

```powershell
Get-ChildItem (Split-Path (Get-Module ClipOut -ListAvailable)[0].Path) | Unblock-File
```

If your execution policy is `Restricted` or `AllSigned`, allow local scripts for your account: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

**`cot: The term 'cot' is not recognized`**
The module is not loaded. Check that the profile ran without errors and contains the ClipOut block (`Get-Content $PROFILE`), then `Import-Module ClipOut`. If you renamed the command, `Get-ClipboardOutputCommand` shows the current name.

**`Nothing to copy!` after a command that printed something**
Run `Get-ClState`. `Active` must be `True`. On the transcript engine the program may have written straight to the console: see its limitations above.

**`Alt+C` or `Alt+O` does nothing**
Run `Get-ClipOutKey`. The `Note` column says why a key is not bound: the shortcuts are switched off, or the key already does something else in your session (in Emacs mode `Alt+C` does). Pick another key with `Set-ClipOutKey -Last <key>`. Some terminals keep certain keys for themselves and never pass them on; choose a different key there too.

**The copied text contains my prompt**
ClipOut wraps the `prompt` function to find where output ends, and re-wraps it when a theme replaces it. If a theme swaps the prompt in the middle of a session, the first copy after that can include one prompt line.

**The terminal looks wrong, keys misbehave, or the window closes at start-up**
The terminal recorder does not get along with your terminal. Switch engines (see [Engines](#engines)) and please open an issue with the output of `Get-ClState`.

**A program hangs or shows nothing until it ends** (transcript engine)
It needs the real console. `Ctrl+C`, then `live <command>`, and add it to `$ClipOut.TtyCommands` in your profile. The terminal recorder does not have this problem.

**No colours from `git` or `npm`**
You are on the transcript engine (`(Get-ClState).Engine`). `Set-ClEngine Auto` and a new window bring the terminal recorder back.

**Wrong characters in native output** (transcript engine)
Native output is decoded with the console code page. For Python: `$env:PYTHONUTF8 = 1`.

**Reporting a problem**
Include the output of `Get-ClState`, `$PSVersionTable`, and of the self-test in [Testing](#testing).

## Updating

Run the install command again. The module files are replaced; your profile, command name and settings are kept. Gallery installs update with `Update-PSResource ClipOut`.

## Uninstalling

From the installed copy:

```powershell
& (Join-Path (Get-Module ClipOut -ListAvailable)[0].ModuleBase 'uninstall.ps1')
```

This removes the ClipOut block from your profile (and a bare `Import-Module ClipOut` line from a manual install), the module folder, the settings file and the session recordings. Everything else in the profile stays as it is; a backup is written first. Add `-KeepSettings` to keep `config.json`.

If you installed from the PowerShell Gallery: remove the `Import-Module ClipOut` line from your profile, then `Uninstall-PSResource ClipOut`.

Windows that are already open keep ClipOut until you close them.

## Testing

| Suite | Runs | What it covers |
|---|---|---|
| `tests/Unit.Tests.ps1` | any OS, headless | command-line analysis, text clean-up, command-name and key validation, settings, repository layout |
| `tests/Install.Tests.ps1` | any OS, headless | install, repeat install, update, name and shortcuts chosen at install, replacing ClipLast, uninstall, reinstall, profile preservation, download path, failure cases, all in a throw-away folder |
| `tests/e2e_tmux.py [pwsh] [pty\|transcript]` | Linux, needs `tmux` | types into a real interactive `pwsh` and checks the clipboard, for either engine: native and PowerShell commands, errors, pipelines, interactive prompts, colours, long lines, `all`, history limit, renaming, the keyboard shortcuts |
| `tests/e2e_install_tmux.py` | Linux, needs `tmux` | the whole life cycle through `irm ... \| iex` with a throw-away home folder, answering the installer's questions with real key presses |
| `tests/Test-ClipOut.ps1` | any OS, **inside your session** | the capture checks against your real console, plus Windows-only checks |

```powershell
pwsh -NoProfile -File tests/Unit.Tests.ps1
pwsh -NoProfile -File tests/Install.Tests.ps1
python3 tests/e2e_tmux.py pwsh pty
python3 tests/e2e_tmux.py pwsh transcript
python3 tests/e2e_install_tmux.py
```

**The self-test** is the one to run on Windows. From an interactive prompt with ClipOut loaded, as a plain command (no pipe, no assignment):

```powershell
.\tests\Test-ClipOut.ps1
```

It runs real commands once, compares what `cot` would copy, checks that programs see a real console, long lines, colours, UTF-8 and a real clipboard round-trip, and prints a pass/fail list with the engine in use. Please attach that list to bug reports.

## Contributing

Issues and pull requests are welcome.

- Describe the terminal (Windows Terminal, conhost, VS Code), the PowerShell version and your prompt theme in bug reports; most capture problems depend on them.
- Run the unit and installer suites before opening a pull request; add a test for the behaviour you change. The suites are plain PowerShell and Python, with no test framework to install.
- Keep the module dependency-free and compatible with PowerShell 7.4.
- New files under `src/ClipOut` must be added to the file list in `install.ps1`; a unit test fails otherwise.
- Changes to the Windows ConPTY host cannot be tested in CI's Linux jobs; say in the pull request how you tried them.

## License

Released under the [Apache License, Version 2.0](LICENSE). See [NOTICE](NOTICE) for the copyright notice.
