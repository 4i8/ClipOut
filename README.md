# ClipLast

**Copy the output of the command you just ran. No re-running, no piping, no mouse.**

```text
PS> node -v
v24.14.0
PS> cl
Copied!
```

`Ctrl+V` now pastes `v24.14.0`.

ClipLast is a PowerShell 7 module. It records what your session displays and, when you type `cl`, puts the output of the previous command on the clipboard. The command is not executed a second time, and you do not have to wrap it, pipe it or plan ahead.

> **Status:** version 0.2.1. Every feature is covered by automated tests that run on Linux. Capture of native programs on **Windows** relies on two PowerShell-internal switches; the first reports from Windows are positive, but run the bundled self-test on your machine (see [Testing](#testing)).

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

- **Copies what you saw.** Tables, lists, errors, warnings and `Write-Host` text are copied as displayed.
- **Works for native programs too:** `node`, `git`, `npm`, `ipconfig` and other command-line tools, including stderr.
- **Never runs anything twice.** The text comes from a recording, not from a second execution.
- **`cl all`** copies everything captured in the session, in order, with each command line as a heading.
- **Your own command name.** Prefer `copyout` or `c` to `cl`? One command, remembered across sessions.
- **Leaves the session alone.** Exit codes, `$?`, pipelines, aliases, functions and scripts behave as before; interactive programs keep the real console.
- **One-line install, update and uninstall** that edit only a marked block in your profile.
- **No dependencies** beyond PowerShell and the PSReadLine module that ships with it.

## Requirements

|            |                                                                                                               |
| ---------- | ------------------------------------------------------------------------------------------------------------- |
| PowerShell | 7.4 or newer (`pwsh`). Windows PowerShell 5.1 is not supported.                                               |
| PSReadLine | Any version bundled with PowerShell 7.4+ (2.3.6 and 2.4.5 are tested).                                        |
| Host       | The normal console host: Windows Terminal, conhost, the VS Code terminal, Linux/macOS terminals. Not the ISE. |
| OS         | Windows 10/11 is the primary target. Linux and macOS are supported as well.                                   |

Tested combinations:

| PowerShell | PSReadLine | Linux                | Windows                                                 |
| ---------- | ---------- | -------------------- | ------------------------------------------------------- |
| 7.4.22     | 2.3.6      | full automated suite | not yet run                                             |
| 7.6.11     | 2.4.5      | full automated suite | not yet run                                             |
| 7.7.1      | 2.4.5      | full automated suite | basic use confirmed by a user; self-test results wanted |

## Installation

In PowerShell 7:

```powershell
irm https://raw.githubusercontent.com/4i8/ClipLast/main/install.ps1 | iex
```

The installer:

1. checks the PowerShell version and PSReadLine,
2. downloads the module files to a temporary folder and verifies them,
3. copies them to your user module folder (`Documents\PowerShell\Modules\ClipLast` on Windows),
4. adds one marked block to your profile, unless the profile already loads ClipLast,
5. activates ClipLast in the current window.

Your profile is backed up to `<profile>.cliplast-backup` before the first change. Nothing else in it is modified.

To choose the command name during installation, or to use other options:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/4i8/ClipLast/main/install.ps1))) -CommandName copyout
```

| Option                                        | Meaning                                                                     |
| --------------------------------------------- | --------------------------------------------------------------------------- |
| `-CommandName <name>`                         | Name of the clipboard command (default `cl`). Also `$env:CLIPLAST_COMMAND`. |
| `-NoProfile`                                  | Install the module but do not edit the profile.                             |
| `-Branch <name>`                              | Install from another branch or tag. Also `$env:CLIPLAST_BRANCH`.            |
| `-Repository <owner/name>`                    | Install from a fork. Also `$env:CLIPLAST_REPOSITORY`.                       |
| `-Source <folder>`                            | Install from a local clone instead of downloading.                          |
| `-ModuleRoot <folder>`, `-ProfilePath <file>` | Non-default locations.                                                      |

**From a clone:**

```powershell
git clone https://github.com/4i8/ClipLast.git
cd REPOSITORY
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

### Programs that need the real console

Editors, pagers, REPLs, `ssh` and similar are detected from the command line and run untouched. For anything ClipLast does not recognise, prefix it once:

```powershell
live npm init
```

