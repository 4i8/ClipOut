# Recording: the private transcript, the accepted-line hook, the prompt hook and the
# switches that decide how native programs are started.

function Get-ClLength {
    # Real length of the transcript, read through a handle (directory metadata lags on NTFS).
    try {
        $fs = [IO.File]::Open($script:Cl.Path, 'Open', 'Read', 'ReadWrite, Delete')
        try { return $fs.Length } finally { $fs.Dispose() }
    } catch { return -1L }
}

function Get-ClSettledLength {
    # The transcript is flushed by a background task; wait until it stops growing.
    $len = Get-ClLength
    for ($i = 0; $i -lt 12; $i++) {
        [Threading.Thread]::Sleep(8)
        $next = Get-ClLength
        if ($next -eq $len) { break }
        $len = $next
    }
    $len
}

function Read-ClSlice([long]$Start, [long]$End) {
    if ($End -le $Start) { return '' }
    $fs = [IO.File]::Open($script:Cl.Path, 'Open', 'Read', 'ReadWrite, Delete')
    try {
        if ($End -gt $fs.Length) { $End = $fs.Length }
        $buf = [byte[]]::new($End - $Start)
        [void]$fs.Seek($Start, 'Begin')
        $read = 0
        while ($read -lt $buf.Length) {
            $n = $fs.Read($buf, $read, $buf.Length - $read)
            if ($n -le 0) { break }
            $read += $n
        }
        [Text.Encoding]::UTF8.GetString($buf, 0, $read)
    } finally { $fs.Dispose() }
}

function Start-ClTranscript {
    try {
        Start-Transcript -LiteralPath $script:Cl.Path -Append -UseMinimalHeader -ErrorAction Stop | Out-Null
        return $true
    } catch { return $false }
}

