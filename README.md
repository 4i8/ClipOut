# ClipLast

**Copy the output of the command you just ran. No re-running, no piping, no mouse.**

```text
PS> node -v
v24.14.0
PS> cl
Copied!
```

`Ctrl+V` now pastes `v24.14.0`.

ClipLast is a PowerShell 7 module. It runs your shell inside a recorded terminal and, when you type `cl`, puts the output of the previous command on the clipboard. The command is not executed a second time, and you do not have to wrap it, pipe it or plan ahead.

> **Status:** version 0.3.1. Every feature is covered by automated tests that run on Linux with PowerShell 7.4, 7.6 and 7.7. The Windows half of the terminal recorder (the ConPTY host) compiles but **has not been run by the author**; please run the bundled self-test on Windows (see [Testing](#testing)) and report what you see. If the recorder misbehaves, [switch engines](#engines) with one command.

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
- **`cl all`** copies everything captured in the session, in order, with each command line as a heading.
- **Your own command name.** Prefer `copyout` or `c` to `cl`? One command, remembered across sessions.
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
| 7.7.1 | 2.4.5 | full automated suite | transcript engine: basic use confirmed by a user; terminal recorder: not yet run |

## Installation

In PowerShell 7:

```powershell
irm https://raw.githubusercontent.com/4i8/ClipLast/main/install.ps1 | iex
```

The installer:

1. checks the PowerShell version and PSReadLine,
2. downloads the module files to a temporary folder and verifies them,
3. copies them to your user module folder (`Documents\PowerShell\Modules\ClipLast` on Windows),
4. puts one marked block at the top of your profile (an existing ClipLast entry is moved there),
5. builds the recorder's helper and activates ClipLast in the current window.

New windows run inside the terminal recorder. The window that ran the installer keeps working with the transcript engine until you close it.

Your profile is backed up to `<profile>.cliplast-backup` before it is changed. Nothing else in it is modified.

To choose the command name during installation, or to use other options:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/4i8/ClipLast/main/install.ps1))) -CommandName copyout
```

| Option | Meaning |
|---|---|
| `-CommandName <name>` | Name of the clipboard command (default `cl`). Also `$env:CLIPLAST_COMMAND`. |
| `-NoProfile` | Install the module but do not edit the profile. |
| `-Branch <name>` | Install from another branch or tag. Also `$env:CLIPLAST_BRANCH`. |
| `-Repository <owner/name>` | Install from a fork. Also `$env:CLIPLAST_REPOSITORY`. |
| `-Source <folder>` | Install from a local clone instead of downloading. |
| `-ModuleRoot <folder>`, `-ProfilePath <file>` | Non-default locations. |

**From the PowerShell Gallery:**

```powershell
Install-PSResource ClipLast        # or: Install-Module ClipLast
```

The Gallery installs the module only. Add this as the **first line** of your profile (`notepad $PROFILE`), then open a new window:

```powershell
Import-Module ClipLast
```

It has to come first because the shell is re-hosted inside the terminal recorder at that line (see [How it works](#how-it-works)); anything above it would run twice. `using` statements and `#requires` may stay above it.

**From a clone:**

```powershell
git clone https://github.com/4i8/ClipLast.git
cd ClipLast
./install.ps1
```

## Quick start

```text
PS> git status
On branch main
nothing to commit, working tree clean
PS> cl
Copied!
```

```text
PS> Get-Location

Path
----
C:\Users\you

PS> cl
Copied!
```

The clipboard holds the table exactly as shown, without the surrounding blank lines.

## Usage

### Copy the last output

```powershell
cl
```

`cl` can be repeated: it never becomes "the last command" itself, so a second `cl` copies the same text again.

When there is nothing to copy (no command yet, or the last command printed nothing) it prints `Nothing to copy!` in yellow and leaves the clipboard untouched.

### Copy everything

