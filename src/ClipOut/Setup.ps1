# The two questions about the command name and the keyboard shortcuts, asked in the
# terminal. Used by `Invoke-ClipOutSetup` (`cot config`) and by install.ps1.

function Write-ClUi([string]$Text) { $Host.UI.Write($Text) }      # not [Console]::Out: a legacy console code page would turn the symbols into '?'
function Format-ClUi([string]$Text, [string]$Code) { "$([char]27)[${Code}m$Text$([char]27)[0m" }
function Get-ClGlyph {
    if (-not $IsWindows -or $env:WT_SESSION -or $env:TERM_PROGRAM) { @{ Ok = [string][char]0x2714; Ptr = [string][char]0x276F } } else { @{ Ok = '+'; Ptr = '>' } }
}
function Format-ClKey([string]$Chord) {
    # 'Alt+c' -> 'Alt+C': letters are shown in upper case; either case works
    $parts = @($Chord -split '\+')
    if ($parts[-1] -cmatch '^[a-z]$') { $parts[-1] = $parts[-1].ToUpperInvariant() }
    $parts -join '+'
}

function Read-ClAnswer([string]$Label, [string]$Default, [scriptblock]$Check) {
    $esc = [char]27; $glyph = Get-ClGlyph; $ask = Format-ClUi '?' '1;36'
    # one line of text, already filled in; Enter accepts it
    $buf = $Default; $note = ''
    while ($true) {
        $hint = if ($buf -ceq $Default) { '  Enter to accept, or edit it' } else { '' }
        Write-ClUi "`r$esc[2K  $ask $(Format-ClUi $Label 1)  $(Format-ClUi $buf 36)$(Format-ClUi $hint 90)"
        Write-ClUi "`n`r$esc[2K$(if ($note) { '    ' + (Format-ClUi $note 33) })$esc[1A`r$esc[$(8 + $Label.Length + $buf.Length - 1)C"
        $k = [Console]::ReadKey($true)
        if ($k.Key -eq 'Enter') {
            $value = if ($buf.Trim()) { $buf.Trim() } else { $Default }
            $note = "$(& $Check $value)"
            if (-not $note) { Write-ClUi "`r$esc[J  $(Format-ClUi $glyph.Ok 32) $(Format-ClUi $Label 1)  $(Format-ClUi $value 36)`n"; return $value }
            $buf = $value
        }
        elseif ($k.Key -eq 'Backspace') { if ($buf.Length) { $buf = $buf.Substring(0, $buf.Length - 1) }; $note = '' }
        elseif ($k.Key -eq 'Escape') { $buf = $Default; $note = '' }
        elseif (-not [char]::IsControl($k.KeyChar) -and $k.KeyChar -ne ' ' -and $buf.Length -lt 32) { $buf += $k.KeyChar; $note = '' }
    }
}
function Read-ClChoice([string]$Label, [object[]]$Options) {
    $esc = [char]27; $glyph = Get-ClGlyph; $ask = Format-ClUi '?' '1;36'
    # a list; arrows (or j/k, or the number) move, Enter chooses
    $index = 0; $n = $Options.Count
    Write-ClUi "$esc[?25l"
    try {
        Write-ClUi "  $ask $(Format-ClUi $Label 1)  $(Format-ClUi 'arrows to move, Enter to choose' 90)`n"
        $first = $true
        while ($true) {
            if (-not $first) { Write-ClUi "$esc[${n}A" }
            $first = $false
            $room = [Math]::Max(20, $(try { [Console]::WindowWidth } catch { 80 }) - 6)
            for ($i = 0; $i -lt $n; $i++) {
                $text = "$($Options[$i].Text)"; $hint = "$($Options[$i].Hint)"
                if ($text.Length -gt $room) { $text = $text.Substring(0, $room) }
                if ($text.Length + 2 + $hint.Length -gt $room) { $hint = '' }
                $line = if ($i -eq $index) { "  $(Format-ClUi $glyph.Ptr 36) $(Format-ClUi $text '1;36')" } else { "    $text" }
                if ($hint) { $line += "  $(Format-ClUi $hint 90)" }
                Write-ClUi "`r$esc[2K$line`n"
            }
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter') { break }
            elseif ($k.Key -in 'UpArrow', 'K') { $index = ($index + $n - 1) % $n }
            elseif ($k.Key -in 'DownArrow', 'J', 'Tab') { $index = ($index + 1) % $n }
            elseif ($k.KeyChar -match '^[1-9]$' -and [int]"$($k.KeyChar)" -le $n) { $index = [int]"$($k.KeyChar)" - 1 }
        }
        Write-ClUi "$esc[$($n + 1)A`r$esc[J  $(Format-ClUi $glyph.Ok 32) $(Format-ClUi $Label 1)  $(Format-ClUi $Options[$index].Short 36)`n"
    }
    finally { Write-ClUi "$esc[?25h" }
    $index
}
function Read-ClChord([string]$Label, [string]$Default, [string]$Taken, [hashtable]$Bound) {
    $esc = [char]27; $glyph = Get-ClGlyph; $ask = Format-ClUi '?' '1;36'
    # the user presses the keys they want; Enter keeps the suggestion
    $note = ''
    Write-ClUi "$esc[?25l"
    try {
        while ($true) {
            Write-ClUi "`r$esc[2K  $ask $(Format-ClUi $Label 1)  $(Format-ClUi "press the keys, or Enter for $(Format-ClKey $Default)" 90)"
            Write-ClUi "`n`r$esc[2K$(if ($note) { '    ' + (Format-ClUi $note 33) })$esc[1A`r"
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
                    $chord = ConvertTo-ClChord ((@($mods) + $part) -join '+')
                }
                if (-not $chord) { $note = 'Hold Ctrl or Alt and press a letter or a digit, or press a function key.'; continue }
            }
            if ($chord -ceq $Taken) { $note = "$(Format-ClKey $chord) is the other shortcut. Press different keys."; continue }
            if ($Bound.ContainsKey($chord) -and $Bound[$chord] -notlike 'ClipOut*') { $note = "$(Format-ClKey $chord) already runs $($Bound[$chord]) in PowerShell. Press different keys."; continue }
            Write-ClUi "`r$esc[J  $(Format-ClUi $glyph.Ok 32) $(Format-ClUi $Label 1)  $(Format-ClUi (Format-ClKey $chord) 36)`n"
            return $chord
        }
    }
    finally { Write-ClUi "$esc[?25h" }
}


