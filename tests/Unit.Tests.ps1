# Unit tests that need no console: parsing, clean-up, settings, repository layout.
#   pwsh -NoProfile -File tests/Unit.Tests.ps1
# Plain PowerShell on purpose (no Pester), exit code 1 on failure.

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$pwsh = (Get-Process -Id $PID).Path
$env:POWERSHELL_TELEMETRY_OPTOUT = '1'
$env:CLIPLAST_CONFIG_DIR = Join-Path ([IO.Path]::GetTempPath()) "cliplast-unit-$PID"
Remove-Item -LiteralPath $env:CLIPLAST_CONFIG_DIR -Recurse -Force -ErrorAction Ignore

$script:pass = 0; $script:fail = 0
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
function Eq($Got, $Want) { if ($Got -cne $Want) { throw "got [$Got], wanted [$Want]" }; $true }

Import-Module (Join-Path $root 'src/ClipLast/ClipLast.psd1') -Force
$m = Get-Module ClipLast

It 'module loads in a non-interactive session without activating' { -not (Get-ClState).Active }
It 'manifest exports exactly the public commands' {
    Eq ((Get-Command -Module ClipLast).Name | Sort-Object | Join-String -Separator ',') 'Clear-ClipboardOutputHistory,Copy-LastOutput,Get-ClipboardOutputCommand,Get-ClState,live,Set-ClipboardOutputCommand,Set-ClMode'
}
It 'default command is cl and is an alias for Copy-LastOutput' {
    (Eq (Get-ClipboardOutputCommand) 'cl') -and (Eq (Get-Alias cl).Definition 'Copy-LastOutput')
}
It 'inactive session: clipboard command says Nothing to copy' {
    Eq ((Copy-LastOutput 6>&1 | Out-String).Trim()) 'Nothing to copy!'
}

# --- which lines need the real console ---------------------------------------------
$expect = [ordered]@{
    'vim notes.txt' = $true; 'node' = $true; 'node -v' = $false; 'python' = $true; 'python app.py' = $false
    'git status' = $false; 'git commit' = $true; 'git commit -m x' = $true; 'git add -p' = $true
    'git log --oneline' = $false; 'ssh host' = $true; 'npm list' = $false; 'npm init' = $true
    'live npm install' = $true; 'docker run -it ubuntu' = $true; 'docker ps' = $false
    'Get-Process' = $false; 'ipconfig' = $false; 'git diff | less' = $true; 'winget upgrade' = $true
    'C:\tools\vim.exe x' = $true; '& "nvim" x' = $true; 'if ($true) { ssh host }' = $true
}
foreach ($line in $expect.Keys) {
    It "console decision: $line -> $($expect[$line])" { Eq (& $m { (Get-ClLineInfo $args[0]).Tty } $line) $expect[$line] }
}
It 'the clipboard command is recognised through its alias' { & $m { (Get-ClLineInfo 'cl').IsCl -and (Get-ClLineInfo 'cl all').IsCl -and (Get-ClLineInfo 'Copy-LastOutput').IsCl } }
It 'a line that merely contains the command is not the clipboard command' { -not (& $m { (Get-ClLineInfo 'echo cl').IsCl -or (Get-ClLineInfo 'Get-Date; cl').IsCl -or (Get-ClLineInfo '"cl"').IsCl }) }
It 'syntax errors on the line do not throw' { & $m { $null = Get-ClLineInfo 'foo | | ) {'; $true } }

# --- text clean-up ---------------------------------------------------------------------
It 'ANSI colour, cursor and OSC sequences are stripped' {
    Eq ((& $m { ConvertTo-ClLines "`e[31mred`e[0m `e[2Kx`e]0;title`a!" }) -join '|') 'red x!'
}
It 'trailing whitespace is trimmed, inner blank lines kept' {
    Eq ((& $m { ConvertTo-ClLines "a  `r`n`r`nb" }) -join '|') 'a||b'
}
It 'duplicated error block is reduced to one' {
    & $m {
        $e = try { Get-Item -LiteralPath '/cl/definitely/missing' -ErrorAction Stop } catch { $_ }
        $d = ConvertTo-ClLines (($e | Out-String))
        while ($d.Count -and -not $d[0]) { $d.RemoveAt(0) }; while ($d.Count -and -not $d[-1]) { $d.RemoveAt($d.Count - 1) }
        $lines = [System.Collections.Generic.List[string]]::new([string[]](@('before') + $d + $d + @('after')))
        Remove-ClErrorEcho $lines @($e)
        ($lines -join '|') -ceq ((@('before') + $d + @('after')) -join '|')
    }
}
It 'identical lines that are not errors are never merged' {
    & $m {
        $lines = [System.Collections.Generic.List[string]]::new([string[]]@('X', 'X', 'X', 'X'))
        Remove-ClErrorEcho $lines @()
        $lines.Count -eq 4
    }
}
It 'TerminatingError bookkeeping lines are removed' {
    & $m {
        $lines = [System.Collections.Generic.List[string]]::new([string[]]@('>> TerminatingError(): "boom"', 'Exception: boom'))
        Remove-ClErrorEcho $lines @()
        ($lines -join '|') -ceq 'Exception: boom'
    }
}

