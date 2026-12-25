# Test-ClipOut.ps1 - in-session self-test. Works on Windows, Linux and macOS.
#
# Run it from an interactive prompt in a session that has ClipOut loaded, as a
# plain command (no pipe, no assignment - otherwise native programs are no longer
# "top level" and the test would not measure what you get at the prompt):
#
#     PS> .\tests\Test-ClipOut.ps1
#
# Each case does what the prompt does: tell ClipOut "this line was accepted",
# run the line as a bare statement, tell ClipOut "`cl` was accepted", then read
# back what `cl` would copy. One case also goes through the real clipboard.
# (PowerShell-object cases end in `| Out-Default` so that each gets its own
# formatter, as it would at the prompt, instead of sharing this script's.)
# The commands are really executed once; their output scrolls by while it runs.

[CmdletBinding()]
param()

$mod = Get-Module ClipOut
if (-not $mod -or -not (Get-ClState).Active) { throw 'ClipOut is not loaded/active in this session.' }

$script:pass = 0; $script:fail = 0; $script:skip = 0
$script:report = [System.Collections.Generic.List[string]]::new()

function Run([string]$Line) {
    # Emits exactly what the line emits, as a bare statement (never call this in an
    # assignment or a pipe). The captured text lands in $script:got.
    & $mod { Invoke-ClAccept $args[0] } $Line
    try { . ([scriptblock]::Create($Line)) } catch { $_ | Out-Default }
    & $mod { Invoke-ClAccept (Get-ClipboardOutputCommand) }
    $text = & $mod { Get-ClLastText }
    $script:got = if ($null -eq $text) { '' } else { $text -replace "`r`n", "`n" }
}

