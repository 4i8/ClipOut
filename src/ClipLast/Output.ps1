# Turning a slice of the transcript into the text a command displayed.

$script:AnsiRx = [regex]'\x1b\[[0-9;?<=>!]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(\x07|\x1b\\)|\x1b[@-Z\\^_=>78]'

function ConvertTo-ClLines([string]$Text) {
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($l in ($Text -split "\r?\n")) {
        $l = $script:AnsiRx.Replace($l, '')
        if ($l.Contains("`r")) {
            # progress-style output: keep what the last carriage return left on the line
            $parts = $l.TrimEnd("`r").Split("`r")
            $l = $parts[-1]
        }
        $list.Add($l.TrimEnd())
    }
    , $list
}

function Test-ClBlock($Lines, [int]$At, $Block) {
    if ($At -lt 0 -or $At + $Block.Count -gt $Lines.Count) { return $false }
    for ($k = 0; $k -lt $Block.Count; $k++) {
        if (-not [string]::Equals($Lines[$At + $k], $Block[$k], [StringComparison]::Ordinal)) { return $false }
    }
    $true
}

function Get-ClTail([string]$s) {
    $i = $s.IndexOf(': ')
    if ($i -lt 0) { return $null }
    $s.Substring($i + 2)
}

function Test-ClVariant($Lines, [int]$At, $Block) {
    # The engine's early transcript copy of an error can differ from the displayed
    # one in its "Name: " prefix ("Write-Error: x" vs "f: x", "x" vs "Exception: x").
    if ($At -lt 0 -or $At + $Block.Count -gt $Lines.Count) { return $false }
    for ($k = 1; $k -lt $Block.Count; $k++) {
        if ($Lines[$At + $k] -cne $Block[$k]) { return $false }
    }
    $dTail = Get-ClTail $Block[0]
    if ($null -eq $dTail) { return $false }
    $pTail = Get-ClTail $Lines[$At]
    ($Lines[$At] -ceq $dTail) -or ($null -ne $pTail -and $pTail -ceq $dTail)
}

function Remove-ClErrorEcho($Lines, $Errors) {
    # While transcribing, PowerShell writes every error twice: once when it is raised
    # and once when it is displayed. We know which errors were displayed (the format
    # view reports them), so we can find each one and drop its twin.
    for ($i = $Lines.Count - 1; $i -ge 0; $i--) {
        if ($Lines[$i] -match 'TerminatingError\([^)"]*\): "') { $Lines.RemoveAt($i) }
    }
    if (-not $Errors -or $Errors.Count -eq 0) { return }

    $width = try { [Math]::Max(40, $Host.UI.RawUI.BufferSize.Width) } catch { 120 }
    $saved = $global:__ClErrorSink
    $global:__ClErrorSink = $null
    try {
        $cursor = 0
        foreach ($e in $Errors) {
            $d = ConvertTo-ClLines (($e | Out-String -Width $width))
            while ($d.Count -and -not $d[0]) { $d.RemoveAt(0) }
            while ($d.Count -and -not $d[$d.Count - 1]) { $d.RemoveAt($d.Count - 1) }
            $n = $d.Count
            if ($n -eq 0) { continue }
            for ($i = $cursor; $i -le $Lines.Count - $n; $i++) {
                if (-not (Test-ClBlock $Lines $i $d)) { continue }
                if (Test-ClBlock $Lines ($i + $n) $d) {
                    $Lines.RemoveRange($i, $n); $cursor = $i + $n
                } elseif ($i - $n -ge $cursor -and (Test-ClVariant $Lines ($i - $n) $d)) {
                    $Lines.RemoveRange($i - $n, $n); $cursor = $i
                } else {
                    $cursor = $i + $n
                }
                break
            }
        }
    } finally { $global:__ClErrorSink = $saved }
}

function Get-ClEntryText([hashtable]$Entry, [switch]$Raw) {
    if ($Entry.Engine -eq 'Pty') {
        $text = Get-ClPtyEntryText $Entry -Raw:$Raw
        if ($Raw) { return $text }
        return $text.TrimEnd()
    }
    $last = $Entry
    $text = Read-ClSlice $last.Start $last.End
    if (-not $text) { return '' }
    $lines = ConvertTo-ClLines $text
    if ($lines.Count -and $lines[$lines.Count - 1] -eq '') { $lines.RemoveAt($lines.Count - 1) }

    # Drop the "PS C:\> command" echo (prompt text + the command, possibly several lines).
    $cmd = @($last.Text -split "\r?\n" | ForEach-Object { $_.TrimEnd() })
    $firstLine = $cmd[0]
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i].EndsWith($firstLine, [StringComparison]::Ordinal)) {
            $lines.RemoveRange(0, [Math]::Min($lines.Count, $i + $cmd.Count))
            break
        }
    }

    Remove-ClErrorEcho $lines $last.Errors

    if (-not $Raw) {
        while ($lines.Count -and -not $lines[0]) { $lines.RemoveAt(0) }
        while ($lines.Count -and -not $lines[$lines.Count - 1]) { $lines.RemoveAt($lines.Count - 1) }
    }
    $lines -join [Environment]::NewLine
}

function Get-ClLastText([switch]$Raw) {
    if (-not $script:Cl.Last) { return $null }
    Get-ClEntryText $script:Cl.Last -Raw:$Raw
}

function Get-ClAllText([switch]$NoCommand) {
    # Every retained command, oldest first. Each block is the command line behind a
    # neutral "PS> " (continuation lines behind ">> "), then exactly what it displayed.
    $blocks = foreach ($e in $script:Cl.History) {
        $text = Get-ClEntryText $e
        if ($NoCommand) {
            if (-not [string]::IsNullOrWhiteSpace($text)) { $text }
            continue
        }
        $cmd = @($e.Text -split "\r?\n")
        $head = @("PS> $($cmd[0])") + @($cmd | Select-Object -Skip 1 | ForEach-Object { ">> $_" })
        if ([string]::IsNullOrWhiteSpace($text)) { $head -join [Environment]::NewLine }
        else { ($head + $text) -join [Environment]::NewLine }
    }
    @($blocks) -join ([Environment]::NewLine * 2)
}