# --- command name ------------------------------------------------------------------------
foreach ($bad in '', ' ', '9lives', 'has space', 'semi;colon', 'if', 'function', ('x' * 33), 'a.b', 'ü') {
    It "invalid command name is refused: [$bad]" {
        try { Set-ClipboardOutputCommand -Name $bad 6>$null; throw 'accepted' } catch { if ($_.Exception.Message -eq 'accepted') { throw } ; $true }
    }
}
It 'conflict with an existing alias is refused and explained' {
    try { Set-ClipboardOutputCommand -Name gci 6>$null; throw 'accepted' }
    catch { $_.FullyQualifiedErrorId -match 'ClipLast.CommandNameConflict' -and $_.Exception.Message -match 'alias for Get-ChildItem' }
}
It 'conflict with a cmdlet is refused' {
    try { Set-ClipboardOutputCommand -Name Get-Item 6>$null; throw 'accepted' } catch { $_.FullyQualifiedErrorId -match 'CommandNameConflict' }
}
It "ClipLast's own commands cannot be used as the name" {
    try { Set-ClipboardOutputCommand -Name live 6>$null; throw 'accepted' } catch { $_.FullyQualifiedErrorId -match 'InvalidCommandName' }
}
It 'failed attempts leave the command unchanged and write no settings' {
    (Eq (Get-ClipboardOutputCommand) 'cl') -and -not (Test-Path (Join-Path $env:CLIPLAST_CONFIG_DIR 'config.json'))
}
It 'rename registers the new alias, removes the old one and is recognised by the hook' {
    Set-ClipboardOutputCommand -Name copyout 6>$null
    (Eq (Get-ClipboardOutputCommand) 'copyout') -and (Get-Alias copyout).Definition -eq 'Copy-LastOutput' -and
    -not (Get-Alias cl -ErrorAction Ignore) -and (& $m { (Get-ClLineInfo 'copyout all').IsCl }) -and -not (& $m { (Get-ClLineInfo 'cl').IsCl })
}
It 'rename is written to config.json' {
    Eq ((Get-Content (Join-Path $env:CLIPLAST_CONFIG_DIR 'config.json') -Raw | ConvertFrom-Json).CommandName) 'copyout'
}
It 'a new session picks the saved name up' {
    Eq ((& $pwsh -NoProfile -Command "Import-Module '$root/src/ClipLast/ClipLast.psd1'; Get-ClipboardOutputCommand") | Select-Object -Last 1) 'copyout'
}
It '-Force takes over an existing name; -WhatIf changes nothing' {
    Set-ClipboardOutputCommand -Name zzfree -WhatIf 6>$null
    $a = Get-ClipboardOutputCommand
    Set-ClipboardOutputCommand -Name gci -Force 6>$null
    $b = (Get-Alias gci).Definition
    Set-ClipboardOutputCommand -Name c 6>$null
    (Eq $a 'copyout') -and (Eq $b 'Copy-LastOutput') -and (Eq (Get-ClipboardOutputCommand) 'c') -and
    (Eq (Get-Alias gci).Definition 'Get-ChildItem')   # the alias taken with -Force is given back
}
It 'single-letter and dashed names are valid' {
    Set-ClipboardOutputCommand -Name copy-out 6>$null; $a = Get-ClipboardOutputCommand
    Set-ClipboardOutputCommand -Name cl 6>$null
    (Eq $a 'copy-out') -and (Eq (Get-ClipboardOutputCommand) 'cl')
}
It 'a damaged settings file falls back to defaults with a warning' {
    Set-Content (Join-Path $env:CLIPLAST_CONFIG_DIR 'config.json') '{ not json'
    $out = & $pwsh -NoProfile -Command "Import-Module '$root/src/ClipLast/ClipLast.psd1' 3>&1 | Out-String; Get-ClipboardOutputCommand"
    ($out -join "`n") -match 'ignoring unreadable settings' -and ($out | Select-Object -Last 1) -eq 'cl'
}
It 'an invalid saved name or limit is ignored' {
    Set-Content (Join-Path $env:CLIPLAST_CONFIG_DIR 'config.json') '{ "CommandName": "rm -rf", "HistoryLimit": -5 }'
    $out = & $pwsh -NoProfile -Command "Import-Module '$root/src/ClipLast/ClipLast.psd1'; Get-ClipboardOutputCommand; `$ClipLast.HistoryLimit"
    (Eq ($out -join ',') 'cl,100')
}
It 'settings preset before the import are honoured' {
    $out = & $pwsh -NoProfile -Command "`$ClipLast = @{ Utf8 = `$false; Mode = 'Tty' }; Import-Module '$root/src/ClipLast/ClipLast.psd1'; `"`$(`$ClipLast.Utf8)|`$(`$ClipLast.Mode)|`$(`$ClipLast.TtyCommands.Count -gt 10)`""
    Eq ($out | Select-Object -Last 1) 'False|Tty|True'
}
It 'HistoryLimit is read from config.json' {
    Set-Content (Join-Path $env:CLIPLAST_CONFIG_DIR 'config.json') '{ "CommandName": "cl", "HistoryLimit": 7 }'
    Eq ((& $pwsh -NoProfile -Command "Import-Module '$root/src/ClipLast/ClipLast.psd1'; `$ClipLast.HistoryLimit") | Select-Object -Last 1) '7'
}