or teach ClipLast about it permanently (see [Configuration](#configuration)).

## Command reference

`cl` below stands for whatever name you chose.

| Command                                            | Description                                                                        |
| -------------------------------------------------- | ---------------------------------------------------------------------------------- |
| `cl`                                               | Copy the output of the last command.                                               |
| `cl all`                                           | Copy every command in the session history, with command lines.                     |
| `cl all -NoCommand`                                | The same, outputs only.                                                            |
| `cl -Raw`                                          | Keep leading and trailing blank lines.                                             |
| `cl -PassThru`                                     | Also return the copied text (`$text = cl -PassThru`).                              |
| `Set-ClipboardOutputCommand -Name <name> [-Force]` | Rename the clipboard command, now and for future sessions.                         |
| `Get-ClipboardOutputCommand`                       | Show the current name.                                                             |
| `Clear-ClipboardOutputHistory`                     | Forget everything captured in this session.                                        |
| `live <command> [args]`                            | Run one command attached to the real console.                                      |
| `Set-ClMode Auto\|Redirect\|Tty`                   | How native programs are run, for this session (see [How it works](#how-it-works)). |
| `Get-ClState`                                      | Diagnostic snapshot: version, command name, history size, file locations.          |
| `Copy-LastOutput`                                  | The function behind the alias; `Get-Help Copy-LastOutput` shows its help.          |

Messages:

| Message                                       | Meaning                                                |
| --------------------------------------------- | ------------------------------------------------------ |
| `Copied!` (green)                             | The text is on the clipboard.                          |
| `Nothing to copy!` (yellow)                   | No output was captured; the clipboard was not changed. |
| `Could not write to the clipboard: ...` (red) | `Set-Clipboard` failed; the reason follows.            |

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

| OS           | Location                         |
| ------------ | -------------------------------- |
| Windows      | `%APPDATA%\ClipLast\config.json` |
| Linux, macOS | `~/.config/ClipLast/config.json` |

```json
{
  "CommandName": "cl",
  "HistoryLimit": 100
}
```

`HistoryLimit` is the number of commands `all` keeps (default 100, minimum 1). Edit the file to change it permanently; invalid values fall back to the defaults.

### Session settings

`$ClipLast` holds the live settings. Put changes in your profile **after** the ClipLast block:

```powershell
$ClipLast.HistoryLimit = 500                     # keep more for `cl all`
$ClipLast.TtyCommands.Add('mytui') | Out-Null    # always give this program the real console
$ClipLast.TtyWhenBare.Add('mysql') | Out-Null    # ...only when started without arguments
$ClipLast.TtyPatterns.Add('^terraform\s+(apply|destroy)\b')   # regex on "name args"
$ClipLast.Mode = 'Tty'                           # never redirect native programs
$ClipLast = @{ Utf8 = $false }                   # this one goes BEFORE the block: keep the console code page
```

Environment variables, mainly for testing: `CLIPLAST_CONFIG_DIR` and `CLIPLAST_DATA_DIR` relocate the settings and the session recordings.

## How it works

1. **Recording.** On start-up the module begins a private `Start-Transcript`. The PowerShell host writes there the text it displays.
2. **Command boundaries.** The module wraps `PSConsoleHostReadLine`, the function the host calls to read each line, and the `prompt` function. Every command therefore owns a byte range of the recording: from the moment its line is accepted to the moment the next prompt is drawn.
3. **Native programs.** A console program started at the prompt normally writes straight to the console, where PowerShell cannot see it. On Windows, PowerShell's transcript fills that gap by reading rows back from the screen afterwards, which loses lines once the screen scrolls. ClipLast instead flips two engine switches (`NativeCommandProcessor.s_supportScreenScrape` and `ConsoleVisibility.AlwaysCaptureApplicationIO`) so that native output flows through PowerShell and is recorded completely. This is how PowerShell on Linux and macOS always behaves while transcribing.
4. **Interactive programs.** Each accepted line is parsed. If it starts an editor, pager, REPL, `ssh` and so on, the switches are flipped back for that line.
5. **Clean-up on copy.** The command echo and ANSI sequences are removed. PowerShell writes each error to a transcript twice; ClipLast tracks which errors were displayed and removes the duplicate.

Modes (`Set-ClMode`):

| Mode             | Native programs                                          | Use it when                                                                             |
| ---------------- | -------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `Auto` (default) | Through PowerShell, except detected interactive programs | You want complete output from `cl`.                                                     |
| `Redirect`       | Always through PowerShell                                | You never run interactive programs in this window.                                      |
| `Tty`            | Never touched                                            | You want native tools exactly as without ClipLast and accept incomplete native capture. |

## Known limitations

**Effects on native programs (Windows, modes `Auto` and `Redirect`)**

- Tools that colour their output only for a terminal (`git status`, `npm list`) print plain text. PowerShell's own colours are unaffected.
- Progress bars degrade: output arrives line by line.
- A prompt printed without a line break (`Continue? [y/N]`) appears only after you answer. Use `live <command>`.
- stdout and stderr can interleave differently than on a bare console.
- An interactive program that is not in the detection lists looks stuck. Press `Ctrl+C` and run it with `live`.

**Capture**

- Text is copied as displayed: table columns truncated with `...` are truncated in the clipboard too.
- Full-screen and interactive programs have no meaningful output to copy.
- A PowerShell error suppressed with `2>$null` can still appear in the copied text, because the engine records it before discarding it.
- Off Windows, a native program at the end of a pipeline (`... | sort`) or with only `2>` redirected writes straight to the terminal and is not captured. On Windows the second engine switch is meant to cover this.
- Running `Stop-Transcript` when you have no transcript of your own stops ClipLast's. It restarts on the next command; one command's output is lost.
- Only interactive sessions are captured. `pwsh -Command` and `pwsh -File` are left alone.

**Other**

- The session recording is a plain-text file (`%LOCALAPPDATA%\ClipLast\session-<pid>.log`, or the temp folder off Windows). It contains everything the window displayed, including secrets you print. It is deleted the next time a PowerShell session starts after its own session has ended.
- The two engine switches are private members of PowerShell. They exist in 7.4 through 7.7. If a future version removes them, ClipLast warns once and falls back to PowerShell's screen read-back for native programs.
- Native output is decoded with `[Console]::OutputEncoding`, which ClipLast sets to UTF-8 on Windows. A tool that ignores the console code page when its output is piped (Python without `PYTHONUTF8=1`) can show wrong characters.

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
Run `Get-ClState`. `Active` must be `True`. If it is, the program probably wrote straight to the console: see the pipeline and `2>` limitation above, or you are in `Tty` mode.

**The copied text contains my prompt**
ClipLast wraps the `prompt` function to find where output ends. A theme that replaces `prompt` after ClipLast loads is re-wrapped on the next command, so the first copy after that can include one prompt line. Keeping the ClipLast block last in the profile avoids it.

**A program hangs or shows nothing until it ends**
It needs the real console. `Ctrl+C`, then `live <command>`, and add it to `$ClipLast.TtyCommands` in your profile.

**No colours from `git` or `npm`**
Expected in `Auto` mode; see limitations. `Set-ClMode Tty` restores them at the cost of incomplete native capture.

**Wrong characters in native output**
See the encoding limitation. For Python: `$env:PYTHONUTF8 = 1`.

**Reporting a problem**
Include the output of `Get-ClState`, `$PSVersionTable`, and of the self-test in [Testing](#testing).

## Updating

Run the install command again. The module files are replaced; your profile, command name and settings are kept.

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

## Testing

| Suite                       | Runs                            | What it covers                                                                                                                                           |
| --------------------------- | ------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `tests/Unit.Tests.ps1`      | any OS, headless                | command-line analysis, text clean-up, command-name validation, settings, repository layout                                                               |
| `tests/Install.Tests.ps1`   | any OS, headless                | install, repeat install, update, rename at install, uninstall, reinstall, profile preservation, download path, failure cases, all in a throw-away folder |
| `tests/e2e_tmux.py`         | Linux, needs `tmux`             | types into a real interactive `pwsh` and checks the clipboard: native and PowerShell commands, errors, pipelines, `all`, history limit, renaming         |
| `tests/e2e_install_tmux.py` | Linux, needs `tmux`             | the whole life cycle through `irm ... \| iex` with a throw-away home folder                                                                              |
| `tests/Test-ClipLast.ps1`   | any OS, **inside your session** | the capture checks against your real console, plus Windows-only checks                                                                                   |

```powershell
pwsh -NoProfile -File tests/Unit.Tests.ps1
pwsh -NoProfile -File tests/Install.Tests.ps1
python3 tests/e2e_tmux.py
python3 tests/e2e_install_tmux.py
```

**The self-test** is the one to run on Windows. From an interactive prompt with ClipLast loaded, as a plain command (no pipe, no assignment):

```powershell
.\tests\Test-ClipLast.ps1
```

It runs real commands once, compares what `cl` would copy, checks the engine switches, `live`, UTF-8 decoding and a real clipboard round-trip, and prints a pass/fail list. Please attach that list to bug reports.

## Contributing

Issues and pull requests are welcome.

- Describe the terminal (Windows Terminal, conhost, VS Code), the PowerShell version and your prompt theme in bug reports; most capture problems depend on them.
- Run the unit and installer suites before opening a pull request; add a test for the behaviour you change. The suites are plain PowerShell and Python, with no test framework to install.
- Keep the module dependency-free and compatible with PowerShell 7.4.
- New files under `src/ClipLast` must be added to the file list in `install.ps1`; a unit test fails otherwise.

## License

Released under the [Apache License, Version 2.0](LICENSE). See [NOTICE](NOTICE) for the copyright notice.