function Test-ClTranscriptAlive {
    # $true / $false, or $null when this build does not let us look.
    # (Starting a second transcript on the same file would corrupt it, so we only
    # restart when we positively know ours is gone.)
    try {
        $flags = [Reflection.BindingFlags]'Instance, NonPublic, Public'
        $data = [System.Management.Automation.Host.PSHostUserInterface].GetProperty('TranscriptionData', $flags).GetValue($Host.UI)
        $list = $data.GetType().GetProperty('Transcripts', $flags).GetValue($data)
        foreach ($t in $list) {
            $path = $t.GetType().GetProperty('Path', $flags).GetValue($t)
            if ([string]::Equals($path, $script:Cl.Path, [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        return $false
    } catch { return $null }
}

function Resolve-ClName([string]$Name) {
    # alias chain -> leaf name without extension
    for ($i = 0; $i -lt 5 -and $Name; $i++) {
        $a = $ExecutionContext.InvokeCommand.GetCommand($Name, 'Alias')
        if (-not $a) { break }
        $Name = $a.Definition
    }
    if (-not $Name) { return '' }
    $leaf = ($Name -split '[\\/]')[-1]
    $leaf -replace '\.(exe|cmd|bat|com|ps1)$', ''
}

function Get-ClLineInfo([string]$Line) {
    # Decide from the command line alone: is it `cl`? does it need a real terminal?
    $info = @{ IsCl = $false; Tty = $false; Gap = $false }
    $tokens = $null; $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Line, [ref]$tokens, [ref]$errs)
    $cmds = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    $first = $true
    foreach ($c in $cmds) {
        $raw = $c.GetCommandName()
        if (-not $raw) { $first = $false; continue }
        $name = Resolve-ClName $raw
        if ($first -and $name -eq 'Copy-LastOutput') { $info.IsCl = $true }
        $first = $false

        $argText = ($c.CommandElements | Select-Object -Skip 1 | ForEach-Object { $_.Extent.Text }) -join ' '
        if ($global:ClipLast.TtyCommands.Contains($name)) { $info.Tty = $true }
        elseif (-not $argText -and $global:ClipLast.TtyWhenBare.Contains($name)) { $info.Tty = $true }
        else {
            $full = ("$name $argText").Trim()
            foreach ($p in $global:ClipLast.TtyPatterns) {
                if ($full -match $p) { $info.Tty = $true; break }
            }
        }

        # A native program whose stdin comes from the pipeline (`... | tool`) or that has
        # only stderr redirected (`tool 2>$null`) is started with its stdout connected
        # straight to the console; the transcript never sees it. (On Windows the
        # AlwaysCaptureApplicationIO lever is meant to close this gap.)
        $toErr = $false; $toOut = $false
        foreach ($r in $c.Redirections) {
            if ($r -is [System.Management.Automation.Language.FileRedirectionAst]) {
                if ($r.FromStream -eq 'Error') { $toErr = $true }
                if ($r.FromStream -in 'Output', 'All') { $toOut = $true }
            } else { $toOut = $true }   # 2>&1
        }
        $pipe = $c.Parent -as [System.Management.Automation.Language.PipelineAst]
        $isLast = $pipe -and $pipe.PipelineElements[$pipe.PipelineElements.Count - 1] -eq $c
        $piped = $isLast -and $pipe.PipelineElements.Count -gt 1
        if ((($toErr -and -not $toOut) -or ($piped -and -not $toOut)) -and
            $ExecutionContext.InvokeCommand.GetCommand((Resolve-ClName $raw), 'Application')) {
            $info.Gap = $true
        }
    }
    $info
}

function Set-ClNativeCapture([bool]$Redirect) {
    # Windows only. PowerShell has two ways to run a console program while transcribing:
    #  - attached to the console, then "screen-scrape" the buffer afterwards, or
    #  - with stdout/stderr redirected through the pipeline (what it does on Linux/macOS).
    # Which one is used is decided by two engine statics. We flip them per command line.
    if (-not $IsWindows) { return }
    if ($null -eq $script:Cl.Levers) {
        $lev = @{ Scrape = $null; Always = $null }
        try {
            $asm = [psobject].Assembly
            $lev.Scrape = $asm.GetType('System.Management.Automation.NativeCommandProcessor').
                GetField('s_supportScreenScrape', [Reflection.BindingFlags]'NonPublic, Static')
            $lev.Always = $asm.GetType('System.Management.Automation.ConsoleVisibility').
                GetProperty('AlwaysCaptureApplicationIO', [Reflection.BindingFlags]'Public, NonPublic, Static')
        } catch { }
        $script:Cl.Levers = $lev
        if (-not $lev.Scrape -and -not $script:Cl.Warned) {
            $script:Cl.Warned = $true
            Write-Warning 'ClipLast: this PowerShell build has no screen-scrape switch; native output is captured from the screen only (may be incomplete).'
        }
    }
    try {
        if ($script:Cl.Levers.Scrape) {
            # $false -> redirect; $null -> let the engine probe the console again (-> attached)
            $script:Cl.Levers.Scrape.SetValue($null, $(if ($Redirect) { $false } else { $null }))
        }
        if ($script:Cl.Levers.Always) { $script:Cl.Levers.Always.SetValue($null, $Redirect) }
    } catch { }
}

function Install-ClPrompt {
    # Wrapping the prompt lets us note where a command's output ended, before the prompt
    # is drawn (themed prompts would otherwise be copied as the last line of the output).
    # Re-applied whenever something replaces `prompt`.
    $cur = $function:global:prompt
    if (-not $cur) { return }
    if ($cur.Module -and $cur.Module.Name -eq $ExecutionContext.SessionState.Module.Name) { return }
    $script:Cl.OrigPrompt = $cur
    Set-Item -Path function:global:prompt -Value {
        $ok = $?                                   # must be first: prompts often show $?
        try {
            $script:Cl.PromptMark = if ($script:Cl.Engine -eq 'Pty') {
                if ($script:Cl.Pending) { Write-ClMark 'E' $script:Cl.Pending.Seq } else { -1L }
            } else { Get-ClSettledLength }
        } catch { }
        if (-not $ok) { Write-Error 'x' -ErrorAction Ignore }   # hand the original prompt the same $?
        & $script:Cl.OrigPrompt
    }
}

function Get-ClHistoryLimit {
    $limit = 0
    if ([int]::TryParse([string]$global:ClipLast.HistoryLimit, [ref]$limit) -and $limit -ge 1) { return $limit }
    $script:ClDefaults.HistoryLimit
}

function Invoke-ClAccept([string]$Line) {
    # Runs every time a command line is accepted, before it executes.
    if ($script:Cl.Engine -eq 'Pty') { Invoke-ClPtyAccept $Line; return }
    $s = $script:Cl
    $now = Get-ClSettledLength
    $p = $s.Pending

    if ($p -and $now -ge 0 -and $now -eq $p.Start) {
        # The previous command did not even leave its echo. Most likely our transcript
        # was stopped (e.g. the user ran Stop-Transcript); if so, start it again.
        if ((Test-ClTranscriptAlive) -eq $false) {
            [void](Start-ClTranscript)
            $now = Get-ClSettledLength
            $p = $null
        }
    }
    if ($p -and -not $p.IsCl) {
        $end = if ($s.PromptMark -ge $p.Start -and $s.PromptMark -le $now) { $s.PromptMark } else { $now }
        $entry = @{
            Engine = 'Transcript'; Start = $p.Start; End = $end; Text = $p.Text; Tty = $p.Tty
            Gap = $p.Gap; Errors = $global:__ClErrorSink
        }
        $s.Last = $entry
        $s.History.Add($entry)
        $limit = Get-ClHistoryLimit
        while ($s.History.Count -gt $limit) { $s.History.RemoveAt(0); $s.Dropped++ }
    }

    $info = try { Get-ClLineInfo $Line } catch { @{ IsCl = $false; Tty = $false; Gap = $false } }
    $tty = switch ($global:ClipLast.Mode) {
        'Tty'      { $true }
        'Redirect' { $false }
        default    { $info.Tty }
    }
    $s.Pending = @{ Start = $now; Text = $Line; IsCl = $info.IsCl; Tty = $tty; Gap = $info.Gap }
    if (-not $info.IsCl) {
        $global:__ClErrorSink = [System.Collections.Generic.List[object]]::new()
    }
    Set-ClNativeCapture (-not $tty)
    $s.PromptMark = -1L
    try { Install-ClPrompt } catch { }
}

function Initialize-ClipLast {
    if ($script:Cl.Active) { return }
    if ($Host.Name -ne 'ConsoleHost') { return }
    # one-shot invocations (pwsh -c ..., pwsh -File ...) are left alone
    $argv = [Environment]::GetCommandLineArgs() | Select-Object -Skip 1
    $oneShot = $argv | Where-Object { $_ -match '^[-/](c|command|f|file|e|ec|encodedcommand|cwa|commandwithargs)$' }
    if ($oneShot -and -not ($argv -match '^[-/]noe(xit)?$')) { return }
    if ([Console]::IsInputRedirected) { return }

    try { Import-Module PSReadLine -Global -ErrorAction Stop } catch {
        Write-Warning 'ClipLast: PSReadLine is not available, cl is disabled.'
        return
    }

    $root = Get-ClDataDir
    [void][IO.Directory]::CreateDirectory($root)

    # remove recordings of sessions that no longer exist
    foreach ($f in [IO.Directory]::GetFiles($root, '*.log')) {
        if ([IO.Path]::GetFileName($f) -match '^(?:session|pty)-(\d+)\.log$') {
            $alive = $false
            try { $alive = (Get-Process -Id ([int]$Matches[1]) -ErrorAction Stop).ProcessName -match 'pwsh|powershell' } catch { }
            if (-not $alive) { try { [IO.File]::Delete($f) } catch { } }
        }
    }

    # Preferred engine: the terminal recorder. Either we are already inside one, or this
    # is shell start-up and we re-host the shell in one (which does not return).
    if ((Get-ClEnginePreference) -ne 'Transcript') {
        $inside = $false
        try { $inside = Initialize-ClPty } catch { $inside = $false }
        if (-not $inside -and (Test-ClStartup)) { [void](Start-ClProxy) }
        if ($inside) {
            if (-not (Install-ClReadLineHook)) { return }
            Install-ClPrompt
            $script:Cl.Active = $true
            return
        }
    }

    # Fallback engine: PowerShell's transcript.
    $script:Cl.Engine = 'Transcript'
    $script:Cl.Path = Join-Path $root "session-$PID.log"
    # When the module is re-imported in the same window (an update, Import-Module -Force)
    # the transcript of the previous instance is still running on this file. Keep using
    # it: the file is locked, and a second transcript on it would garble the recording.
    $alive = Test-ClTranscriptAlive
    if ($alive -ne $true) {
        $removed = $true
        try {
            if (Test-Path -LiteralPath $script:Cl.Path) { Remove-Item -LiteralPath $script:Cl.Path -Force -ErrorAction Stop }
        } catch { $removed = $false }
        # could not look inside the engine and the file is locked: it is ours and running
        $reuse = ($null -eq $alive) -and -not $removed
        if (-not $reuse -and -not (Start-ClTranscript)) {
            Write-Warning 'ClipLast: could not start the capture transcript, the clipboard command is disabled.'
            return
        }
    }

    # Tell us which errors actually get displayed (see Remove-ClErrorEcho). We clone the
    # live ErrorRecord view and append one expression that outputs nothing.
    try {
        $fmt = Join-Path $root "ErrorView-$PID.format.ps1xml"
        $fd = Get-FormatData -TypeName System.Management.Automation.ErrorRecord -PowerShellVersion $PSVersionTable.PSVersion
        Export-FormatData -InputObject $fd -Path $fmt -IncludeScriptBlock -Force
        $xml = [xml](Get-Content -LiteralPath $fmt -Raw)
        $item = @($xml.SelectNodes('//CustomEntry/CustomItem'))[-1]
        $eb = $xml.CreateElement('ExpressionBinding'); $sb = $xml.CreateElement('ScriptBlock')
        $sb.InnerText = 'if ($null -ne $global:__ClErrorSink -and $global:__ClErrorSink.Count -lt 500) { $global:__ClErrorSink.Add($_) }'
        [void]$eb.AppendChild($sb); [void]$item.AppendChild($eb)
        $xml.Save($fmt)
        Update-FormatData -PrependPath $fmt
        try { [IO.File]::Delete($fmt) } catch { }
    } catch { }
    $global:__ClErrorSink = [System.Collections.Generic.List[object]]::new()

    if ($IsWindows -and $global:ClipLast.Utf8) {
        try { [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false) } catch { }
    }

    if (-not (Install-ClReadLineHook)) { return }
    Install-ClPrompt
    Set-ClNativeCapture ($global:ClipLast.Mode -ne 'Tty')
    $script:Cl.Active = $true
}

function Install-ClReadLineHook {
    # Hook "a command line was accepted". The console host runs the command named
    # PSConsoleHostReadLine to read each line. A global ALIAS with that name wins over
    # the function, so our reader is called first and then calls whatever function is
    # current. Replacing the function instead would not survive a profile that imports
    # PSReadLine (or a shell-integration script) after ClipLast: that re-defines it.
    if (-not $function:global:PSConsoleHostReadLine) {
        Write-Warning 'ClipLast: PSConsoleHostReadLine not found, the clipboard command is disabled.'
        return $false
    }
    Set-Item -Path function:global:__ClipLastReadLine -Value {
        [System.Diagnostics.DebuggerHidden()]
        param()
        $ok = $?
        try { Install-ClPrompt } catch { }                       # a theme may have replaced `prompt`
        if (-not $ok) { Write-Error 'x' -ErrorAction Ignore }    # hand PSReadLine the same $?
        $line = & $function:global:PSConsoleHostReadLine
        try { if (-not [string]::IsNullOrWhiteSpace($line)) { Invoke-ClAccept $line } } catch { }
        $line
    }
    Set-Alias -Name PSConsoleHostReadLine -Value __ClipLastReadLine -Scope Global -Force
    $true
}