# --- engine switches and unload -------------------------------------------------------------
It 'the two engine members used on Windows exist in this PowerShell' {
    $asm = [psobject].Assembly
    $f = $asm.GetType('System.Management.Automation.NativeCommandProcessor').GetField('s_supportScreenScrape', [Reflection.BindingFlags]'NonPublic, Static')
    $p = $asm.GetType('System.Management.Automation.ConsoleVisibility').GetProperty('AlwaysCaptureApplicationIO', [Reflection.BindingFlags]'Public, NonPublic, Static')
    $null -ne $f -and $f.FieldType -eq [Nullable[bool]] -and $null -ne $p -and $p.PropertyType -eq [bool]
}
It 'Remove-Module removes the alias' { Remove-Module ClipLast; -not (Get-Alias cl -ErrorAction Ignore) }

# --- repository layout (what the one-line installer downloads) --------------------------------
It 'installer file list matches src/ClipLast exactly' {
    $text = Get-Content (Join-Path $root 'install.ps1') -Raw
    $null = $text -match '\$moduleFiles = @\(([^)]*)\)'
    $listed = [regex]::Matches($Matches[1], "'([^']+)'").ForEach({ $_.Groups[1].Value }) | Sort-Object
    $actual = (Get-ChildItem (Join-Path $root 'src/ClipLast') -File).Name | Sort-Object
    Eq ($listed -join ',') ($actual -join ',')
}
It 'install.ps1 and uninstall.ps1 are at the repository root, where the one-liners point' {
    (Test-Path (Join-Path $root 'install.ps1')) -and (Test-Path (Join-Path $root 'uninstall.ps1'))
}
It 'every PowerShell file parses' {
    foreach ($f in Get-ChildItem $root -Recurse -Include *.ps1, *.psm1, *.psd1 -File) {
        $t = $null; $e = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$t, [ref]$e)
        if ($e.Count) { throw "$($f.Name): $($e[0].Message)" }
    }
    $true
}
It 'README one-liners point at the repository the installer downloads from' {
    if ((Get-Content (Join-Path $root 'install.ps1') -Raw) -notmatch "else \{ '4i8/ClipLast' \}") { throw 'installer default repository differs' }
    $readme = Get-Content (Join-Path $root 'README.md') -Raw
    $readme.Contains('https://raw.githubusercontent.com/4i8/ClipLast/main/install.ps1') -and
    $readme.Contains('https://raw.githubusercontent.com/4i8/ClipLast/main/uninstall.ps1')
}
It 'CHANGELOG documents the manifest version' {
    $v = (Import-PowerShellDataFile (Join-Path $root 'src/ClipLast/ClipLast.psd1')).ModuleVersion
    (Get-Content (Join-Path $root 'CHANGELOG.md') -Raw).Contains("## [$v]")
}

Remove-Item -LiteralPath $env:CLIPLAST_CONFIG_DIR -Recurse -Force -ErrorAction Ignore
Write-Host "`n$pass passed, $fail failed  (PowerShell $($PSVersionTable.PSVersion))" -ForegroundColor $(if ($fail) { 'Red' } else { 'Green' })
if ($fail) { exit 1 }
