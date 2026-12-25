# Installer / uninstaller tests. Everything happens in a throw-away folder:
# the real profile, module folder and settings are never touched.
#   pwsh -NoProfile -File tests/Install.Tests.ps1
# Plain PowerShell (no Pester), exit code 1 on failure.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$pwsh = (Get-Process -Id $PID).Path
$box = Join-Path ([IO.Path]::GetTempPath()) "clipout-install-$PID"
Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction Ignore
$mods = Join-Path $box 'Modules'
$prof = Join-Path $box 'profile dir/Microsoft.PowerShell_profile.ps1'
$env:CLIPOUT_CONFIG_DIR = Join-Path $box 'config'
$env:CLIPOUT_DATA_DIR = Join-Path $box 'data'
$env:CLIPLAST_CONFIG_DIR = Join-Path $box 'old-config'      # the earlier name; never the real folders
$env:CLIPLAST_DATA_DIR = Join-Path $box 'old-data'
$env:NO_PROXY = '127.0.0.1,localhost'; $env:no_proxy = $env:NO_PROXY
$env:POWERSHELL_TELEMETRY_OPTOUT = '1'
$target = Join-Path $mods 'ClipOut'
[void](New-Item -ItemType Directory -Path (Split-Path $prof) -Force)

$script:pass = 0; $script:fail = 0; $script:skip = 0
function It([string]$Name, [scriptblock]$Test) {
    try {
        $r = & $Test
        if ($r -is [bool] -and -not $r) { throw 'returned $false' }
        $script:pass++; Write-Host "PASS  $Name" -ForegroundColor Green
    }
    catch {
        $script:fail++; Write-Host "FAIL  $Name`n        $($_.Exception.Message)" -ForegroundColor Red
    }
}
function Run([string]$Script, [string[]]$Arguments) {
    # a clean child process per step, like a user running the script
    $out = & $pwsh -NoProfile -NoLogo -File $Script @Arguments 2>&1 | Out-String
    [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
}
function Install([string[]]$Extra) { Run (Join-Path $root 'install.ps1') (@('-Source', $root, '-ModuleRoot', $mods, '-ProfilePath', $prof) + $Extra) }
function Uninstall([string[]]$Extra) { Run (Join-Path $target 'uninstall.ps1') (@('-ModuleRoot', $mods, '-ProfilePath', $prof) + $Extra) }
function Bytes([string]$Path) { [Convert]::ToBase64String([IO.File]::ReadAllBytes($Path)) }
function Session([string]$Command) {
    # a brand-new PowerShell that loads the sandbox profile, as a new window would
    (& $pwsh -NoProfile -NoLogo -Command ". '$prof'; $Command" 2>&1 | Out-String).Trim()
}

# A realistic existing profile: BOM, CRLF, non-ASCII text, unrelated configuration.
$original = "# my profile - ملف التعريف`r`nSet-Alias ll Get-ChildItem`r`n`$env:MY_SETTING = 'keep me'`r`nfunction hello { 'hi' }`r`n"
[IO.File]::WriteAllText($prof, $original, [Text.UTF8Encoding]::new($true))
$originalBytes = Bytes $prof

# --- 1. fresh install -------------------------------------------------------------------
$r = Install
It 'fresh install succeeds' { $r.Code -eq 0 -and $r.Out -match 'ClipOut \d+\.\d+\.\d+ is installed' -and $r.Out -match 'Module installed' }
It 'the installer builds the recorder helper ahead of time' { @(Get-ChildItem (Join-Path $env:CLIPOUT_DATA_DIR 'bin') -Filter 'ClipOut.Native.*.dll').Count -eq 1 }
It 'all module files and the uninstaller are in place' {
    $want = (Get-ChildItem (Join-Path $root 'src/ClipOut') -File).Name + 'uninstall.ps1' | Sort-Object
    ((Get-ChildItem $target -File).Name | Sort-Object) -join ',' -ceq ($want -join ',')
}
It 'profile keeps every original byte and gains exactly one marked block, at the top' {
    $now = [IO.File]::ReadAllText($prof)
    $now.EndsWith($original) -and $now.StartsWith('# >>> ClipOut >>>') -and ([regex]::Matches($now, '# >>> ClipOut >>>')).Count -eq 1 -and
    ([regex]::Matches($now, 'Import-Module')).Count -eq 1 -and $now -notmatch "(?<!`r)`n" -and
    ([IO.File]::ReadAllBytes($prof)[0] -eq 0xEF)
}
It 'a backup of the profile was written before changing it' { (Bytes "$prof.clipout-backup") -ceq $originalBytes }
It 'clean new session: profile loads, unrelated settings intact, command exists' {
    (Session "`"`$env:MY_SETTING|`$(hello)|`$((Get-Alias ll).Definition)|`$(Get-ClipboardOutputCommand)|`$((Get-Alias cot).Definition)`"") -ceq 'keep me|hi|Get-ChildItem|cot|Copy-LastOutput'
}

# --- 2. repeated install ------------------------------------------------------------------
$before = Bytes $prof
$r = Install
It 'second install succeeds and reports an update' { $r.Code -eq 0 -and $r.Out -match 'Module updated' -and $r.Out -match 'Profile already loads ClipOut' }
It 'second install leaves the profile byte-for-byte unchanged (no duplicate entry)' { (Bytes $prof) -ceq $before }
$r = Install; $r = Install
It 'fourth install: still one entry' { ([regex]::Matches([IO.File]::ReadAllText($prof), 'Import-Module')).Count -eq 1 }

# --- 3. update from an older version ----------------------------------------------------------
$psd = Join-Path $target 'ClipOut.psd1'
(Get-Content $psd -Raw) -replace "ModuleVersion\s*=\s*'[^']+'", "ModuleVersion        = '0.0.1'" | Set-Content $psd
Set-Content (Join-Path $target 'Commands.ps1') '# stale file from an old version'
$r = Install
It 'update replaces old files and names both versions' {
    $r.Code -eq 0 -and $r.Out -match 'Module updated \(0\.0\.1 -> \d+\.\d+\.\d+\)' -and
    (Bytes (Join-Path $target 'Commands.ps1')) -ceq (Bytes (Join-Path $root 'src/ClipOut/Commands.ps1'))
}

# --- 4. command customization ---------------------------------------------------------------------
$r = Install @('-CommandName', 'copyout')
It 'install -CommandName sets the command' { $r.Code -eq 0 -and $r.Out -match 'type: copyout' }
It 'new session uses the chosen command; the default alias is gone' {
    (Session "`"`$(Get-ClipboardOutputCommand)|`$([bool](Get-Alias cot -ErrorAction Ignore))`"") -ceq 'copyout|False'
}
$r = Install
It 'updating keeps the chosen command' { (Session 'Get-ClipboardOutputCommand') -ceq 'copyout' }
It 'changing it from a session persists to the next session' {
    $null = Session 'Set-ClipboardOutputCommand -Name c'
    (Session 'Get-ClipboardOutputCommand') -ceq 'c'
}
$r = Install @('-CommandName', 'bad name')
It 'install with an invalid -CommandName still installs, warns, keeps the old name' {
    $r.Out -match 'cannot be used as a command name' -and (Session 'Get-ClipboardOutputCommand') -ceq 'c'
}

# --- 5. uninstall ---------------------------------------------------------------------------------
$r = Uninstall
It 'uninstall succeeds' { $r.Code -eq 0 -and $r.Out -match 'ClipOut is uninstalled' }
It 'uninstall restores the profile to its original bytes' { (Bytes $prof) -ceq $originalBytes }
It 'uninstall removes the module folder and the settings' { -not (Test-Path $target) -and -not (Test-Path (Join-Path $env:CLIPOUT_CONFIG_DIR 'config.json')) }
It 'clean new session after uninstall: profile still works, no ClipOut' {
    (Session "`"`$env:MY_SETTING|`$(hello)|`$([bool](Get-Command Copy-LastOutput -ErrorAction Ignore))`"") -ceq 'keep me|hi|False'
}

# --- 6. reinstall, uninstall keeping settings --------------------------------------------------------
$r = Install @('-CommandName', 'copyout')
It 'reinstall after uninstall works' { $r.Code -eq 0 -and (Session 'Get-ClipboardOutputCommand') -ceq 'copyout' }
$r = Uninstall @('-KeepSettings')
It 'uninstall -KeepSettings keeps config.json' { $r.Code -eq 0 -and (Test-Path (Join-Path $env:CLIPOUT_CONFIG_DIR 'config.json')) -and (Bytes $prof) -ceq $originalBytes }
$r = Install
It 'reinstall picks the kept settings up' { (Session 'Get-ClipboardOutputCommand') -ceq 'copyout' }
$null = Uninstall

# --- 7. profile variants ------------------------------------------------------------------------------
Remove-Item $prof, "$prof.clipout-backup" -Force -ErrorAction Ignore
$r = Install
It 'no profile file: one is created with only the block' {
    $t = [IO.File]::ReadAllText($prof)
    $r.Code -eq 0 -and $t.TrimEnd() -match '^# >>> ClipOut >>>\r?\nImport-Module [^\r\n]+\r?\n# <<< ClipOut <<<$'
}
$r = Uninstall
It 'uninstall then leaves that profile empty' { [IO.File]::ReadAllText($prof).Trim() -eq '' }

$noNewline = "Set-Alias ll Get-ChildItem`n# last line without newline"
[IO.File]::WriteAllText($prof, $noNewline, [Text.UTF8Encoding]::new($false))
$null = Install; $r = Uninstall
It 'LF profile without trailing newline: content preserved, no BOM added, LF kept' {
    $t = [IO.File]::ReadAllText($prof)
    $t.TrimEnd("`n") -ceq $noNewline -and $t -notmatch "`r" -and [IO.File]::ReadAllBytes($prof)[0] -ne 0xEF
}

# The manual install from the first version: a bare import line and a lone ClipOut.psm1.
$manual = "Set-Alias ll Get-ChildItem`r`nImport-Module ClipOut`r`n`$after = 1`r`n"
[IO.File]::WriteAllText($prof, $manual, [Text.UTF8Encoding]::new($false))
[void](New-Item -ItemType Directory $target -Force); Set-Content (Join-Path $target 'ClipOut.psm1') '# old single-file version'
$r = Install
It 'upgrading a manual install turns its import line into the block at the top, nothing else changes' {
    $t = [IO.File]::ReadAllText($prof)
    $r.Code -eq 0 -and $r.Out -match 'pre-release ->' -and $r.Out -match 'moved to the top' -and
    $t.StartsWith('# >>> ClipOut >>>') -and $t.EndsWith("Set-Alias ll Get-ChildItem`r`n`$after = 1`r`n") -and ([regex]::Matches($t, 'Import-Module')).Count -eq 1
}
$r = Uninstall
It 'uninstall then leaves only the user''s own lines' { [IO.File]::ReadAllText($prof) -ceq "Set-Alias ll Get-ChildItem`r`n`$after = 1`r`n" }

$usingProfile = "using namespace System.Text`n#Requires -Version 7`n`n[StringBuilder]::new('ok').ToString()`n"
[IO.File]::WriteAllText($prof, $usingProfile, [Text.UTF8Encoding]::new($false))
$r = Install
It 'a profile that starts with `using` / #requires keeps them first and still runs' {
    $t = [IO.File]::ReadAllText($prof)
    $t.StartsWith("using namespace System.Text`n#Requires -Version 7`n# >>> ClipOut >>>") -and (Session '$null') -eq 'ok'
}
$r = Uninstall
It '...and uninstall restores it exactly' { [IO.File]::ReadAllText($prof) -ceq $usingProfile }

$tricky = "# Import-Module ClipOut is mentioned in a comment only`r`nImport-Module ClipOutHelper`r`n"
[IO.File]::WriteAllText($prof, $tricky, [Text.UTF8Encoding]::new($false))
$null = Install; $r = Uninstall
It 'look-alike lines (comment, other module name) survive install + uninstall' { [IO.File]::ReadAllText($prof) -ceq $tricky }

[IO.File]::WriteAllText($prof, $original + "# >>> ClipOut >>>`r`nImport-Module ClipOut`r`n# <<< ClipOut <<<`r`n", [Text.UTF8Encoding]::new($true))
$r = Install
It 'a block left at the end by an older installer is moved to the top' {
    $t = [IO.File]::ReadAllText($prof)
    $r.Out -match 'moved to the top' -and $t.StartsWith('# >>> ClipOut >>>') -and $t.EndsWith($original) -and ([regex]::Matches($t, '>>> ClipOut')).Count -eq 1
}
$r = Uninstall
It '...and uninstall still restores the original bytes' { (Bytes $prof) -ceq $originalBytes }

[IO.File]::WriteAllText($prof, $original, [Text.UTF8Encoding]::new($true))
$r = Install @('-NoProfile')
It '-NoProfile installs without touching the profile' { $r.Code -eq 0 -and (Bytes $prof) -ceq $originalBytes -and (Test-Path $target) }
$null = Uninstall

# --- 7b. questions, shortcuts ------------------------------------------------------------------------------
$keysNow = "(Get-ClipOutKey).Key -join ','"
$r = Install
It 'without a terminal the installer asks nothing and uses the defaults' {
    $r.Code -eq 0 -and $r.Out -notmatch 'Command name' -and $r.Out -match 'Shortcuts: Alt\+C copies the last output, Alt\+O copies everything'
}
It '...the defaults: command cot, Alt+c / Alt+o' { (Session "(Get-ClipboardOutputCommand) + ' ' + ($keysNow)") -ceq 'cot Alt+c,Alt+o' }
$r = Install @('-Shortcuts', 'ctrl+g, alt+g')
It 'install -Shortcuts with two keys sets them' { $r.Code -eq 0 -and $r.Out -match 'Shortcuts: Ctrl\+G copies the last output, Alt\+G copies everything' -and (Session $keysNow) -ceq 'Ctrl+g,Alt+g' }
$r = Install
It 'updating keeps the chosen keys' { $r.Code -eq 0 -and (Session $keysNow) -ceq 'Ctrl+g,Alt+g' }
$r = Install @('-Shortcuts', 'None')
It 'install -Shortcuts None switches them off' { $r.Code -eq 0 -and $r.Out -match 'Shortcuts are off' -and (Session '(Get-ClipOutKey)[0].Note') -match 'switched off' }
$r = Install @('-Shortcuts', 'Default')
It 'install -Shortcuts Default restores Alt+c / Alt+o' { $r.Code -eq 0 -and (Session $keysNow) -ceq 'Alt+c,Alt+o' }
$r = Install @('-Shortcuts', 'banana')
It 'install with invalid -Shortcuts still installs, warns, keeps the keys' {
    $r.Code -eq 0 -and $r.Out -match 'The shortcuts were left as they are' -and (Session $keysNow) -ceq 'Alt+c,Alt+o'
}
$r = Install @('-Yes', '-Configure')
It '-Yes never asks, even with -Configure' { $r.Code -eq 0 -and $r.Out -notmatch 'Command name' }
$r = Install @('-Variable', 'out')
It 'install -Variable sets the name' { $r.Code -eq 0 -and $r.Out -match 'Variable: \$out holds the last output' -and (Session '(Get-ClipOutVariable).Variable') -ceq '$out' }
$r = Install
It 'updating keeps the chosen variable' { $r.Code -eq 0 -and (Session '(Get-ClipOutVariable).Variable') -ceq '$out' }
$r = Install @('-Variable', 'None')
It 'install -Variable None switches it off' { $r.Code -eq 0 -and $r.Out -match 'The last-output variable is off' -and (Session '(Get-ClipOutVariable).Note') -match 'switched off' }
$r = Install @('-Variable', 'Default')
It 'install -Variable Default restores $__' { $r.Code -eq 0 -and (Session '(Get-ClipOutVariable).Variable') -ceq '$__' }
$r = Install @('-Variable', 'PID')
It 'install with an invalid -Variable still installs, warns, keeps the variable' { $r.Code -eq 0 -and $r.Out -match 'The variable was left as it is' -and (Session '(Get-ClipOutVariable).Variable') -ceq '$__' }
$null = Uninstall

# --- 7c. replacing ClipLast, the earlier name -------------------------------------------------------------------
$oldMod = Join-Path $mods 'ClipLast'
[void](New-Item -ItemType Directory -Path (Join-Path $oldMod '0.3.1'), $env:CLIPLAST_CONFIG_DIR, $env:CLIPLAST_DATA_DIR -Force)
Set-Content (Join-Path $oldMod '0.3.1/ClipLast.psd1') "@{ ModuleVersion = '0.3.1' }"
Set-Content (Join-Path $env:CLIPLAST_CONFIG_DIR 'config.json') '{ "CommandName": "cl", "HistoryLimit": 37, "Engine": "Transcript" }'
Set-Content (Join-Path $env:CLIPLAST_DATA_DIR 'pty-1.log') 'old'
$withOld = "# >>> ClipLast >>>`r`nImport-Module ClipLast`r`n# <<< ClipLast <<<`r`n" + $original
[IO.File]::WriteAllText($prof, $withOld, [Text.UTF8Encoding]::new($true))
$r = Install
It 'installing over ClipLast succeeds and says it was replaced' { $r.Code -eq 0 -and $r.Out -match 'ClipLast \(the earlier name\) was removed' -and $r.Out -match 'the ClipLast entry was replaced' }
It 'the ClipLast module, settings and recordings are gone' { -not (Test-Path $oldMod) -and -not (Test-Path $env:CLIPLAST_CONFIG_DIR) -and -not (Test-Path $env:CLIPLAST_DATA_DIR) }
It 'the profile has the ClipOut block instead of the ClipLast one, the rest untouched' {
    $now = [IO.File]::ReadAllText($prof)
    $now -notmatch 'ClipLast' -and $now.EndsWith($original) -and ([regex]::Matches($now, 'Import-Module')).Count -eq 1 -and $now.StartsWith('# >>> ClipOut >>>')
}
It 'history limit and engine carry over; the old default name cl becomes cot' {
    $cfg = Get-Content (Join-Path $env:CLIPOUT_CONFIG_DIR 'config.json') -Raw | ConvertFrom-Json
    (Session 'Get-ClipboardOutputCommand') -ceq 'cot' -and $cfg.HistoryLimit -eq 37 -and $cfg.Engine -ceq 'Transcript' -and (Session '$ClipOut.HistoryLimit') -ceq '37'
}
$null = Uninstall
It 'uninstall then restores the original profile' { (Bytes $prof) -ceq $originalBytes }
[void](New-Item -ItemType Directory -Path $env:CLIPLAST_CONFIG_DIR -Force)
Set-Content (Join-Path $env:CLIPLAST_CONFIG_DIR 'config.json') '{ "CommandName": "copyout" }'
[IO.File]::WriteAllText($prof, "Set-Alias ll Get-ChildItem`r`nImport-Module ClipLast`r`n", [Text.UTF8Encoding]::new($false))
$r = Install
It 'a name the user chose in ClipLast is kept; a bare import line is replaced' {
    $r.Code -eq 0 -and (Session 'Get-ClipboardOutputCommand') -ceq 'copyout' -and [IO.File]::ReadAllText($prof) -notmatch 'ClipLast'
}
$null = Uninstall
[IO.File]::WriteAllText($prof, $original, [Text.UTF8Encoding]::new($true))

# --- 8. failures change nothing --------------------------------------------------------------------------
$lone = Join-Path $box 'lone'; [void](New-Item -ItemType Directory $lone -Force)
Copy-Item (Join-Path $root 'install.ps1') $lone
$r = Run (Join-Path $lone 'install.ps1') @('-Repository', 'not a repository', '-ModuleRoot', $mods, '-ProfilePath', $prof)
It 'a malformed -Repository fails clearly, exit code 1, nothing installed' {
    $r.Code -eq 1 -and $r.Out -match 'not a GitHub repository' -and -not (Test-Path $target) -and (Bytes $prof) -ceq $originalBytes
}
$broken = Join-Path $box 'broken'; Copy-Item $root $broken -Recurse -Exclude '.git'
Set-Content (Join-Path $broken 'src/ClipOut/Output.ps1') 'function Oops { '
$r = Run (Join-Path $root 'install.ps1') @('-Source', $broken, '-ModuleRoot', $mods, '-ProfilePath', $prof)
It 'a damaged file is detected before anything is installed' {
    $r.Code -eq 1 -and $r.Out -match 'not valid PowerShell' -and -not (Test-Path $target) -and (Bytes $prof) -ceq $originalBytes
}
$r = Run (Join-Path $root 'install.ps1') @('-BaseUrl', 'http://127.0.0.1:9/nothing-here', '-ModuleRoot', $mods, '-ProfilePath', $prof)
It 'an unreachable download location fails cleanly' { $r.Code -eq 1 -and $r.Out -match 'could not download' -and -not (Test-Path $target) }

# --- 9. the real download path, including `irm | iex` -------------------------------------------------------
$python = (Get-Command python3, python -CommandType Application -ErrorAction Ignore | Select-Object -First 1).Source
if (-not $python) {
    $script:skip += 5; Write-Host 'SKIP  download tests (python not found to serve the repository locally)' -ForegroundColor DarkGray
}
else {
    $port = Get-Random -Minimum 20000 -Maximum 40000
    $server = Start-Process $python -ArgumentList '-m', 'http.server', $port, '--bind', '127.0.0.1', '--directory', "`"$root`"" -PassThru -RedirectStandardOutput (Join-Path $box 'srv.out') -RedirectStandardError (Join-Path $box 'srv.err')
    try {
        Start-Sleep -Seconds 2
        $base = "http://127.0.0.1:$port"
        $r = Run (Join-Path $lone 'install.ps1') @('-BaseUrl', $base, '-ModuleRoot', $mods, '-ProfilePath', $prof)
        It 'install by download (-BaseUrl) fetches every file' {
            $r.Code -eq 0 -and ((Get-ChildItem $target -File).Count -eq (Get-ChildItem (Join-Path $root 'src/ClipOut') -File).Count + 1)
        }
        It 'downloaded files are identical to the repository' {
            foreach ($f in Get-ChildItem (Join-Path $root 'src/ClipOut') -File) { if ((Bytes (Join-Path $target $f.Name)) -cne (Bytes $f.FullName)) { throw $f.Name } }
            $true
        }
        $null = Uninstall
        # the documented form with options
        $cmd = "& ([scriptblock]::Create((irm $base/install.ps1))) -BaseUrl $base -ModuleRoot '$mods' -ProfilePath '$prof' -CommandName copyout; 'STILL-ALIVE'"
        $out = (& $pwsh -NoProfile -NoLogo -Command $cmd 2>&1 | Out-String)
        It 'scriptblock one-liner with options installs and does not end the session' {
            $out -match 'is installed' -and $out -match 'STILL-ALIVE' -and (Session 'Get-ClipboardOutputCommand') -ceq 'copyout'
        }
        # plain `irm | iex`, failure case: must report and must NOT exit the caller's session
        $out = (& $pwsh -NoProfile -NoLogo -Command "`$env:CLIPOUT_REPOSITORY = 'not a repository'; irm $base/install.ps1 | iex; 'STILL-ALIVE'" 2>&1 | Out-String)
        It 'a failing `irm | iex` reports the problem and keeps the session open' {
            $out -match 'not a GitHub repository' -and $out -match 'STILL-ALIVE'
        }
        # the uninstaller fetched the same way (with sandbox paths; plain `| iex` would act on the real profile)
        $cmd = "& ([scriptblock]::Create((irm $base/uninstall.ps1))) -ModuleRoot '$mods' -ProfilePath '$prof'; 'STILL-ALIVE'"
        $out = (& $pwsh -NoProfile -NoLogo -Command $cmd 2>&1 | Out-String)
        It 'downloaded uninstaller removes everything and keeps the session open' {
            $out -match 'ClipOut is uninstalled' -and $out -match 'STILL-ALIVE' -and -not (Test-Path $target)
        }
    }
    finally {
        Stop-Process -Id $server.Id -Force -ErrorAction Ignore
    }
}

It 'sandbox profile ends exactly as it started' { (Bytes $prof) -ceq $originalBytes }

Remove-Item -LiteralPath $box -Recurse -Force -ErrorAction Ignore
Write-Host "`n$pass passed, $fail failed, $skip skipped  (PowerShell $($PSVersionTable.PSVersion))" -ForegroundColor $(if ($fail) { 'Red' } else { 'Green' })
if ($fail) { exit 1 }