```powershell
node -v
git status
Get-Location

cl all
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
- The clipboard command's own lines (`cl`, `cl all`) and their `Copied!` messages are never included.
- Output is never cut off quietly. If older commands have left the history, `cl all` says so:

  ```text
  Copied!
    (100 commands, 2314 lines)
    (12 older commands not included: history keeps the last 100. Raise $ClipLast.HistoryLimit to keep more.)
  ```

Outputs only, without command lines and without silent commands:

```powershell
cl all -NoCommand
```

Start over:

```powershell
Clear-ClipboardOutputHistory
```

### Interactive programs

Nothing special is needed. Editors, REPLs, `ssh`, AI assistants and other interactive tools run on a real terminal. After a full-screen program exits, `cl` copies whatever it left on the normal screen (usually nothing).

## Command reference

`cl` below stands for whatever name you chose.

| Command | Description |
|---|---|
| `cl` | Copy the output of the last command. |
| `cl all` | Copy every command in the session history, with command lines. |
| `cl all -NoCommand` | The same, outputs only. |
| `cl -Raw` | Keep leading and trailing blank lines. |
| `cl -PassThru` | Also return the copied text (`$text = cl -PassThru`). |
| `Set-ClipboardOutputCommand -Name <name> [-Force]` | Rename the clipboard command, now and for future sessions. |
| `Get-ClipboardOutputCommand` | Show the current name. |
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

### Choose the command name

```powershell
Set-ClipboardOutputCommand -Name copyout
Set-ClipboardOutputCommand -Name c
Set-ClipboardOutputCommand -Name cl      # back to the default
```

The change applies immediately, the old name stops working, and new sessions use the new name. No reinstall is needed.

Rules:

- 1 to 32 characters: a letter first, then letters, digits, `-` or `_`.
- PowerShell keywords (`if`, `function`, ...) and ClipLast's own command names are refused.
- A name that already belongs to another alias, function, cmdlet or program on your `PATH` is refused with an explanation:

  ```text
  PS> Set-ClipboardOutputCommand -Name gci
  'gci' is already in use (alias for Get-ChildItem). Pick another name, or add -Force to take it over in your sessions.
  ```

  `-Force` takes the name anyway. If you later switch away, an alias that was taken over is restored.

The default `cl` is used without a conflict check at first start. If you have the MSVC compiler `cl.exe` on your `PATH`, pick another name.

### Settings file

`Set-ClipboardOutputCommand` writes `config.json`:

| OS | Location |
|---|---|
| Windows | `%APPDATA%\ClipLast\config.json` |
| Linux, macOS | `~/.config/ClipLast/config.json` |

```json
{
  "CommandName": "cl",
  "HistoryLimit": 100,
  "Engine": "Auto"
}
```

`HistoryLimit` is the number of commands `all` keeps (default 100, minimum 1). `Engine` is set by `Set-ClEngine`. Edit the file to change them permanently; invalid values fall back to the defaults.

### Session settings

`$ClipLast` holds the live settings. Put changes in your profile **after** the ClipLast block:

```powershell
$ClipLast.HistoryLimit = 500      # keep more for `cl all`
```

The remaining keys (`Mode`, `TtyCommands`, `TtyWhenBare`, `TtyPatterns`, `Utf8`) belong to the transcript engine and are described under [Engines](#engines).

Environment variables: `CLIPLAST_ENGINE` overrides the engine for one process tree; `CLIPLAST_CONFIG_DIR` and `CLIPLAST_DATA_DIR` relocate the settings and the recordings (used by the tests).

## How it works

A console program started at the prompt writes straight to the terminal; PowerShell never sees that text. The only place where everything a session displays passes through is the terminal connection itself, so that is where ClipLast records.

1. **The shell is re-hosted.** When your profile reaches the ClipLast block, the starting `pwsh` creates a pseudo-terminal, starts the real interactive `pwsh` inside it with the same command line, and from then on only relays keystrokes and screen output. It also appends the screen output to a log file. On Windows this is the ConPTY API, hosted by a small C# class that is compiled once and cached; on Linux and macOS it is the standard `script` utility.
2. **Command boundaries.** The inner shell wraps `PSConsoleHostReadLine` (called for every line you enter) and `prompt`. At both points it writes an invisible private escape sequence into the terminal stream. In the log, a command's output is exactly what lies between its two marks. Where a pseudo-terminal filters such sequences, log offsets taken at the same moments are used instead.
3. **Copy.** `cl` cuts that slice out of the log and replays it on a small virtual screen. That turns the raw terminal stream into the text you saw: colours disappear, a progress bar shows its final state, a long line that wrapped in the window becomes one line again, and whatever a full-screen program drew on the alternate screen is dropped.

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
pwsh -NoProfile -Command "Import-Module ClipLast; Set-ClEngine Transcript"
```

