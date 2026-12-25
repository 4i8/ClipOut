# The terminal recorder ("Pty" engine).
#
# The interactive shell runs inside a pseudo-terminal that this module creates when the
# profile loads. The outer process only relays keyboard and screen and writes everything
# the inner shell displays to a log. Every program therefore talks to a real terminal
# (colours, prompts, full-screen tools all work, with no per-program rules), and the log
# holds exactly what was shown.
#
#   Windows       ConPTY, hosted by ClipOut.ConPtyHost (ClipOut.Native.cs)
#   Linux, macOS  the standard `script` utility
#
# The inner shell marks command boundaries by writing private OSC sequences
# (ESC ] 7717 ; kind ; tag ; n BEL) that terminals ignore. Where the pseudo-terminal
# does not pass them through, log offsets taken at the same moments are used instead.

$script:ClOsc = 7717
# marks carry the process id and a per-load tag, so a re-imported module (whose
# counter starts again) or a nested shell never matches somebody else's marks
$script:ClTag = "$PID.$([Guid]::NewGuid().ToString('N').Substring(0, 6))"

function Import-ClNative {
    # Loads ClipOut.Native, compiling it on first use (cached per source version).
    if ('ClipOut.VtRenderer' -as [type]) { return }
    $source = Join-Path $PSScriptRoot 'ClipOut.Native.cs'
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $hash = [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($source))).Replace('-', '').Substring(0, 12) }
    finally { $sha.Dispose() }
    $dir = Join-Path (Get-ClDataDir) 'bin'
    $dll = Join-Path $dir "ClipOut.Native.$hash.$($PSVersionTable.PSVersion.Major).$($PSVersionTable.PSVersion.Minor).dll"
    if (-not (Test-Path -LiteralPath $dll)) {
        [void][IO.Directory]::CreateDirectory($dir)
        $tmp = Join-Path $dir "build-$PID-$([Guid]::NewGuid().ToString('N').Substring(0, 6)).dll"
        Add-Type -TypeDefinition ([IO.File]::ReadAllText($source)) -OutputAssembly $tmp -ErrorAction Stop
        try { [IO.File]::Move($tmp, $dll) } catch { Remove-Item -LiteralPath $tmp -Force -ErrorAction Ignore }   # another window won the race
        foreach ($old in [IO.Directory]::GetFiles($dir, 'ClipOut.Native.*.dll')) {
            if ($old -ne $dll) { try { [IO.File]::Delete($old) } catch { } }
        }
    }
    Add-Type -Path $dll -ErrorAction Stop
}

function Get-ClEnginePreference {
    $e = if ($env:CLIPOUT_ENGINE) { $env:CLIPOUT_ENGINE } else { $script:Config.Engine }
    switch -Regex ("$e") {
        '^transcript$' { 'Transcript'; break }
        '^pty$'        { 'Pty'; break }
        default        { 'Auto' }
    }
}

