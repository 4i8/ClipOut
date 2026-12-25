# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [0.5.3] - 2026-12-26

### Added
- **`$__`**: the last output as a variable, as lines of text (the text `cot` copies), worked out when it is read. `npm run build`, then `$__ | Select-String error`. It is text, not the objects a command emitted. Suggested in the r/PowerShell thread, after the HistoryPx module.
- `Set-ClipOutVariable -Name <name>`, `-Disable`, `-Enable`, `-Default` and `Get-ClipOutVariable`. A name PowerShell uses is refused; a variable of yours is not taken without `-Force`.
- `cot config` and the installer ask a third question, about the variable. Installer option `-Variable`.

### Fixed
- Windows, terminal recorder: the copy (and `$__`) could stop after the first lines of a longer output, or start with the command line itself and lose a blank line. The pseudoconsole delivers what is drawn a few milliseconds late but passed ClipOut's marks through at once, so a mark could overtake text that belonged before it. Both marks now wait until what was drawn has arrived (about 40 ms after Enter and 40 ms before the prompt, on Windows only).

## [0.5.2] - 2026-12-26

### Fixed
- Transcript engine (also the window that ran the installer): any module that ships format files, for example `Microsoft.PowerShell.PSResourceGet`, failed to load afterwards with "Could not find file ...\ErrorView-<pid>.format.ps1xml". ClipOut registered that file and then deleted it, and PowerShell re-reads every registered format file on such an import. The file now stays until its window is closed; a later session and the uninstaller remove it once the process is gone.

## [0.5.1] - 2026-12-26

### Added
- `cot config` (also `Invoke-ClipOutSetup`): the installer's two questions about the command name and the keyboard shortcuts, available in any session. An install from the PowerShell Gallery cannot ask questions, so this is how its users choose.
- After an install that asked nothing, the first window says once how to use ClipOut and names `cot config`.

## [0.5.0] - 2026-12-25

The project is now called **ClipOut** (it was ClipLast). Versions up to 0.3.1 were published under the old name, and their command was `cl`; the entries below use the new project name.

### Added
- **Keyboard shortcuts**: `Alt+C` copies the output of the last command and `Alt+O` copies everything, straight from the prompt, without typing a command. A line you are in the middle of typing is kept. Letter case does not matter, so they work with Caps Lock on. A key that already does something in your session is never taken (in Emacs mode `Alt+C` is PSReadLine's CapitalizeWord, so only `Alt+O` is bound there).
- `Set-ClipOutKey -Last <key> -All <key>`, `-Disable`, `-Enable`, `-Default`, and `Get-ClipOutKey`. Remembered across sessions.
- The installer asks two questions on a first install in a terminal: the name of the command (filled in, editable) and the shortcuts (use the defaults, choose your own by pressing them, or none). Enter accepts what is shown. `-CommandName`, `-Shortcuts`, `-Yes` and `-Configure` answer or skip the questions; without a terminal nothing is asked.

### Changed
- The default command is **`cot`**. `cl` is the name of the Microsoft C++ compiler, so it is no longer the default; `Set-ClipboardOutputCommand -Name cl` still gives it to you.
- Module, repository, settings folder and environment variables are named ClipOut / `CLIPOUT_*`.
- The installer replaces an installation of ClipLast: its profile entry, module folder and recordings are removed; history limit, engine and a command name you chose yourself carry over.

## [0.3.1] - 2026-12-25

### Fixed
- With the ClipOut block at the top of the profile, a later `Import-Module PSReadLine` (or a shell-integration script) re-defined `PSConsoleHostReadLine` and silently removed ClipOut's hook: `cl` always answered "Nothing to copy!" and, on the transcript engine, interactive programs such as `claude` were not given the console. The hook is now a global alias in front of that function, which later profile lines cannot displace, and the prompt wrapper is re-applied every time a line is read.
- PSReadLine is imported globally, so its cmdlets stay visible to the rest of the profile.

## [0.3.0] - 2026-12-25

### Added
- **Terminal recorder**, the new default engine. Each new PowerShell window runs inside a pseudo-terminal that ClipOut creates (ConPTY on Windows, `script` on Linux and macOS) and everything displayed is recorded there. Every program keeps a real terminal, so interactive tools, colours, progress bars and prompts work without any per-program rule, and native output is captured in full, including the two pipeline cases the transcript engine missed.
- `Set-ClEngine Auto|Pty|Transcript` (persisted) and `$env:CLIPOUT_ENGINE`. The previous transcript engine remains as the automatic fallback when the recorder cannot start, and as an explicit choice.
- A small terminal emulator turns the recorded stream into text: carriage-return and cursor-up progress show their final state, soft-wrapped long lines are joined again, full-screen programs leave nothing behind.

### Changed
- The installer puts the ClipOut block at the **top** of the profile and moves an existing entry there, because the shell is re-hosted at that line. `using` statements and `#requires` stay first.
- `Mode`, `TtyCommands`, `TtyWhenBare`, `TtyPatterns`, `live` and `Set-ClMode` now apply to the transcript engine only.

## [0.2.2] - 2026-12-25

### Fixed
- Interactive AI coding assistants (`claude`, `codex`, `gemini`, `copilot`, `aider`, `opencode` and others) were run with redirected output and refused to start, for example `claude` failing with "Input must be provided ... when using --print". They now get the real console. One-shot forms such as `claude -p "..."` and `codex exec` are still captured.

## [0.2.1] - 2026-12-25

### Fixed
- Updating (or `Import-Module ClipOut -Force`) in a window where ClipOut was already running printed a `Remove-Item ... being used by another process` error on Windows and started a second recording on the same file. The running recording is now re-used.
- The installer rejected nothing but the old placeholder; it now validates `-Repository` as `owner/name`.

## [0.2.0] - 2026-12-25

### Added
- `cl all` copies every command retained in the session history, oldest first, each introduced by its command line. `-NoCommand` copies the outputs only.
- History limit (`$ClipOut.HistoryLimit`, default 100 commands, also read from `config.json`). When older commands have been dropped, `cl all` says how many.
- `Clear-ClipboardOutputHistory`.
- `Set-ClipboardOutputCommand` / `Get-ClipboardOutputCommand`: choose the name of the clipboard command. The choice is validated, checked for conflicts, applied immediately and remembered across sessions.
- `install.ps1` (one-line install and update) and `uninstall.ps1`.
- Module manifest; the module is split into `Config`, `Capture`, `Output` and `Commands`.
- Unit tests, installer tests and a CI workflow.
- Apache-2.0 license.

### Fixed
- The clipboard command failed in a session where `$LASTEXITCODE` had never been set.

## [0.1.1] - 2026-12-25

### Fixed
- Text drawn by a themed prompt (a prompt that uses `Write-Host`) was copied as the last line of the previous command's output.

## [0.1.0] - 2026-12-25

### Added
- First version: `cl` copies the output of the last command, for PowerShell commands and native programs, without running the command again.