**Transcript engine details.** Native programs lose their terminal: tools that colour only for a terminal print plain text, progress bars arrive line by line, and a prompt without a line break appears late. Interactive programs are detected from `$ClipLast.TtyCommands`, `$ClipLast.TtyWhenBare` and `$ClipLast.TtyPatterns`; add your own there, or prefix a command with `live`. `Set-ClMode Tty` leaves all native programs alone at the cost of incomplete native capture. On Windows this engine relies on two private PowerShell switches (`NativeCommandProcessor.s_supportScreenScrape`, `ConsoleVisibility.AlwaysCaptureApplicationIO`) and sets the console to UTF-8 (`$ClipLast = @{ Utf8 = $false }` before the block turns that off).

## Known limitations

**Terminal recorder**

- **Not yet run on Windows by the author.** The Linux/macOS path is tested end to end. The Windows host follows Microsoft's ConPTY sample and compiles, but keyboard handling, resizing and rendering in your terminal are unverified.
- Each window runs two `pwsh` processes, and start-up takes a little longer.
- Lines of the profile above the ClipLast block run twice (once in the process that becomes the relay). The installer therefore puts the block first.
- Windows' pseudoconsole re-renders what programs draw. On older Windows builds it can drop terminal features it does not know, such as inline images or some escape sequences used by prompt themes.
- Resizing the window while a command is printing can make the pseudoconsole repaint, which may show up as repeated lines in the copy.
- Text is copied as displayed: table columns truncated with `...` are truncated in the clipboard too, and what you typed in answer to a program's prompt is part of the copy.
- Full-screen programs have no meaningful output to copy.

**Transcript engine**

