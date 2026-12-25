<#
.SYNOPSIS
    Installs or updates ClipOut for the current user.

.DESCRIPTION
    One line:

        irm https://raw.githubusercontent.com/4i8/ClipOut/main/install.ps1 | iex

    With options:

        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/4i8/ClipOut/main/install.ps1))) -CommandName copyout -Shortcuts 'Ctrl+g,Alt+g'

    What it does:
      1. checks PowerShell and PSReadLine,
      2. downloads the module files and verifies them,
      3. copies them to your user module folder (replacing an older ClipOut),
      4. puts one marked block at the top of your PowerShell profile (moving an existing
         ClipOut entry there); nothing else in the profile is changed,
      5. on a first install in a terminal, asks two questions: the name of the command
         and the keyboard shortcuts. Enter accepts what is shown.

    Running it again updates the module and leaves the profile and your settings alone.
    An installation of ClipLast (the project's earlier name) is replaced.

.PARAMETER CommandName
    Name of the clipboard command (default: keep the current one, initially "cot").
    Giving it skips that question.
.PARAMETER Shortcuts
    "Default" (Alt+C copies the last output, Alt+O copies everything), "None", or two
    keys such as "Ctrl+g,Alt+g" (last output first). Giving it skips that question.
.PARAMETER Yes
    Ask nothing; use the defaults or the values given.
.PARAMETER Configure
    Ask the questions again on an existing installation.
.PARAMETER Repository
    GitHub "owner/name" to download from.
.PARAMETER Branch
    Branch or tag to download from.
.PARAMETER Source
    Install from a local checkout (the folder that contains src/ClipOut) instead of downloading.
.PARAMETER BaseUrl
    Download from another location with the same layout (mirror, test server).
.PARAMETER ModuleRoot
    Modules folder to install into. Default: the current user's PowerShell module folder.
.PARAMETER ProfilePath
    Profile to configure. Default: the current user's console-host profile.
.PARAMETER NoProfile
    Do not touch the profile.
#>
[CmdletBinding()]
param(
    [string]$CommandName = $env:CLIPOUT_COMMAND,
    [string]$Shortcuts = $env:CLIPOUT_SHORTCUTS,
    [switch]$Yes,
    [switch]$Configure,
    [string]$Repository = $(if ($env:CLIPOUT_REPOSITORY) { $env:CLIPOUT_REPOSITORY } else { '4i8/ClipOut' }),
    [string]$Branch = $(if ($env:CLIPOUT_BRANCH) { $env:CLIPOUT_BRANCH } else { 'main' }),
    [string]$Source,
    [string]$BaseUrl = $env:CLIPOUT_BASE_URL,
    [string]$ModuleRoot,
    [string]$ProfilePath,
    [switch]$NoProfile
)

$script:ClInstallOk = & {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $moduleFiles = @('ClipOut.psd1', 'ClipOut.psm1', 'Config.ps1', 'Pty.ps1', 'Capture.ps1', 'Output.ps1', 'Commands.ps1', 'ClipOut.Native.cs')
    $beginMark = '# >>> ClipOut >>>'
    $endMark = '# <<< ClipOut <<<'

    function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }
    function Fail([string]$Text) {
        Write-Host "ClipOut was not installed: $Text" -ForegroundColor Red
        return $false
    }

    Say 'Installing ClipOut...' Cyan

    # --- prerequisites ---------------------------------------------------------
    if ($PSVersionTable.PSVersion -lt [version]'7.4') {
        return (Fail "PowerShell 7.4 or newer is required (this is $($PSVersionTable.PSVersion)). Install PowerShell 7 and run the command in pwsh.")
    }
    if (-not (Get-Module -ListAvailable -Name PSReadLine)) {
        return (Fail 'the PSReadLine module was not found. It ships with PowerShell 7; reinstall PowerShell or run: Install-Module PSReadLine')
    }
    Say "  PowerShell $($PSVersionTable.PSVersion), PSReadLine $((Get-Module -ListAvailable -Name PSReadLine | Sort-Object Version -Descending | Select-Object -First 1).Version)"

    # --- where things go ---------------------------------------------------------
    if (-not $ModuleRoot) {
        $ModuleRoot = if ($IsWindows) {
            Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules'
        }
        else {
            $data = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local/share' }
            Join-Path $data 'powershell/Modules'
        }
    }
    $target = Join-Path $ModuleRoot 'ClipOut'
    function Get-Home([string]$Name, [string]$Kind) {
        # the settings ('Config') or recordings ('Data') folder of ClipOut, or of ClipLast before it
        $over = [Environment]::GetEnvironmentVariable("$($Name.ToUpperInvariant())_$($Kind.ToUpperInvariant())_DIR")
        if ($over) { return $over }
        if ($Kind -eq 'Config') {
            if ($IsWindows) { return (Join-Path $env:APPDATA $Name) }
            $base = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
            return (Join-Path $base $Name)
        }
        if ($IsWindows) { return (Join-Path $env:LOCALAPPDATA $Name) }
        Join-Path ([IO.Path]::GetTempPath()) "$Name-$([Environment]::UserName)"
    }
    $configFile = Join-Path (Get-Home 'ClipOut' 'Config') 'config.json'
    $hadConfig = Test-Path -LiteralPath $configFile
    if (-not $ProfilePath) {
        $ProfilePath = Join-Path (Split-Path -Parent $PROFILE.CurrentUserAllHosts) 'Microsoft.PowerShell_profile.ps1'
    }

    # --- fetch into a staging folder ----------------------------------------------
    $stage = Join-Path ([IO.Path]::GetTempPath()) "ClipOut-install-$PID-$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        if (-not $Source -and -not $BaseUrl -and $PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'src/ClipOut/ClipOut.psd1'))) {
            $Source = $PSScriptRoot      # running from a checkout
        }
        if ($Source) {
            Say "  Source: $Source"
            foreach ($f in $moduleFiles) {
                $from = Join-Path $Source "src/ClipOut/$f"
                if (-not (Test-Path -LiteralPath $from)) { return (Fail "missing file $from") }
                Copy-Item -LiteralPath $from -Destination (Join-Path $stage $f)
            }
            $un = Join-Path $Source 'uninstall.ps1'
            if (-not (Test-Path -LiteralPath $un)) { return (Fail "missing file $un") }
            Copy-Item -LiteralPath $un -Destination (Join-Path $stage 'uninstall.ps1')
        }
        else {
            if (-not $BaseUrl) {
                if ($Repository -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]*/[A-Za-z0-9._-]+$') {
                    return (Fail "'$Repository' is not a GitHub repository in the form owner/name.")
                }
                $BaseUrl = "https://raw.githubusercontent.com/$Repository/$Branch"
            }
            $BaseUrl = $BaseUrl.TrimEnd('/')
            Say "  Source: $BaseUrl"
            $downloads = @($moduleFiles | ForEach-Object { @{ Url = "$BaseUrl/src/ClipOut/$_"; File = $_ } })
            $downloads += @{ Url = "$BaseUrl/uninstall.ps1"; File = 'uninstall.ps1' }
            foreach ($d in $downloads) {
                try {
                    Invoke-WebRequest -Uri $d.Url -OutFile (Join-Path $stage $d.File) -UseBasicParsing -TimeoutSec 60
                }
                catch {
                    return (Fail "could not download $($d.Url) ($($_.Exception.Message))")
                }
            }
        }

        # --- verify before anything on disk changes ------------------------------
        foreach ($f in @($moduleFiles) + 'uninstall.ps1') {
            $path = Join-Path $stage $f
            if (-not (Test-Path -LiteralPath $path) -or (Get-Item -LiteralPath $path).Length -eq 0) {
                return (Fail "$f is empty or missing after download.")
            }
            if ($f -like '*.cs') {
                if ((Get-Content -LiteralPath $path -Raw) -notmatch 'namespace ClipOut') { return (Fail "$f is not the expected source file (download damaged?).") }
                continue
            }
            $tokens = $null; $errors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
            if ($errors.Count) { return (Fail "$f is not valid PowerShell (download damaged?): $($errors[0].Message)") }
        }
        $newVersion = (Import-PowerShellDataFile -LiteralPath (Join-Path $stage 'ClipOut.psd1')).ModuleVersion

        # --- install / update ------------------------------------------------------
        $oldVersion = $null
        $oldManifest = Join-Path $target 'ClipOut.psd1'
        if (Test-Path -LiteralPath $oldManifest) {
            try { $oldVersion = (Import-PowerShellDataFile -LiteralPath $oldManifest).ModuleVersion } catch { $oldVersion = 'unknown' }
        }
        elseif (Test-Path -LiteralPath (Join-Path $target 'ClipOut.psm1')) {
            $oldVersion = 'pre-release'
        }
        [void][IO.Directory]::CreateDirectory($target)
        foreach ($f in @($moduleFiles) + 'uninstall.ps1') {
            Copy-Item -LiteralPath (Join-Path $stage $f) -Destination (Join-Path $target $f) -Force
            if ($IsWindows) { Unblock-File -LiteralPath (Join-Path $target $f) -ErrorAction Ignore }
        }
        if ($oldVersion) { Say "  Module updated ($oldVersion -> $newVersion): $target" }
        else { Say "  Module installed ($newVersion): $target" }

        # --- ClipLast, the earlier name of this project, is replaced -------------------
        $oldModule = Join-Path $ModuleRoot 'ClipLast'
        $oldConfig = Get-Home 'ClipLast' 'Config'
        $oldData = Get-Home 'ClipLast' 'Data'
        $hadClipLast = (Test-Path -LiteralPath $oldModule) -or (Test-Path -LiteralPath (Join-Path $oldConfig 'config.json')) -or [bool](Get-Module ClipLast)
        if ($hadClipLast) {
            try {
                if (-not $hadConfig -and (Test-Path -LiteralPath (Join-Path $oldConfig 'config.json'))) {
                    # keep the settings; the old default name "cl" gives way to the new default
                    $old = Get-Content -LiteralPath (Join-Path $oldConfig 'config.json') -Raw | ConvertFrom-Json -AsHashtable
                    $keep = [ordered]@{}
                    if ($old['CommandName'] -is [string] -and $old['CommandName'] -match '^[A-Za-z][A-Za-z0-9_-]{0,31}$' -and $old['CommandName'] -notin 'cl', 'clo') { $keep.CommandName = $old['CommandName'] }
                    if ("$($old['HistoryLimit'])" -match '^[1-9][0-9]{0,6}$') { $keep.HistoryLimit = [int]$old['HistoryLimit'] }
                    if ("$($old['Engine'])" -match '^(Auto|Pty|Transcript)$') { $keep.Engine = "$($old['Engine'])" }
                    if ($keep.Count) {
                        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $configFile))
                        [IO.File]::WriteAllText($configFile, ($keep | ConvertTo-Json) + [Environment]::NewLine)
                    }
                }
            }
            catch { }
            Remove-Module ClipLast -Force -ErrorAction Ignore
            $left = @()
            foreach ($dir in $oldModule, $oldConfig, $oldData) {
                if (-not (Test-Path -LiteralPath $dir)) { continue }
                Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction Ignore
                if (Test-Path -LiteralPath $dir) { $left += $dir }
            }
            Say '  ClipLast (the earlier name) was removed; its settings were kept.'
            foreach ($dir in $left) { Say "    Still in use by an open window; delete it later: $dir" }
        }
    }
    catch {
        return (Fail $_.Exception.Message)
    }
    finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Ignore
    }

    # --- profile ---------------------------------------------------------------------
    $onModulePath = @($env:PSModulePath -split [IO.Path]::PathSeparator | ForEach-Object { $_.TrimEnd('\', '/') }) -contains $ModuleRoot.TrimEnd('\', '/')
    $importLine = if ($onModulePath) { 'Import-Module ClipOut' } else { "Import-Module '$($target -replace "'", "''")'" }
    if ($NoProfile) {
        Say "  Profile not touched (-NoProfile). To load ClipOut yourself: $importLine"
    }
    else {
        try {
            $text = ''
            $bom = $false
            if (Test-Path -LiteralPath $ProfilePath) {
                $bytes = [IO.File]::ReadAllBytes($ProfilePath)
                $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
                $text = [IO.File]::ReadAllText($ProfilePath)
            }
            # The block goes at the top: at start-up the shell is re-hosted inside the terminal
            # recorder at this line, so nothing placed before it runs twice. An existing block
            # (or the bare import line of a manual install) is moved; the rest is untouched.
            $nl = if ($text -match "`r`n") { "`r`n" } elseif ($text) { "`n" } else { [Environment]::NewLine }
            $block = $beginMark + $nl + $importLine + $nl + $endMark + $nl
            $b = [regex]::Escape($beginMark); $e = [regex]::Escape($endMark)
            $rest = [regex]::Replace($text, "(\r?\n)?[ \t]*$b[\s\S]*?$e[ \t]*(\r?\n|$)", { param($m) if ($m.Index -eq 0) { '' } else { $m.Groups[1].Value } })
            $rest = [regex]::Replace($rest, "(?m)^[ \t]*Import-Module[ \t]+ClipOut[ \t]*(#[^\r\n]*)?(\r?\n|$)", '')
            # entries of ClipLast, the earlier name
            $rest = [regex]::Replace($rest, "(\r?\n)?[ \t]*# >>> ClipLast >>>[\s\S]*?# <<< ClipLast <<<[ \t]*(\r?\n|$)", { param($m) if ($m.Index -eq 0) { '' } else { $m.Groups[1].Value } })
            $rest = [regex]::Replace($rest, "(?m)^[ \t]*Import-Module[ \t]+ClipLast[ \t]*(#[^\r\n]*)?(\r?\n|$)", '')
            # `using` statements and #requires must stay first in a script
            $head = [regex]::Match($rest, '\A(?:[ \t]*(?:using[ \t][^\r\n]*|#requires[^\r\n]*)?\r?\n)*[ \t]*(?:using[ \t][^\r\n]*|#requires[^\r\n]*)(?:\r?\n|\z)', 'IgnoreCase')
            $at = if ($head.Success) { $head.Length } else { 0 }
            $lead = $rest.Substring(0, $at)
            if ($lead -and -not $lead.EndsWith("`n")) { $lead += $nl }
            $newText = $lead + $block + $rest.Substring($at)
            if ($newText -ceq $text) {
                Say "  Profile already loads ClipOut: $ProfilePath"
            }
            else {
                if ($text) { Copy-Item -LiteralPath $ProfilePath -Destination "$ProfilePath.clipout-backup" -Force }
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $ProfilePath))
                [IO.File]::WriteAllText($ProfilePath, $newText, [Text.UTF8Encoding]::new($bom))
                if ($text -match "ClipLast >>>|(?m)^[ \t]*Import-Module[ \t]+ClipLast\b") { Say "  Profile updated (the ClipLast entry was replaced): $ProfilePath" }
                elseif ($text -match "$b|(?m)^[ \t]*Import-Module[ \t]+ClipOut\b") { Say "  Profile updated (ClipOut entry moved to the top): $ProfilePath" }
                else { Say "  Profile updated: $ProfilePath" }
            }
        }
        catch {
            Write-Host "  Could not update the profile ($($_.Exception.Message))." -ForegroundColor Yellow
            Write-Host "  Add this line to $ProfilePath yourself:  $importLine" -ForegroundColor Yellow
        }
    }

    # --- settings and activation -------------------------------------------------------
    $ready = $false; $engine = $null; $recorder = $false
    try {
        Remove-Module ClipOut -Force -ErrorAction Ignore
        Import-Module (Join-Path $target 'ClipOut.psd1') -Global -Force
        if ($CommandName) { Set-ClipboardOutputCommand -Name $CommandName | Out-Null }
        $ready = (Get-ClState).Active
        $engine = (Get-ClState).Engine
        # build the recorder's helper now, so the first new window does not have to
        try { & (Get-Module ClipOut) { Import-ClNative }; $recorder = $true }
        catch { $recorder = $false; Write-Host "  The terminal recorder could not be built ($($_.Exception.Message)); the transcript engine will be used." -ForegroundColor Yellow }
    }
    catch {
        Write-Host "  The module was installed but reported a problem: $($_.Exception.Message)" -ForegroundColor Yellow
    }

    # --- the two questions (first install in a terminal, or -Configure) ----------------
    $module = Get-Module ClipOut
    $esc = [char]27
    function Put([string]$Text) { $Host.UI.Write($Text) }      # not [Console]::Out: a legacy console code page would turn the symbols into '?'
    function Tint([string]$Text, [string]$Code) { "$esc[${Code}m$Text$esc[0m" }
    function Show-Key([string]$Chord) {
        # 'Alt+c' -> 'Alt+C' (letters are shown in upper case; either case works)
        $parts = @($Chord -split '\+'); $last = $parts[-1]
        if ($last -cmatch '^[A-Z]$' -and $parts.Count -gt 1 -and $parts -notcontains 'Shift') { $parts = @($parts[0..($parts.Count - 2)]) + 'Shift' + $last }
        elseif ($last -cmatch '^[a-z]$') { $parts[-1] = $last.ToUpperInvariant() }
        $parts -join '+'
    }
    function Show-Shortcuts {
        $rows = @(try { Get-ClipOutKey } catch { })
        $last = $rows | Where-Object Action -Match 'last' | Select-Object -First 1
        $all = $rows | Where-Object Action -NotMatch 'last' | Select-Object -First 1
        if (-not $last -or -not $all) { return }
        if (-not (& $module { $script:Config.Keys.Enabled })) { Say '  Shortcuts are off. Turn them on with: Set-ClipOutKey -Default'; return }
        Say "  Shortcuts: $(Show-Key $last.Key) copies the last output, $(Show-Key $all.Key) copies everything."
        if (-not (Get-ClState).Active) { return }
        foreach ($r in $last, $all) { if (-not $r.Active -and $r.Note) { Write-Host "    $($r.Note). Pick another with Set-ClipOutKey." -ForegroundColor Yellow } }
    }
    $fancy = -not $IsWindows -or $env:WT_SESSION -or $env:TERM_PROGRAM
    $glyph = if ($fancy) { @{ Ok = [string][char]0x2714; Ptr = [string][char]0x276F } } else { @{ Ok = '+'; Ptr = '>' } }
    $ask = Tint '?' '1;36'

    function Read-Answer([string]$Label, [string]$Default, [scriptblock]$Check) {
        # one line of text, already filled in; Enter accepts it
        $buf = $Default; $note = ''
        while ($true) {
            $hint = if ($buf -ceq $Default) { '  Enter to accept, or edit it' } else { '' }
            Put "`r$esc[2K  $ask $(Tint $Label 1)  $(Tint $buf 36)$(Tint $hint 90)"
            Put "`n`r$esc[2K$(if ($note) { '    ' + (Tint $note 33) })$esc[1A`r$esc[$(8 + $Label.Length + $buf.Length - 1)C"
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter') {
                $value = if ($buf.Trim()) { $buf.Trim() } else { $Default }
                $note = "$(& $Check $value)"
                if (-not $note) { Put "`r$esc[J  $(Tint $glyph.Ok 32) $(Tint $Label 1)  $(Tint $value 36)`n"; return $value }
                $buf = $value
            }
            elseif ($k.Key -eq 'Backspace') { if ($buf.Length) { $buf = $buf.Substring(0, $buf.Length - 1) }; $note = '' }
            elseif ($k.Key -eq 'Escape') { $buf = $Default; $note = '' }
            elseif (-not [char]::IsControl($k.KeyChar) -and $k.KeyChar -ne ' ' -and $buf.Length -lt 32) { $buf += $k.KeyChar; $note = '' }
        }
    }
    function Read-Choice([string]$Label, [object[]]$Options) {
        # a list; arrows (or j/k, or the number) move, Enter chooses
        $index = 0; $n = $Options.Count
        Put "$esc[?25l"
        try {
            Put "  $ask $(Tint $Label 1)  $(Tint 'arrows to move, Enter to choose' 90)`n"
            $first = $true
            while ($true) {
                if (-not $first) { Put "$esc[${n}A" }
                $first = $false
                $room = [Math]::Max(20, $(try { [Console]::WindowWidth } catch { 80 }) - 6)
                for ($i = 0; $i -lt $n; $i++) {
                    $text = "$($Options[$i].Text)"; $hint = "$($Options[$i].Hint)"
                    if ($text.Length -gt $room) { $text = $text.Substring(0, $room) }
                    if ($text.Length + 2 + $hint.Length -gt $room) { $hint = '' }
                    $line = if ($i -eq $index) { "  $(Tint $glyph.Ptr 36) $(Tint $text '1;36')" } else { "    $text" }
                    if ($hint) { $line += "  $(Tint $hint 90)" }
                    Put "`r$esc[2K$line`n"
                }
                $k = [Console]::ReadKey($true)
                if ($k.Key -eq 'Enter') { break }
                elseif ($k.Key -in 'UpArrow', 'K') { $index = ($index + $n - 1) % $n }
                elseif ($k.Key -in 'DownArrow', 'J', 'Tab') { $index = ($index + 1) % $n }
                elseif ($k.KeyChar -match '^[1-9]$' -and [int]"$($k.KeyChar)" -le $n) { $index = [int]"$($k.KeyChar)" - 1 }
            }
            Put "$esc[$($n + 1)A`r$esc[J  $(Tint $glyph.Ok 32) $(Tint $Label 1)  $(Tint $Options[$index].Short 36)`n"
        }
        finally { Put "$esc[?25h" }
        $index
    }
    function Read-Chord([string]$Label, [string]$Default, [string]$Taken, [hashtable]$Bound) {
        # the user presses the keys they want; Enter keeps the suggestion
        $note = ''
        Put "$esc[?25l"
        try {
            while ($true) {
                Put "`r$esc[2K  $ask $(Tint $Label 1)  $(Tint "press the keys, or Enter for $(Show-Key $Default)" 90)"
                Put "`n`r$esc[2K$(if ($note) { '    ' + (Tint $note 33) })$esc[1A`r"
                $k = [Console]::ReadKey($true)
                $chord = $null
                if ($k.Key -eq 'Enter' -and -not $k.Modifiers) { $chord = $Default }
                else {
                    $keyName = "$($k.Key)"
                    $part = if ($keyName -match '^[A-Z]$') { $keyName.ToLowerInvariant() } elseif ($keyName -match '^D([0-9])$') { $Matches[1] } elseif ($keyName -match '^F([1-9]|1[0-9]|2[0-4])$') { $keyName } else { $null }
                    $mods = @()
                    if ($k.Modifiers -band [ConsoleModifiers]::Control) { $mods += 'Ctrl' }
                    if ($k.Modifiers -band [ConsoleModifiers]::Alt) { $mods += 'Alt' }
                    if ($k.Modifiers -band [ConsoleModifiers]::Shift) { $mods += 'Shift' }
                    if ($part -and ($part -like 'F*' -or $mods -contains 'Ctrl' -or $mods -contains 'Alt')) {
                        $chord = & $module { ConvertTo-ClChord $args[0] } ((@($mods) + $part) -join '+')
                    }
                    if (-not $chord) { $note = 'Hold Ctrl or Alt and press a letter or a digit, or press a function key.'; continue }
                }
                if ($chord -ceq $Taken) { $note = "$(Show-Key $chord) is the other shortcut. Press different keys."; continue }
                if ($Bound.ContainsKey($chord) -and $Bound[$chord] -notlike 'ClipOut*') { $note = "$(Show-Key $chord) already runs $($Bound[$chord]) in PowerShell. Press different keys."; continue }
                Put "`r$esc[J  $(Tint $glyph.Ok 32) $(Tint $Label 1)  $(Tint (Show-Key $chord) 36)`n"
                return $chord
            }
        }
        finally { Put "$esc[?25h" }
    }

    $terminal = $false
    try { $terminal = $Host.Name -eq 'ConsoleHost' -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected } catch { }
    $wizard = $module -and $terminal -and -not $Yes -and ($Configure -or -not $hadConfig)
    try {
        if ($Shortcuts -and $module) {
            switch -Regex ($Shortcuts.Trim()) {
                '^(default|defaults|on)$' { Set-ClipOutKey -Default | Out-Null; break }
                '^(none|off|no|disable|disabled)$' { Set-ClipOutKey -Disable | Out-Null; break }
                default {
                    $pair = @($Shortcuts -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
                    if ($pair.Count -ne 2) { throw "-Shortcuts takes Default, None, or two keys such as 'Ctrl+g,Alt+g' (got '$Shortcuts')." }
                    Set-ClipOutKey -Last $pair[0] -All $pair[1] | Out-Null
                }
            }
        }
    }
    catch { Write-Host "  The shortcuts were left as they are: $($_.Exception.Message)" -ForegroundColor Yellow }
    if ($wizard -and (-not $CommandName -or -not $Shortcuts)) {
        try {
            Write-Host ''
            if (-not $CommandName) {
                $current = try { Get-ClipboardOutputCommand } catch { 'cot' }
                $picked = Read-Answer 'Command name' $current {
                    param($value)
                    & $module {
                        param($v)
                        $problem = Test-ClCommandName $v
                        if ($problem) { return $problem }
                        if ((Get-Command -Module ClipOut -ErrorAction Ignore).Name -contains $v) { return "'$v' is one of ClipOut's own commands." }
                        $conflicts = @(Get-ClCommandConflict $v)
                        if ($conflicts) { return "'$v' already exists here ($($conflicts[0])). Pick another name." }
                    } $value
                }
                if ($picked -cne $current) { Set-ClipboardOutputCommand -Name $picked 6>$null | Out-Null }
            }
            if (-not $Shortcuts) {
                $defaults = & $module { $script:ClKeyDefaults }
                $choice = Read-Choice 'Keyboard shortcuts' @(
                    @{ Text = "Use $(Show-Key $defaults.Last) and $(Show-Key $defaults.All)"; Hint = 'last output / everything'; Short = "$(Show-Key $defaults.Last) copies the last output, $(Show-Key $defaults.All) copies everything" }
                    @{ Text = 'Choose my own keys'; Hint = ''; Short = 'my own keys' }
                    @{ Text = 'No shortcuts'; Hint = 'only the command'; Short = 'none' }
                )
                if ($choice -eq 0) { Set-ClipOutKey -Default | Out-Null }
                elseif ($choice -eq 2) { Set-ClipOutKey -Disable | Out-Null }
                else {
                    $bound = [hashtable]::new([StringComparer]::Ordinal)
                    try { foreach ($h in Get-PSReadLineKeyHandler -Bound) { $bound[$h.Key] = $h.Function } } catch { }
                    $keyLast = Read-Chord 'Copy the last output' $defaults.Last '' $bound
                    $suggest = if ($keyLast -cne $defaults.All) { $defaults.All } else { $defaults.Last }
                    $keyAll = Read-Chord 'Copy everything' $suggest $keyLast $bound
                    Set-ClipOutKey -Last $keyLast -All $keyAll | Out-Null
                }
            }
            Write-Host ''
        }
        catch { Write-Host "`n  That answer could not be saved: $($_.Exception.Message)" -ForegroundColor Yellow }
    }
    $name = try { Get-ClipboardOutputCommand } catch { 'cot' }

    if ($IsWindows) {
        $policy = Get-ExecutionPolicy
        if ($policy -in 'Restricted', 'AllSigned') {
            Write-Host "  Your execution policy is $policy, so PowerShell will refuse to load the profile and the module." -ForegroundColor Yellow
            Write-Host '  To allow local scripts for your account:  Set-ExecutionPolicy -Scope CurrentUser RemoteSigned' -ForegroundColor Yellow
        }
    }

    Write-Host "ClipOut $newVersion is installed." -ForegroundColor Green
    if ($ready) { Say "  It is active in this window. Run a command, then type: $name" }
    else { Say "  Open a new PowerShell window, run a command, then type: $name" }
    if ($ready -and $engine -ne 'Pty') { Say '  New windows run inside the terminal recorder; this window uses the transcript engine until you close it.' }
    Say "  Everything so far: $name all"
    if ($module) { Show-Shortcuts }
    Say '  Change the name or the keys later: Set-ClipboardOutputCommand, Set-ClipOutKey'
    return $true
}

# As a script file, report failure through the exit code. Under `irm | iex` there is
# no script file, and exiting would close the user's window.
if (-not $script:ClInstallOk -and $MyInvocation.MyCommand.Path) { exit 1 }