function Check([string]$Name, [string]$Line, $Expect) {
    Run $Line
    $got = $script:got
    $ok = if ($Expect -is [scriptblock]) { [bool](& $Expect $got) } else { $got -ceq ($Expect -replace "`r`n", "`n") }
    if ($ok) { $script:pass++; $script:report.Add("PASS  $Name") }
    else {
        $script:fail++
        $shown = if ($got.Length -gt 300) { $got.Substring(0, 300) + '...' } else { $got }
        $script:report.Add("FAIL  $Name`n        line: $Line`n        got:  $($shown -replace "`n", '\n')")
    }
}
function Skip([string]$Name, [string]$Why) { $script:skip++; $script:report.Add("SKIP  $Name ($Why)") }

$win = [bool]$IsWindows
$pty = (Get-ClState).Engine -eq 'Pty'      # terminal recorder; otherwise the transcript engine
$savedMode = $global:ClipOut.Mode
$global:ClipOut.Mode = 'Auto'
$global:LASTEXITCODE = 0

# platform-specific spellings of the same probes
$echo1    = if ($win) { 'cmd /c echo v24.14.0' }                                    else { '/bin/echo v24.14.0' }
$many     = if ($win) { 'cmd /c "for /L %i in (1,1,300) do @echo line %i"' }        else { 'seq -f "line %g" 1 300' }
$outErr3  = if ($win) { 'cmd /c "echo out& echo err 1>&2& exit /b 3"' }             else { "bash -c 'echo out; echo err >&2; exit 3'" }
$errTwice = if ($win) { 'cmd /c "echo e1 1>&2& echo e1 1>&2& echo e2 1>&2"' }       else { "bash -c 'echo e1 >&2; echo e1 >&2; echo e2 >&2'" }
$dupOut   = if ($win) { 'cmd /c "echo X& echo X& echo X& echo X"' }                 else { "bash -c 'echo X; echo X; echo X; echo X'" }
$sortCmd  = if ($win) { 'sort.exe' }                                                else { 'sort' }
$only2    = if ($win) { 'cmd /c "echo visible& echo hidden 1>&2" 2>$null' }         else { "bash -c 'echo visible; echo hidden >&2' 2>`$null" }
$pwshExe  = (Get-Process -Id $PID).Path

# --- native executables ----------------------------------------------------------
Check 'native: single line'                         $echo1    'v24.14.0'
Check 'native: 300 lines (more than one screen)'    $many     ((1..300 | ForEach-Object { "line $_" }) -join "`n")
Check 'native: stdout + stderr + exit code 3'       $outErr3  { param($t) (($t -split "`n" | ForEach-Object Trim | Sort-Object) -join ',') -eq 'err,out' }
Check 'exit code survives command and capture'      '"LEC=$LASTEXITCODE"' 'LEC=3'
Check 'native: stderr lines are not doubled'        $errTwice { param($t) (($t -split "`n" | ForEach-Object Trim) -join ',') -eq 'e1,e1,e2' }
Check 'native: repeated stdout lines are kept'      $dupOut   { param($t) (($t -split "`n" | ForEach-Object Trim) -join ',') -eq 'X,X,X,X' }
if ($pty) {
    Check 'native: child program sees a real console' "& '$pwshExe' -NoProfile -NoLogo -Command `"[Console]::IsOutputRedirected`"" 'False'
    Check 'native: a line longer than the window stays one line' "& '$pwshExe' -NoProfile -NoLogo -Command `"'x' * 400`"" ('x' * 400)
    Check 'native: coloured output is copied without escape codes' "& '$pwshExe' -NoProfile -NoLogo -Command `"[Console]::Write([char]27 + '[32mgreen' + [char]27 + '[0m plain' + [char]10)`"" 'green plain'
} else {
    Check 'native: child sees redirected stdout (Auto)' "& '$pwshExe' -NoProfile -NoLogo -Command `"[Console]::IsOutputRedirected`"" 'True'
}
if ($win -and -not $pty) {
    Check 'native: `live` keeps the child on the real console' "live '$pwshExe' -NoProfile -NoLogo -Command `"[Console]::IsOutputRedirected`"" { param($t) $t -match 'False' }
}
if ($win) {
    Check 'native: ipconfig'                        'ipconfig' { param($t) $t -match 'Windows IP' -or ($t -split "`n").Count -gt 3 }
    Check 'native: whoami'                          'whoami'   ([string](whoami))
    Check 'native: UTF-8 output is decoded'         "& '$pwshExe' -NoProfile -NoLogo -Command `"[Console]::OutputEncoding=[Text.Encoding]::UTF8; 'h$([char]0xE9)llo $([char]0x645)$([char]0x631)'`"" "h$([char]0xE9)llo $([char]0x645)$([char]0x631)"
}
foreach ($tool in 'node -v', 'git --version', 'npm -v') {
    $exe = ($tool -split ' ')[0]
    if (Get-Command $exe -CommandType Application -ErrorAction Ignore) {
        $want = [string](Invoke-Expression "$tool 2>&1" | Select-Object -First 1)
        Check "native: $tool" $tool $want
    } else { Skip "native: $tool" 'not installed' }
}

# --- PowerShell commands -----------------------------------------------------------
Check 'PS: Get-Location'              'Get-Location | Out-Default'  ("Path`n----`n" + $PWD.Path)
Check 'PS: Get-Process table'         'Get-Process | Select-Object -First 5 | Out-Default' { param($t) $t -match 'ProcessName' -and ($t -split "`n").Count -ge 7 }
Check 'PS: Get-ChildItem'             'Get-ChildItem -LiteralPath $PSHOME | Select-Object -First 5 | Out-Default' { param($t) $t -match 'Directory:|Name' -and ($t -split "`n").Count -ge 6 }
Check 'PS: Format-List'               "[pscustomobject]@{Name='a';Value=42} | Format-List | Out-Default" "Name  : a`nValue : 42"
Check 'PS: host/warning/verbose'      'Write-Host hi; Write-Warning careful; Write-Verbose v -Verbose' "hi`nWARNING: careful`nVERBOSE: v"

# --- pipelines, functions, aliases --------------------------------------------------
Check 'pipeline: PS -> PS'            '1..5 | ForEach-Object { $_ * 2 }' "2`n4`n6`n8`n10"
Check 'pipeline: native -> PS'        "$echo1 | ForEach-Object { `"<`$_>`" }" '<v24.14.0>'
Check 'pipeline: PS -> native -> PS'  "'b','a','c' | $sortCmd | ForEach-Object { `$_ }" "a`nb`nc"
Check 'assignment still captures'     "`$v = $echo1; `"v=`$v`"" 'v=v24.14.0'
Check 'function wrapping a native'    "function global:__clt { $echo1; 'and-ps' }; __clt" "v24.14.0`nand-ps"
Check 'alias to a native'             "Set-Alias -Scope Global __cla $(if ($win) { 'whoami' } else { 'whoami' }); __cla" ([string](whoami))
if ($win -or $pty) {
    Check 'pipeline ending in a native'   "'b','a','c' | $sortCmd" "a`nb`nc"
    Check 'native with only 2> redirected' $only2 'visible'
} else {
    Skip 'pipeline ending in a native' 'known gap of the transcript engine off Windows'
    Skip 'native with only 2> redirected' 'known gap of the transcript engine off Windows'
}

# --- errors ----------------------------------------------------------------------
$nope = Join-Path ([IO.Path]::GetTempPath()) 'cl-no-such-item'
Check 'error: cmdlet error appears once'   "Get-Item -LiteralPath '$nope'" { param($t) ([regex]::Matches($t, 'cl-no-such-item')).Count -eq 1 -and $t -match '^Get-Item' }
Check 'error: then normal output'          "Get-Item -LiteralPath '$nope'; 'after'" { param($t) ([regex]::Matches($t, 'cl-no-such-item')).Count -eq 1 -and $t -match '(?m)^after$' }
Check 'error: throw'                       "throw 'kaboom'" 'Exception: kaboom'
Check 'error: Write-Error in a function'   "function global:__clf { [CmdletBinding()]param() Write-Error 'in f' }; __clf" '__clf: in f'
Check 'error: command not found'           'no-such-command-xyz' { param($t) ([regex]::Matches($t, 'is not recognized')).Count -eq 1 }

# --- the clipboard command itself ---------------------------------------------------------------------
Run $echo1
$a = & $mod { Get-ClLastText }; & $mod { Invoke-ClAccept (Get-ClipboardOutputCommand) }; $b = & $mod { Get-ClLastText }; & $mod { Invoke-ClAccept (Get-ClipboardOutputCommand) }; $c = & $mod { Get-ClLastText }
if ($a -eq 'v24.14.0' -and $a -eq $b -and $b -eq $c) { $pass++; $report.Add('PASS  repeated copy keeps the same output') } else { $fail++; $report.Add("FAIL  repeated copy keeps the same output: [$a] [$b] [$c]") }

Check 'no output -> nothing to copy' '$null = 1' ''

# --- all / history / command name ------------------------------------------------------
Clear-ClipboardOutputHistory 6>$null
Run $echo1
Run '"second"'
$allText = (& $mod { Get-ClAllText }) -replace "`r`n", "`n"
$wantAll = "PS> $echo1`nv24.14.0`n`nPS> `"second`"`nsecond"
if ($allText -ceq $wantAll) { $pass++; $report.Add('PASS  all: every command in order, with its command line') } else { $fail++; $report.Add("FAIL  all: [$($allText -replace "`n", '\n')]") }
$onlyOut = (& $mod { Get-ClAllText -NoCommand }) -replace "`r`n", "`n"
if ($onlyOut -ceq "v24.14.0`n`nsecond") { $pass++; $report.Add('PASS  all -NoCommand: outputs only') } else { $fail++; $report.Add("FAIL  all -NoCommand: [$($onlyOut -replace "`n", '\n')]") }

$savedLimit = $global:ClipOut.HistoryLimit
$global:ClipOut.HistoryLimit = 2
Run '"h1"'; Run '"h2"'; Run '"h3"'
$st = Get-ClState
if ($st.HistoryCount -eq 2 -and $st.Dropped -ge 1) { $pass++; $report.Add('PASS  history limit keeps the newest commands and counts the dropped ones') } else { $fail++; $report.Add("FAIL  history limit: count=$($st.HistoryCount) dropped=$($st.Dropped)") }
$global:ClipOut.HistoryLimit = $savedLimit
Clear-ClipboardOutputHistory 6>$null
if ((Get-ClState).HistoryCount -eq 0 -and $null -eq (& $mod { Get-ClLastText })) { $pass++; $report.Add('PASS  Clear-ClipboardOutputHistory empties the history') } else { $fail++; $report.Add('FAIL  Clear-ClipboardOutputHistory') }

$savedName = Get-ClipboardOutputCommand
try {
    Set-ClipboardOutputCommand -Name zzcliptest 6>$null
    $okNew = (Get-Alias zzcliptest -ErrorAction Ignore).Definition -eq 'Copy-LastOutput' -and (& $mod { (Get-ClLineInfo 'zzcliptest all').IsCl })
    $okOld = -not (Get-Alias $savedName -ErrorAction Ignore)
    $refused = try { Set-ClipboardOutputCommand -Name gci 6>$null; $false } catch { $true }
    if ($okNew -and $okOld -and $refused) { $pass++; $report.Add('PASS  command name: change applies at once, conflicts are refused') } else { $fail++; $report.Add("FAIL  command name: new=$okNew old-removed=$okOld conflict-refused=$refused") }
} finally {
    Set-ClipboardOutputCommand -Name $savedName 6>$null
}

if (-not $win) { Skip 'real clipboard round-trip' 'run on Windows' }
elseif (Get-Command Get-Clipboard -ErrorAction Ignore) {
    try {
        Run $echo1
        Copy-LastOutput
        $clip = (Get-Clipboard -Raw -ErrorAction Stop)
        if ("$clip".Trim() -eq 'v24.14.0') { $pass++; $report.Add('PASS  real clipboard round-trip (Set-Clipboard / Get-Clipboard)') }
        else { $fail++; $report.Add("FAIL  real clipboard round-trip: [$clip]") }
    } catch { $skip++; $report.Add("SKIP  real clipboard round-trip ($($_.Exception.Message))") }
}

# --- which lines run attached to the console (Auto mode) ------------------------------
$want = [ordered]@{
    'vim notes.txt' = $true; 'node' = $true; 'node -v' = $false; 'python' = $true; 'python app.py' = $false
    'git status' = $false; 'git commit' = $true; 'git add -p' = $true; 'ssh host' = $true; 'npm list' = $false
    'npm init' = $true; 'live npm install' = $true; 'docker run -it ubuntu' = $true; 'docker ps' = $false
    'Get-Process' = $false; 'ipconfig' = $false; 'git diff | less' = $true
}
$bad = foreach ($k in $want.Keys) { $t = (& $mod { Get-ClLineInfo $args[0] } $k).Tty; if ($t -ne $want[$k]) { "$k -> $t" } }
if (-not $bad) { $pass++; $report.Add('PASS  Auto mode: interactive programs are detected') } else { $fail++; $report.Add("FAIL  Auto mode detection: $($bad -join '; ')") }

if ($win -and -not $pty) {
    $lev = & $mod { $script:Cl.Levers }
    if ($lev -and $lev.Scrape -and $lev.Always) {
        & $mod { Invoke-ClAccept 'ipconfig' }; $r1 = "$($lev.Scrape.GetValue($null))|$($lev.Always.GetValue($null))"
        & $mod { Invoke-ClAccept 'vim x' };    $r2 = "$($lev.Scrape.GetValue($null))|$($lev.Always.GetValue($null))"
        & $mod { Invoke-ClAccept (Get-ClipboardOutputCommand) }
        if ($r1 -eq 'False|True' -and $r2 -eq '|False') { $pass++; $report.Add('PASS  engine switches flip per command line') } else { $fail++; $report.Add("FAIL  engine switches: redirect=[$r1] tty=[$r2]") }
    } else { $fail++; $report.Add('FAIL  engine switches not found in this PowerShell build (native capture falls back to screen reading)') }
}

# --- keyboard shortcuts: each is bound, or says why not (pressing them is up to you) -------
$keys = @(Get-ClipOutKey)
$keyText = @($keys | ForEach-Object { "$($_.Key) " + $(if ($_.Active) { 'bound' } else { "not bound ($($_.Note))" }) }) -join '; '
$handlers = @(Get-PSReadLineKeyHandler -Bound | Where-Object Function -Like 'ClipOut*')
if (@($keys | Where-Object { -not $_.Active -and -not $_.Note }).Count -eq 0 -and $handlers.Count -eq @($keys | Where-Object Active).Count) { $pass++; $report.Add("PASS  keyboard shortcuts: $keyText") }
else { $fail++; $report.Add("FAIL  keyboard shortcuts: $keyText; PSReadLine has $($handlers.Count) ClipOut handler(s)") }

$global:ClipOut.Mode = $savedMode
Remove-Item function:\__clt, function:\__clf, alias:\__cla -ErrorAction Ignore

Write-Host ''
foreach ($r in $report) {
    $color = switch -Regex ($r) { '^PASS' { 'Green' } '^FAIL' { 'Red' } default { 'DarkGray' } }
    Write-Host $r -ForegroundColor $color
}
Write-Host ''
Write-Host "$pass passed, $fail failed, $skip skipped  (engine $((Get-ClState).Engine), marks $((Get-ClState).Markers), PowerShell $($PSVersionTable.PSVersion), PSReadLine $((Get-Module PSReadLine).Version), $([Environment]::OSVersion.Platform))" -ForegroundColor $(if ($fail) { 'Red' } else { 'Green' })