function Test-ClStartup {
    # True while the profile (or the script given with -File -NoExit) is running, i.e. the
    # shell has not shown its first prompt. Only then may the shell be re-hosted.
    $files = [System.Collections.Generic.List[string]]::new()
    foreach ($p in $PROFILE.AllUsersAllHosts, $PROFILE.AllUsersCurrentHost, $PROFILE.CurrentUserAllHosts, $PROFILE.CurrentUserCurrentHost) {
        if ($p) { $files.Add($p) }
    }
    $argv = [Environment]::GetCommandLineArgs()
    $stays = [bool]($argv -match '^[-/]noe(xit)?$')
    for ($i = 1; $stays -and $i -lt $argv.Count - 1; $i++) {
        if ($argv[$i] -match '^[-/](f|file)$') {
            try { $files.Add((Resolve-Path -LiteralPath $argv[$i + 1] -ErrorAction Stop).ProviderPath) } catch { }
        }
    }
    foreach ($frame in Get-PSCallStack) {
        if (-not $frame.ScriptName) { continue }
        foreach ($f in $files) {
            if ([string]::Equals($frame.ScriptName, $f, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
    }
    $false
}

function Start-ClProxy {
    # Re-hosts this shell inside a recorded pseudo-terminal. On success this never returns:
    # the process becomes the relay and exits with the inner shell's exit code.
    # Returns $false (after undoing its changes) when the recorder cannot be started.
    $log = Join-Path (Get-ClDataDir) "pty-$PID.log"
    $exe = (Get-Process -Id $PID).Path
    $code = $null
    try {
        [IO.File]::WriteAllBytes($log, [byte[]]::new(0))
        $env:CLIPOUT_PTY = $log
        $env:CLIPOUT_PTY_CHILD = '1'
        if ($IsWindows) {
            if ([Environment]::OSVersion.Version.Build -lt 17763) { throw 'this Windows version has no pseudoconsole (needs Windows 10 1809 or newer)' }
            Import-ClNative
            # the original command line, verbatim, with -NoLogo so the banner is not shown twice
            $raw = [Environment]::CommandLine
            $cut = if ($raw.StartsWith('"')) { $raw.IndexOf('"', 1) + 1 } else { $i = $raw.IndexOfAny([char[]]" `t"); if ($i -lt 0) { $raw.Length } else { $i } }
            if ($cut -le 0) { $cut = $raw.Length }
            $cmd = '"' + $exe + '" -NoLogo' + $raw.Substring($cut)
            $code = [ClipOut.ConPtyHost]::Run($exe, $cmd, $log)
        } else {
            $tool = Get-Command -Name script -CommandType Application -ErrorAction Ignore | Select-Object -First 1
            if (-not $tool) { throw 'the `script` utility was not found' }
            $argv = @('-NoLogo') + @([Environment]::GetCommandLineArgs() | Select-Object -Skip 1)
            $isUtilLinux = "$(& $tool.Source --version 2>$null)" -match 'util-linux'
            # Started directly (not through the PowerShell pipeline) so that `script`
            # inherits the real terminal on stdin, stdout and stderr.
            $psi = [Diagnostics.ProcessStartInfo]::new($tool.Source)
            $psi.UseShellExecute = $false
            if ($isUtilLinux) {
                $quoted = (@($exe) + $argv | ForEach-Object { "'" + ($_ -replace "'", "'\''") + "'" }) -join ' '
                foreach ($a in '-q', '-f', '-e', '-c', $quoted, $log) { $psi.ArgumentList.Add($a) }
            } else {
                foreach ($a in @('-q', '-F', $log, $exe) + $argv) { $psi.ArgumentList.Add($a) }
            }
            $proc = [Diagnostics.Process]::Start($psi)
            $proc.WaitForExit()
            $code = $proc.ExitCode
        }
    } catch {
        Remove-Item Env:\CLIPOUT_PTY, Env:\CLIPOUT_PTY_CHILD -ErrorAction Ignore
        Remove-Item -LiteralPath $log -Force -ErrorAction Ignore
        Write-Warning "ClipOut: the terminal recorder could not start ($($_.Exception.Message)). Using the transcript engine in this window."
        return $false
    }
    Remove-Item -LiteralPath $log -Force -ErrorAction Ignore
    [Environment]::Exit([int]$code)
}

function Initialize-ClPty {
    # Are we the shell inside a recorded pseudo-terminal? Prove it by writing something
    # and watching the log grow; an inherited environment variable alone is not proof
    # (a new window started from a recorded shell inherits it too).
    $log = $env:CLIPOUT_PTY
    $direct = $env:CLIPOUT_PTY_CHILD -eq '1'
    Remove-Item Env:\CLIPOUT_PTY_CHILD -ErrorAction Ignore
    if (-not $log -or -not (Test-Path -LiteralPath $log) -or [Console]::IsOutputRedirected) { return $false }

    $script:Cl.Path = $log
    $before = Get-ClLength
    [Console]::Out.Write("`e]$($script:ClOsc);H;$($script:ClTag);0`a `b")
    [Console]::Out.Flush()
    $after = $before
    for ($i = 0; $i -lt 60 -and $after -le $before; $i++) {
        [Threading.Thread]::Sleep(10)
        $after = Get-ClLength
    }
    if ($after -le $before -and -not $direct) { $script:Cl.Path = $null; return $false }

    [Threading.Thread]::Sleep(15)
    $bytes = Read-ClBytes $before (Get-ClLength)
    $needle = [Text.Encoding]::ASCII.GetBytes("]$($script:ClOsc);H;$($script:ClTag);0")
    $script:Cl.Markers = (Find-ClBytes $bytes $needle 0) -ge 0
    $script:Cl.Engine = 'Pty'
    $true
}

function Find-ClBytes([byte[]]$Data, [byte[]]$Needle, [int]$From) {
    if ('ClipOut.VtRenderer' -as [type]) { return [ClipOut.VtRenderer]::IndexOf($Data, $Needle, $From, $Data.Length) }
    for ($i = [Math]::Max(0, $From); $i -le $Data.Length - $Needle.Length; $i++) {
        $j = 0
        while ($j -lt $Needle.Length -and $Data[$i + $j] -eq $Needle[$j]) { $j++ }
        if ($j -eq $Needle.Length) { return $i }
    }
    -1
}

function Read-ClBytes([long]$Start, [long]$End) {
    if ($Start -lt 0) { $Start = 0 }
    if ($End -le $Start) { return , [byte[]]::new(0) }
    $fs = [IO.File]::Open($script:Cl.Path, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        if ($End -gt $fs.Length) { $End = $fs.Length }
        if ($End -le $Start) { return , [byte[]]::new(0) }
        $buf = [byte[]]::new($End - $Start)
        [void]$fs.Seek($Start, 'Begin')
        $read = 0
        while ($read -lt $buf.Length) {
            $n = $fs.Read($buf, $read, $buf.Length - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        if ($read -lt $buf.Length) { [Array]::Resize([ref]$buf, $read) }
        , $buf
    } finally { $fs.Dispose() }
}

# Windows' pseudoconsole repaints what programs write in frames, a few milliseconds
# behind them, but hands our marks through at once. An end mark written the moment a
# command ends would overtake the tail of its output, and the copy would stop short; a
# start mark written the moment Enter is pressed would overtake the last repaint of the
# command line, which would then head the copy and shift the rows under it. So both
# marks wait until the log has stopped growing. `script` on Linux and macOS passes the
# stream through in order and needs no wait.
$script:ClSettleMarks = [bool]($IsWindows -or $env:CLIPOUT_SETTLE)

function Wait-ClQuiet {
    # Returns the log length once nothing has arrived for two polls in a row.
    $len = Get-ClLength
    $stable = 0
    for ($i = 0; $i -lt 25 -and $stable -lt 2; $i++) {
        [Threading.Thread]::Sleep(20)
        $next = Get-ClLength
        if ($next -eq $len) { $stable++ } else { $stable = 0; $len = $next }
    }
    $len
}

function Write-ClMark([string]$Kind, [int]$Seq) {
    # Drops a boundary mark into the terminal stream and returns the log length to use
    # when the mark itself did not make it into the log.
    if ($script:ClSettleMarks -and $Kind -ne 'H') { [void](Wait-ClQuiet) }
    [Console]::Out.Write("`e]$($script:ClOsc);$Kind;$($script:ClTag);$Seq`a")
    [Console]::Out.Flush()
    if ($script:Cl.Markers) { return (Get-ClLength) }
    # no marks in the log: wait until the pseudo-terminal has delivered what was displayed
    Wait-ClQuiet
}

function Invoke-ClPtyAccept([string]$Line) {
    $s = $script:Cl
    $seq = $s.Seq + 1
    $now = Write-ClMark 'S' $seq
    Complete-ClPending $now

    $isCl = try { (Get-ClLineInfo $Line).IsCl } catch { $false }
    $cols = 120; $rows = 30; $row = 0
    try {
        $size = $Host.UI.RawUI.WindowSize
        if ($size.Width -gt 1) { $cols = $size.Width }
        if ($size.Height -gt 0) { $rows = $size.Height }
        $row = [Console]::CursorTop - [Console]::WindowTop
    } catch { }
    $s.Seq = $seq
    $s.Pending = @{ Done = $false; Start = $now; Seq = $seq; Text = $Line; IsCl = $isCl; Cols = $cols; Rows = $rows; Row = $row }
    $s.PromptMark = -1L
    try { Install-ClPrompt } catch { }
}

function Get-ClPtyEntryText([hashtable]$Entry, [switch]$Raw) {
    Import-ClNative
    $slack = 65536
    $from = [Math]::Max(0L, $Entry.Start - $slack)
    $bytes = Read-ClBytes $from ($Entry.End + $slack)
    if ($bytes.Length -eq 0) { return '' }

    $start = [int]($Entry.Start - $from)
    $end = [int][Math]::Min([long]$bytes.Length, $Entry.End - $from)

    # exact boundaries, when the marks made it into the log
    $sMark = [Text.Encoding]::ASCII.GetBytes("]$($script:ClOsc);S;$($script:ClTag);$($Entry.Seq)")
    $at = Find-ClBytes $bytes $sMark 0
    if ($at -ge 0) {
        $start = $at + $sMark.Length
        # skip the terminator: BEL, or ESC \
        if ($start -lt $bytes.Length -and $bytes[$start] -eq 7) { $start++ }
        elseif ($start + 1 -lt $bytes.Length -and $bytes[$start] -eq 27) { $start += 2 }
        $eMark = [Text.Encoding]::ASCII.GetBytes("`e]$($script:ClOsc);E;$($script:ClTag);$($Entry.Seq)")
        $stop = Find-ClBytes $bytes $eMark $start
        if ($stop -ge 0) { $end = $stop }
        else {
            # the command never returned to a prompt mark; stop at the next command's mark
            $next = [Text.Encoding]::ASCII.GetBytes("`e]$($script:ClOsc);S;$($script:ClTag);$($Entry.Seq + 1)")
            $stop = Find-ClBytes $bytes $next $start
            if ($stop -ge 0) { $end = $stop }
        }
    }
    if ($end -le $start) { return '' }

    $segment = [byte[]]::new($end - $start)
    [Array]::Copy($bytes, $start, $segment, 0, $segment.Length)
    $lines = [System.Collections.Generic.List[string]]::new([string[]][ClipOut.VtRenderer]::Render($segment, $Entry.Cols, $Entry.Rows, $Entry.Row))
    if (-not $Raw) {
        while ($lines.Count -and -not $lines[0]) { $lines.RemoveAt(0) }
    }
    $lines -join [Environment]::NewLine
}
