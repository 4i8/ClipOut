# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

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