function Invoke-ClipOutSetup {
    <#
    .SYNOPSIS
        Asks for the command name, the keyboard shortcuts and the last-output variable, and saves the answers.
    .DESCRIPTION
        Three questions, answered in the terminal: the command name (filled in, editable),
        the shortcuts (use the defaults, press your own keys, or none) and the variable
        that holds the last output ($__, another name, or none). Enter accepts what
        is shown. The same as `cot config`. The answers apply at once and to new sessions.
    .EXAMPLE
        cot config
    #>
    [CmdletBinding()]
    param(
        # Do not ask for the command name.
        [switch]$SkipName,
        # Do not ask about the shortcuts.
        [switch]$SkipShortcuts,
        # Do not ask about the variable.
        [switch]$SkipVariable,
        # Do not report keys that could not be bound.
        [switch]$Quiet
    )
    $terminal = $false
    try { $terminal = $Host.Name -eq 'ConsoleHost' -and [Environment]::UserInteractive -and -not [Console]::IsInputRedirected -and -not [Console]::IsOutputRedirected } catch { }
    if (-not $terminal) {
        Write-Warning 'ClipOut setup asks its questions in a terminal. Without one, use Set-ClipboardOutputCommand and Set-ClipOutKey.'
        return
    }
    try {
        Write-Host ''
        if (-not $SkipName) {
            $current = $script:Cl.CommandName
            $picked = Read-ClAnswer 'Command name' $current {
                param($value)
                $problem = Test-ClCommandName $value
                if ($problem) { return $problem }
                if ((Get-Command -Module ClipOut -ErrorAction Ignore).Name -contains $value) { return "'$value' is one of ClipOut's own commands." }
                $conflicts = @(Get-ClCommandConflict $value)
                if ($conflicts) { return "'$value' already exists here ($($conflicts[0])). Pick another name." }
            }
            if ($picked -cne $current) { Set-ClipboardOutputCommand -Name $picked 6>$null | Out-Null }
        }
        if (-not $SkipShortcuts) {
            $defaults = $script:ClKeyDefaults
            $choice = Read-ClChoice 'Keyboard shortcuts' @(
                @{ Text = "Use $(Format-ClKey $defaults.Last) and $(Format-ClKey $defaults.All)"; Hint = 'last output / everything'; Short = "$(Format-ClKey $defaults.Last) copies the last output, $(Format-ClKey $defaults.All) copies everything" }
                @{ Text = 'Choose my own keys'; Hint = ''; Short = 'my own keys' }
                @{ Text = 'No shortcuts'; Hint = 'only the command'; Short = 'none' }
            )
            if ($choice -eq 0) { Set-ClipOutKey -Default | Out-Null }
            elseif ($choice -eq 2) { Set-ClipOutKey -Disable | Out-Null }
            else {
                $bound = [hashtable]::new([StringComparer]::Ordinal)
                try { foreach ($h in Get-PSReadLineKeyHandler -Bound) { $bound[$h.Key] = $h.Function } } catch { }
                $keyLast = Read-ClChord 'Copy the last output' $defaults.Last '' $bound
                $suggest = if ($keyLast -cne $defaults.All) { $defaults.All } else { $defaults.Last }
                $keyAll = Read-ClChord 'Copy everything' $suggest $keyLast $bound
                Set-ClipOutKey -Last $keyLast -All $keyAll | Out-Null
            }
        }
        if (-not $SkipVariable) {
            $std = $script:ClVarDefaults.Name
            $choice = Read-ClChoice 'Last output as a variable' @(
                @{ Text = "Use `$$std"; Hint = "`$$std | Select-String error"; Short = "`$$std" }
                @{ Text = 'Another name'; Hint = ''; Short = 'another name' }
                @{ Text = 'No variable'; Hint = 'only the clipboard'; Short = 'none' }
            )
            if ($choice -eq 0) { Set-ClipOutVariable -Default | Out-Null }
            elseif ($choice -eq 2) { Set-ClipOutVariable -Disable | Out-Null }
            else {
                $start = if ($script:Config.Variable.Name -ne $std) { $script:Config.Variable.Name } else { 'out' }
                $picked = Read-ClAnswer 'Variable name, without the $' $start {
                    param($value)
                    $problem = Test-ClVariableName $value
                    if ($problem) { return $problem }
                    $state = Get-ClGlobalState
                    $old = if ($state -and $script:Cl.Active -and $value -ne $script:Cl.VarName) { $state.PSVariable.Get($value) }
                    if ($old -and $old.GetType().FullName -ne 'ClipOut.LazyVariable') { return "`$$value already exists in this session. Pick another name." }
                }
                Set-ClipOutVariable -Name $picked | Out-Null
            }
        }
        Write-Host ''
    }
    catch { Write-Host "`n  That answer could not be saved: $($_.Exception.Message)" -ForegroundColor Yellow; return }
    if (-not $Quiet -and $script:Cl.Active) {
        foreach ($r in @(Get-ClipOutKey)) { if (-not $r.Active -and $r.Note -and $script:Config.Keys.Enabled) { Write-Host "  $($r.Note). Pick another with Set-ClipOutKey." -ForegroundColor Yellow } }
    }
}
