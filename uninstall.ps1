<#
.SYNOPSIS
    Removes ClipOut for the current user.

.DESCRIPTION
    One line:

        irm https://raw.githubusercontent.com/4i8/ClipOut/main/uninstall.ps1 | iex

    Or, from an installed copy:

        & (Join-Path (Get-Module ClipOut -ListAvailable)[0].ModuleBase 'uninstall.ps1')

    Removes the marked block from the profile (and a bare "Import-Module ClipOut"
    line from a manual install), the module folder, the settings and the session
    transcripts. Nothing else in the profile is changed.

.PARAMETER KeepSettings
    Keep config.json (the chosen command name and history limit).
.PARAMETER ModuleRoot
    Modules folder ClipOut was installed into, if not the default.
.PARAMETER ProfilePath
    Profile to clean, if not the default.
#>
[CmdletBinding()]
param(
    [switch]$KeepSettings,
    [string]$ModuleRoot,
    [string]$ProfilePath
)

$script:ClUninstallOk = & {
    $ErrorActionPreference = 'Stop'
    $beginMark = '# >>> ClipOut >>>'
    $endMark = '# <<< ClipOut <<<'
    function Say([string]$Text, [string]$Color = 'Gray') { Write-Host $Text -ForegroundColor $Color }

    Say 'Removing ClipOut...' Cyan
    $problems = 0

    if (-not $ModuleRoot) {
        $ModuleRoot = if ($IsWindows) {
            Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'PowerShell\Modules'
        }
        else {
            $data = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local/share' }
            Join-Path $data 'powershell/Modules'
        }
    }
    if (-not $ProfilePath) {
        $ProfilePath = Join-Path (Split-Path -Parent $PROFILE.CurrentUserAllHosts) 'Microsoft.PowerShell_profile.ps1'
    }

    # --- profile ---------------------------------------------------------------
    try {
        if (Test-Path -LiteralPath $ProfilePath) {
            $bytes = [IO.File]::ReadAllBytes($ProfilePath)
            $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            $text = [IO.File]::ReadAllText($ProfilePath)
            $b = [regex]::Escape($beginMark); $e = [regex]::Escape($endMark)
            # the block and its own line break; everything around it stays as it is
            $new = [regex]::Replace($text, "[ \t]*$b[\s\S]*?$e[ \t]*(\r?\n|$)", '')
            # a bare line from the manual instructions
            $new = [regex]::Replace($new, "(?m)^[ \t]*Import-Module[ \t]+ClipOut[ \t]*(#[^\r\n]*)?(\r?\n|$)", '')
            if ($new -ne $text) {
                Copy-Item -LiteralPath $ProfilePath -Destination "$ProfilePath.clipout-backup" -Force
                [IO.File]::WriteAllText($ProfilePath, $new, [Text.UTF8Encoding]::new($bom))
                Say "  Profile cleaned: $ProfilePath"
            }
            else {
                Say "  Profile has no ClipOut entry: $ProfilePath"
            }
        }
        else {
            Say '  No profile file.'
        }
    }
    catch {
        $problems++
        Write-Host "  Could not clean the profile ($($_.Exception.Message)). Remove the ClipOut lines from $ProfilePath yourself." -ForegroundColor Yellow
    }

    # --- this session -------------------------------------------------------------
    $configDir = $null; $dataDir = $null
    $loaded = Get-Module ClipOut
    if ($loaded) {
        try { $configDir = & $loaded { Get-ClConfigDir }; $dataDir = & $loaded { Get-ClDataDir } } catch { }
        Remove-Module ClipOut -Force -ErrorAction Ignore
        Say '  Unloaded from this window.'
    }
    if (-not $configDir) {
        $configDir = if ($env:CLIPOUT_CONFIG_DIR) { $env:CLIPOUT_CONFIG_DIR }
        elseif ($IsWindows) { Join-Path $env:APPDATA 'ClipOut' }
        else { Join-Path $(if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }) 'ClipOut' }
    }
    if (-not $dataDir) {
        $dataDir = if ($env:CLIPOUT_DATA_DIR) { $env:CLIPOUT_DATA_DIR }
        elseif ($IsWindows) { Join-Path $env:LOCALAPPDATA 'ClipOut' }
        else { Join-Path ([IO.Path]::GetTempPath()) "ClipOut-$([Environment]::UserName)" }
    }

    # --- files ----------------------------------------------------------------------
    $target = Join-Path $ModuleRoot 'ClipOut'
    try {
        if (Test-Path -LiteralPath $target) {
            # only ever delete a folder that really is this module
            if ((Test-Path -LiteralPath (Join-Path $target 'ClipOut.psm1'))) {
                Remove-Item -LiteralPath $target -Recurse -Force
                Say "  Module removed: $target"
            }
            else {
                $problems++
                Write-Host "  $target does not look like ClipOut; left alone." -ForegroundColor Yellow
            }
        }
        else {
            Say "  Module folder not found: $target"
        }
    }
    catch {
        $problems++
        Write-Host "  Could not remove $target ($($_.Exception.Message))." -ForegroundColor Yellow
    }

    if ($KeepSettings) {
        Say "  Settings kept: $configDir"
    }
    elseif (Test-Path -LiteralPath (Join-Path $configDir 'config.json')) {
        try {
            Remove-Item -LiteralPath (Join-Path $configDir 'config.json') -Force
            if (-not (Get-ChildItem -LiteralPath $configDir -Force)) { Remove-Item -LiteralPath $configDir -Force }
            Say '  Settings removed.'
        }
        catch { $problems++; Write-Host "  Could not remove settings in $configDir." -ForegroundColor Yellow }
    }

    if (Test-Path -LiteralPath $dataDir) {
        # a transcript that belongs to a PowerShell window which is still open is left alone
        $left = 0
        foreach ($f in Get-ChildItem -LiteralPath $dataDir -File -Force) {
            if ($f.Name -match '^session-(\d+)\.log$' -and [int]$Matches[1] -ne $PID -and
                (Get-Process -Id ([int]$Matches[1]) -ErrorAction Ignore)) { $left++; continue }
            # an open window (this one included) still reads its error-view file whenever it imports a module
            if ($f.Name -match '^ErrorView-(\d+)\.format\.ps1xml$' -and (Get-Process -Id ([int]$Matches[1]) -ErrorAction Ignore)) { $left++; continue }
            try { Remove-Item -LiteralPath $f.FullName -Force } catch { $left++ }
        }
        if ($left) { Say "  $left file(s) are in use by open PowerShell windows: delete $dataDir after closing them." Yellow }
        else { Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction Ignore; Say '  Session transcripts removed.' }
    }

    if ($problems) {
        Write-Host "ClipOut was removed with $problems warning(s), see above." -ForegroundColor Yellow
        return $false
    }
    Write-Host 'ClipOut is uninstalled.' -ForegroundColor Green
    Say '  Other PowerShell windows that are already open keep it until you close them.'
    return $true
}

if (-not $script:ClUninstallOk -and $MyInvocation.MyCommand.Path) { exit 1 }
