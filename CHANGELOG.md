# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [0.3.1] - 2026-12-25

### Fixed
- With the ClipLast block at the top of the profile, a later `Import-Module PSReadLine` (or a shell-integration script) re-defined `PSConsoleHostReadLine` and silently removed ClipLast's hook: `cl` always answered "Nothing to copy!" and, on the transcript engine, interactive programs such as `claude` were not given the console. The hook is now a global alias in front of that function, which later profile lines cannot displace, and the prompt wrapper is re-applied every time a line is read.
- PSReadLine is imported globally, so its cmdlets stay visible to the rest of the profile.

## [0.3.0] - 2026-12-25

### Added
- **Terminal recorder**, the new default engine. Each new PowerShell window runs inside a pseudo-terminal that ClipLast creates (ConPTY on Windows, `script` on Linux and macOS) and everything displayed is recorded there. Every program keeps a real terminal, so interactive tools, colours, progress bars and prompts work without any per-program rule, and native output is captured in full, including the two pipeline cases the transcript engine missed.
- `Set-ClEngine Auto|Pty|Transcript` (persisted) and `$env:CLIPLAST_ENGINE`. The previous transcript engine remains as the automatic fallback when the recorder cannot start, and as an explicit choice.
- A small terminal emulator turns the recorded stream into text: carriage-return and cursor-up progress show their final state, soft-wrapped long lines are joined again, full-screen programs leave nothing behind.

### Changed
- The installer puts the ClipLast block at the **top** of the profile and moves an existing entry there, because the shell is re-hosted at that line. `using` statements and `#requires` stay first.
- `Mode`, `TtyCommands`, `TtyWhenBare`, `TtyPatterns`, `live` and `Set-ClMode` now apply to the transcript engine only.

## [0.2.2] - 2026-12-25

### Fixed
- Interactive AI coding assistants (`claude`, `codex`, `gemini`, `copilot`, `aider`, `opencode` and others) were run with redirected output and refused to start, for example `claude` failing with "Input must be provided ... when using --print". They now get the real console. One-shot forms such as `claude -p "..."` and `codex exec` are still captured.

## [0.2.1] - 2026-12-25

### Fixed
- Updating (or `Import-Module ClipLast -Force`) in a window where ClipLast was already running printed a `Remove-Item ... being used by another process` error on Windows and started a second recording on the same file. The running recording is now re-used.
- The installer rejected nothing but the old placeholder; it now validates `-Repository` as `owner/name`.

## [0.2.0] - 2026-12-25

### Added
- `cl all` copies every command retained in the session history, oldest first, each introduced by its command line. `-NoCommand` copies the outputs only.
- History limit (`$ClipLast.HistoryLimit`, default 100 commands, also read from `config.json`). When older commands have been dropped, `cl all` says how many.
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