- See [Engines](#engines) for its effect on native programs.
- A PowerShell error suppressed with `2>$null` can still appear in the copied text.
- Off Windows, a native program at the end of a pipeline (`... | sort`) or with only `2>` redirected is not captured.
- Running `Stop-Transcript` without a transcript of your own stops ClipLast's; it restarts on the next command.

**Both**

- Only interactive sessions are captured. `pwsh -Command` and `pwsh -File` are left alone.
- The recording is a plain-text file in `%LOCALAPPDATA%\ClipLast` (the temp folder off Windows). It contains everything the window displayed, including secrets you print. The recorder deletes its log when the window closes; leftovers are removed the next time a session starts.
- The default name `cl` hides `cl.exe` (the MSVC compiler) if it is on your `PATH`.

## Troubleshooting

**`... ClipLast.psm1 cannot be loaded. The file ... is not digitally signed.`**
The files were downloaded by a browser and carry the "from the internet" mark. The installer avoids this; for a manual copy run:

```powershell
Get-ChildItem (Split-Path (Get-Module ClipLast -ListAvailable)[0].Path) | Unblock-File
```

If your execution policy is `Restricted` or `AllSigned`, allow local scripts for your account: `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned`.

**`cl: The term 'cl' is not recognized`**
The module is not loaded. Check that the profile ran without errors and contains the ClipLast block (`Get-Content $PROFILE`), then `Import-Module ClipLast`. If you renamed the command, `Get-ClipboardOutputCommand` shows the current name.

**`Nothing to copy!` after a command that printed something**
Run `Get-ClState`. `Active` must be `True`. On the transcript engine the program may have written straight to the console: see its limitations above.

**The copied text contains my prompt**
ClipLast wraps the `prompt` function to find where output ends, and re-wraps it when a theme replaces it. If a theme swaps the prompt in the middle of a session, the first copy after that can include one prompt line.

**The terminal looks wrong, keys misbehave, or the window closes at start-up**
The terminal recorder does not get along with your terminal. Switch engines (see [Engines](#engines)) and please open an issue with the output of `Get-ClState`.

**A program hangs or shows nothing until it ends** (transcript engine)
It needs the real console. `Ctrl+C`, then `live <command>`, and add it to `$ClipLast.TtyCommands` in your profile. The terminal recorder does not have this problem.

**No colours from `git` or `npm`**
You are on the transcript engine (`(Get-ClState).Engine`). `Set-ClEngine Auto` and a new window bring the terminal recorder back.

**Wrong characters in native output** (transcript engine)
Native output is decoded with the console code page. For Python: `$env:PYTHONUTF8 = 1`.

**Reporting a problem**
Include the output of `Get-ClState`, `$PSVersionTable`, and of the self-test in [Testing](#testing).

## Updating

Run the install command again. The module files are replaced; your profile, command name and settings are kept. Gallery installs update with `Update-PSResource ClipLast`.

## Uninstalling

```powershell
irm https://raw.githubusercontent.com/4i8/ClipLast/main/uninstall.ps1 | iex
```

or, without network access, from the installed copy:

```powershell
& (Join-Path (Get-Module ClipLast -ListAvailable)[0].ModuleBase 'uninstall.ps1')
```

This removes the ClipLast block from your profile (and a bare `Import-Module ClipLast` line from a manual install), the module folder, the settings file and the session recordings. Everything else in the profile stays as it is; a backup is written first. Add `-KeepSettings` (script-block form or local copy) to keep `config.json`.

Windows that are already open keep ClipLast until you close them.

If you installed from the PowerShell Gallery: remove the `Import-Module ClipLast` line from your profile, then `Uninstall-PSResource ClipLast`.

## Testing

| Suite | Runs | What it covers |
|---|---|---|
| `tests/Unit.Tests.ps1` | any OS, headless | command-line analysis, text clean-up, command-name validation, settings, repository layout |
| `tests/Install.Tests.ps1` | any OS, headless | install, repeat install, update, rename at install, uninstall, reinstall, profile preservation, download path, failure cases, all in a throw-away folder |
| `tests/e2e_tmux.py [pwsh] [pty\|transcript]` | Linux, needs `tmux` | types into a real interactive `pwsh` and checks the clipboard, for either engine: native and PowerShell commands, errors, pipelines, interactive prompts, colours, long lines, `all`, history limit, renaming |
| `tests/e2e_install_tmux.py` | Linux, needs `tmux` | the whole life cycle through `irm ... \| iex` with a throw-away home folder |
| `tests/Test-ClipLast.ps1` | any OS, **inside your session** | the capture checks against your real console, plus Windows-only checks |

```powershell
pwsh -NoProfile -File tests/Unit.Tests.ps1
pwsh -NoProfile -File tests/Install.Tests.ps1
python3 tests/e2e_tmux.py pwsh pty
python3 tests/e2e_tmux.py pwsh transcript
python3 tests/e2e_install_tmux.py
```

**The self-test** is the one to run on Windows. From an interactive prompt with ClipLast loaded, as a plain command (no pipe, no assignment):

```powershell
.\tests\Test-ClipLast.ps1
```

It runs real commands once, compares what `cl` would copy, checks that programs see a real console, long lines, colours, UTF-8 and a real clipboard round-trip, and prints a pass/fail list with the engine in use. Please attach that list to bug reports.

## Contributing

Issues and pull requests are welcome.

- Describe the terminal (Windows Terminal, conhost, VS Code), the PowerShell version and your prompt theme in bug reports; most capture problems depend on them.
- Run the unit and installer suites before opening a pull request; add a test for the behaviour you change. The suites are plain PowerShell and Python, with no test framework to install.
- Keep the module dependency-free and compatible with PowerShell 7.4.
- New files under `src/ClipLast` must be added to the file list in `install.ps1`; a unit test fails otherwise.
- Changes to the Windows ConPTY host cannot be tested in CI's Linux jobs; say in the pull request how you tried them.

## License

Released under the [Apache License, Version 2.0](LICENSE). See [NOTICE](NOTICE) for the copyright notice.