<#
.SYNOPSIS
    Installs or updates ClipLast for the current user.

.DESCRIPTION
    One line:

        irm https://raw.githubusercontent.com/4i8/ClipLast/main/install.ps1 | iex

    With options:

        & ([scriptblock]::Create((irm https://raw.githubusercontent.com/4i8/ClipLast/main/install.ps1))) -CommandName copyout

    What it does:
      1. checks PowerShell and PSReadLine,
      2. downloads the module files and verifies them,
      3. copies them to your user module folder (replacing an older ClipLast),
      4. puts one marked block at the top of your PowerShell profile (moving an existing
         ClipLast entry there); nothing else in the profile is changed.

    Running it again updates the module and leaves the profile and your settings alone.

.PARAMETER CommandName
    Name of the clipboard command (default: keep the current one, initially "cl").
.PARAMETER Repository
    GitHub "owner/name" to download from.
.PARAMETER Branch
    Branch or tag to download from.
.PARAMETER Source
    Install from a local checkout (the folder that contains src/ClipLast) instead of downloading.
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
    [string]$CommandName = $env:CLIPLAST_COMMAND,
    [string]$Repository = $(if ($env:CLIPLAST_REPOSITORY) { $env:CLIPLAST_REPOSITORY } else { '4i8/ClipLast' }),
    [string]$Branch = $(if ($env:CLIPLAST_BRANCH) { $env:CLIPLAST_BRANCH } else { 'main' }),
    [string]$Source,
    [string]$BaseUrl = $env:CLIPLAST_BASE_URL,
    [string]$ModuleRoot,
    [string]$ProfilePath,
    [switch]$NoProfile
)

$script:ClInstallOk = & {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $moduleFiles = @('ClipLast.psd1', 'ClipLast.psm1', 'Config.ps1', 'Pty.ps1', 'Capture.ps1', 'Output.ps1', 'Commands.ps1', 'ClipLast.Native.cs')
    $beginMark = '# >>> ClipLast >>>'
    $endMark = '# <<< ClipLast <<<'

    function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }
    function Fail([string]$Text) {
        Write-Host "ClipLast was not installed: $Text" -ForegroundColor Red
        return $false
    }

    Say 'Installing ClipLast...' Cyan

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
    $target = Join-Path $ModuleRoot 'ClipLast'
    if (-not $ProfilePath) {
        $ProfilePath = Join-Path (Split-Path -Parent $PROFILE.CurrentUserAllHosts) 'Microsoft.PowerShell_profile.ps1'
    }

    # --- fetch into a staging folder ----------------------------------------------
    $stage = Join-Path ([IO.Path]::GetTempPath()) "ClipLast-install-$PID-$([Guid]::NewGuid().ToString('N').Substring(0, 8))"
    [void][IO.Directory]::CreateDirectory($stage)
    try {
        if (-not $Source -and -not $BaseUrl -and $PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'src/ClipLast/ClipLast.psd1'))) {
            $Source = $PSScriptRoot      # running from a checkout
        }
        if ($Source) {
            Say "  Source: $Source"
            foreach ($f in $moduleFiles) {
                $from = Join-Path $Source "src/ClipLast/$f"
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
            $downloads = @($moduleFiles | ForEach-Object { @{ Url = "$BaseUrl/src/ClipLast/$_"; File = $_ } })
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
                if ((Get-Content -LiteralPath $path -Raw) -notmatch 'namespace ClipLast') { return (Fail "$f is not the expected source file (download damaged?).") }
                continue
            }
            $tokens = $null; $errors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
            if ($errors.Count) { return (Fail "$f is not valid PowerShell (download damaged?): $($errors[0].Message)") }
        }
        $newVersion = (Import-PowerShellDataFile -LiteralPath (Join-Path $stage 'ClipLast.psd1')).ModuleVersion

        # --- install / update ------------------------------------------------------
        $oldVersion = $null
        $oldManifest = Join-Path $target 'ClipLast.psd1'
        if (Test-Path -LiteralPath $oldManifest) {
            try { $oldVersion = (Import-PowerShellDataFile -LiteralPath $oldManifest).ModuleVersion } catch { $oldVersion = 'unknown' }
        }
        elseif (Test-Path -LiteralPath (Join-Path $target 'ClipLast.psm1')) {
            $oldVersion = 'pre-release'
        }
        [void][IO.Directory]::CreateDirectory($target)
        foreach ($f in @($moduleFiles) + 'uninstall.ps1') {
            Copy-Item -LiteralPath (Join-Path $stage $f) -Destination (Join-Path $target $f) -Force
            if ($IsWindows) { Unblock-File -LiteralPath (Join-Path $target $f) -ErrorAction Ignore }
        }
        if ($oldVersion) { Say "  Module updated ($oldVersion -> $newVersion): $target" }
        else { Say "  Module installed ($newVersion): $target" }
    }
    catch {
        return (Fail $_.Exception.Message)
    }
    finally {
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction Ignore
    }

    # --- profile ---------------------------------------------------------------------
    $onModulePath = @($env:PSModulePath -split [IO.Path]::PathSeparator | ForEach-Object { $_.TrimEnd('\', '/') }) -contains $ModuleRoot.TrimEnd('\', '/')
    $importLine = if ($onModulePath) { 'Import-Module ClipLast' } else { "Import-Module '$($target -replace "'", "''")'" }
    if ($NoProfile) {
        Say "  Profile not touched (-NoProfile). To load ClipLast yourself: $importLine"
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
            $rest = [regex]::Replace($rest, "(?m)^[ \t]*Import-Module[ \t]+ClipLast[ \t]*(#[^\r\n]*)?(\r?\n|$)", '')
            # `using` statements and #requires must stay first in a script
            $head = [regex]::Match($rest, '\A(?:[ \t]*(?:using[ \t][^\r\n]*|#requires[^\r\n]*)?\r?\n)*[ \t]*(?:using[ \t][^\r\n]*|#requires[^\r\n]*)(?:\r?\n|\z)', 'IgnoreCase')
            $at = if ($head.Success) { $head.Length } else { 0 }
            $lead = $rest.Substring(0, $at)
            if ($lead -and -not $lead.EndsWith("`n")) { $lead += $nl }
            $newText = $lead + $block + $rest.Substring($at)
            if ($newText -ceq $text) {
                Say "  Profile already loads ClipLast: $ProfilePath"
            }
            else {
                if ($text) { Copy-Item -LiteralPath $ProfilePath -Destination "$ProfilePath.cliplast-backup" -Force }
                [void][IO.Directory]::CreateDirectory((Split-Path -Parent $ProfilePath))
                [IO.File]::WriteAllText($ProfilePath, $newText, [Text.UTF8Encoding]::new($bom))
                if ($text -match "$b|(?m)^[ \t]*Import-Module[ \t]+ClipLast\b") { Say "  Profile updated (ClipLast entry moved to the top): $ProfilePath" }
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
        Remove-Module ClipLast -Force -ErrorAction Ignore
        Import-Module (Join-Path $target 'ClipLast.psd1') -Global -Force
        if ($CommandName) { Set-ClipboardOutputCommand -Name $CommandName | Out-Null }
        $ready = (Get-ClState).Active
        $engine = (Get-ClState).Engine
        # build the recorder's helper now, so the first new window does not have to
        try { & (Get-Module ClipLast) { Import-ClNative }; $recorder = $true }
        catch { $recorder = $false; Write-Host "  The terminal recorder could not be built ($($_.Exception.Message)); the transcript engine will be used." -ForegroundColor Yellow }
    }
    catch {
        Write-Host "  The module was installed but reported a problem: $($_.Exception.Message)" -ForegroundColor Yellow
    }
    $name = try { Get-ClipboardOutputCommand } catch { 'cl' }

    if ($IsWindows) {
        $policy = Get-ExecutionPolicy
        if ($policy -in 'Restricted', 'AllSigned') {
            Write-Host "  Your execution policy is $policy, so PowerShell will refuse to load the profile and the module." -ForegroundColor Yellow
            Write-Host '  To allow local scripts for your account:  Set-ExecutionPolicy -Scope CurrentUser RemoteSigned' -ForegroundColor Yellow
        }
    }

    Write-Host "ClipLast $newVersion is installed." -ForegroundColor Green
    if ($ready) { Say "  It is active in this window. Run a command, then type: $name" }
    else { Say "  Open a new PowerShell window, run a command, then type: $name" }
    if ($ready -and $engine -ne 'Pty') { Say '  New windows run inside the terminal recorder; this window uses the transcript engine until you close it.' }
    Say "  Everything so far: $name all        Rename: Set-ClipboardOutputCommand -Name <name>"
    return $true
}

# As a script file, report failure through the exit code. Under `irm | iex` there is
# no script file, and exiting would close the user's window.
if (-not $script:ClInstallOk -and $MyInvocation.MyCommand.Path) { exit 1 }
