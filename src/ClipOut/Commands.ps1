# Public commands.

function Copy-LastOutput {
    <#
    .SYNOPSIS
        Copies command output to the clipboard without running anything again.
    .DESCRIPTION
        With no argument, copies what the last command displayed.
        With "all", copies every command retained in this session's history, oldest
        first, each one introduced by its command line.
        Invoked through the alias chosen with Set-ClipboardOutputCommand (default: cot).
    .PARAMETER Scope
        last (default) or all.
    .PARAMETER Raw
        Keep leading and trailing blank lines (last only).
    .PARAMETER NoCommand
        With "all": leave out the "PS> command" lines and commands that printed nothing.
    .PARAMETER PassThru
        Also write the copied text to the pipeline.
    .EXAMPLE
        cot
    .EXAMPLE
        cot all
    .EXAMPLE
        cot config
        Asks for the command name and the keyboard shortcuts (the same as Invoke-ClipOutSetup).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)]
        [ValidateSet('last', 'all', 'config')]
        [string]$Scope = 'last',
        [switch]$Raw,
        [switch]$NoCommand,
        [switch]$PassThru
    )
    if ($Scope -eq 'config') { Invoke-ClipOutSetup; return }

    $exit = Get-Variable -Name LASTEXITCODE -Scope Global -ErrorAction Ignore
    try {
        if (-not $script:Cl.Active) {
            Write-Host 'Nothing to copy!' -ForegroundColor Yellow
            return
        }

        $all = $Scope -eq 'all'
        $text = if ($all) { Get-ClAllText -NoCommand:$NoCommand } else { Get-ClLastText -Raw:$Raw }

        if ([string]::IsNullOrWhiteSpace($text)) {
            Write-Host 'Nothing to copy!' -ForegroundColor Yellow
            if (-not $all -and $script:Cl.Last -and $script:Cl.Last.Gap) {
                Write-Host '  (a native program fed from a pipe, or with only "2>" redirected, wrote straight to the console)' -ForegroundColor DarkGray
            }
            return
        }
        try {
            Set-Clipboard -Value $text -ErrorAction Stop
        } catch {
            Write-Host "Could not write to the clipboard: $($_.Exception.Message)" -ForegroundColor Red
            return
        }

        Write-Host 'Copied!' -ForegroundColor Green
        if ($all) {
            $n = $script:Cl.History.Count
            $lines = ($text -split "\r?\n").Count
            Write-Host "  ($n command$(if ($n -ne 1) { 's' }), $lines line$(if ($lines -ne 1) { 's' }))" -ForegroundColor DarkGray
            if ($script:Cl.Dropped -gt 0) {
                Write-Host "  ($($script:Cl.Dropped) older command$(if ($script:Cl.Dropped -ne 1) { 's' }) not included: history keeps the last $(Get-ClHistoryLimit). Raise `$ClipOut.HistoryLimit to keep more.)" -ForegroundColor Yellow
            }
        } elseif ($IsWindows -and $script:Cl.Last.Tty) {
            Write-Host '  (this command ran attached to the console; its output was read back from the screen and may be incomplete)' -ForegroundColor DarkGray
        }
        if ($PassThru) { $text }
    } finally {
        if ($exit) { $global:LASTEXITCODE = $exit.Value }
    }
}

function Set-ClipboardOutputCommand {
    <#
    .SYNOPSIS
        Chooses the alias for Copy-LastOutput (default: cot) and remembers it.
    .DESCRIPTION
        Takes effect immediately and in every new session. The name must start with a
        letter and may contain letters, digits, "-" and "_" (at most 32 characters).
        A name that already belongs to another command is refused unless -Force is given.
    .EXAMPLE
        Set-ClipboardOutputCommand -Name copyout
    .EXAMPLE
        Set-ClipboardOutputCommand -Name cot
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, Position = 0)][string]$Name,
        [switch]$Force
    )

    $Name = $Name.Trim()
    $problem = Test-ClCommandName $Name
    if ($problem) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [ArgumentException]::new("'$Name' cannot be used as a command name. $problem"),
                'ClipOut.InvalidCommandName', 'InvalidArgument', $Name))
    }
    if ((Get-Command -Module ClipOut -ErrorAction Ignore).Name -contains $Name) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [ArgumentException]::new("'$Name' is one of ClipOut's own commands."),
                'ClipOut.InvalidCommandName', 'InvalidArgument', $Name))
    }
    $conflicts = @(Get-ClCommandConflict $Name)
    if ($conflicts -and -not $Force) {
        $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                [InvalidOperationException]::new("'$Name' is already in use ($($conflicts -join '; ')). Pick another name, or add -Force to take it over in your sessions."),
                'ClipOut.CommandNameConflict', 'ResourceExists', $Name))
    }
    if (-not $PSCmdlet.ShouldProcess($Name, 'Use as the clipboard command')) { return }

    $previous = $script:Cl.CommandName
    Register-ClAlias $Name
    $script:Config.CommandName = $Name
    try {
        Save-ClConfig $script:Config
    } catch {
        Write-Warning "The command is '$Name' for this session, but the setting could not be saved: $($_.Exception.Message)"
        return
    }
    if ($previous -and $previous -ne $Name) {
        Write-Host "Clipboard command: $previous -> $Name" -ForegroundColor Green
    } else {
        Write-Host "Clipboard command: $Name" -ForegroundColor Green
    }
}

function Get-ClipboardOutputCommand {
    <#
    .SYNOPSIS
        Shows the current name of the clipboard command.
    #>
    [CmdletBinding()]
    param()
    $script:Cl.CommandName
}

function Clear-ClipboardOutputHistory {
    <#
    .SYNOPSIS
        Forgets everything captured so far in this session.
    .DESCRIPTION
        After this, the clipboard command has nothing to copy until the next command runs.
    #>
    [CmdletBinding()]
    param()
    $script:Cl.History.Clear()
    $script:Cl.Last = $null
    $script:Cl.Dropped = 0
    # this very command must not become the first history entry
    if ($script:Cl.Pending) { $script:Cl.Pending.IsCl = $true }
    Write-Host 'History cleared.' -ForegroundColor Green
}

function Set-ClipOutKey {
    <#
    .SYNOPSIS
        Sets, switches off or resets the keyboard shortcuts. Remembered across sessions.
    .DESCRIPTION
        By default Alt+C copies the output of the last command and Alt+O copies every
        captured output, straight from the prompt. A key that already does something
        else in your session is never taken; Get-ClipOutKey shows what is active.
    .EXAMPLE
        Set-ClipOutKey -Last Ctrl+g -All Alt+g
    .EXAMPLE
        Set-ClipOutKey -Disable
    .EXAMPLE
        Set-ClipOutKey -Default
    #>
    [CmdletBinding(DefaultParameterSetName = 'Set')]
    param(
        [Parameter(ParameterSetName = 'Set')][string]$Last,
        [Parameter(ParameterSetName = 'Set')][string]$All,
        [Parameter(ParameterSetName = 'Set')][switch]$Enable,
        [Parameter(Mandatory, ParameterSetName = 'Disable')][switch]$Disable,
        [Parameter(Mandatory, ParameterSetName = 'Default')][switch]$Default
    )
    $keys = $script:Config.Keys
    if ($Default) { $keys.Enabled = $true; $keys.Last = $script:ClKeyDefaults.Last; $keys.All = $script:ClKeyDefaults.All }
    elseif ($Disable) { $keys.Enabled = $false }
    else {
        $next = @{ Last = $keys.Last; All = $keys.All }
        foreach ($name in 'Last', 'All') {
            if (-not $PSBoundParameters.ContainsKey($name)) { continue }
            $chord = ConvertTo-ClChord $PSBoundParameters[$name]
            if (-not $chord) {
                $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                        [ArgumentException]::new("'$($PSBoundParameters[$name])' is not a key. Write it like Alt+c, Alt+o or F8."),
                        'ClipOut.InvalidKey', 'InvalidArgument', $PSBoundParameters[$name]))
            }
            $next[$name] = $chord
        }
        if ((ConvertTo-ClChord $next.Last) -ceq (ConvertTo-ClChord $next.All)) {
            $PSCmdlet.ThrowTerminatingError([System.Management.Automation.ErrorRecord]::new(
                    [ArgumentException]::new('The two shortcuts need different keys.'), 'ClipOut.InvalidKey', 'InvalidArgument', $next.Last))
        }
        $keys.Last = $next.Last; $keys.All = $next.All
        if ($Enable -or $PSBoundParameters.ContainsKey('Last') -or $PSBoundParameters.ContainsKey('All')) { $keys.Enabled = $true }
    }
    try { Save-ClConfig $script:Config } catch { Write-Warning "The shortcuts could not be saved: $($_.Exception.Message)" }
    Register-ClKeys
    Get-ClipOutKey
}

function Get-ClipOutKey {
    <#
    .SYNOPSIS
        Shows the keyboard shortcuts and whether each is active in this session.
    #>
    [CmdletBinding()]
    param()
    $keys = $script:Config.Keys
    foreach ($pair in @(@('last', 'Copy last output', $keys.Last), @('all', 'Copy all output', $keys.All))) {
        $active = [bool](@($script:Cl.Keys) | Where-Object { $_.Scope -eq $pair[0] -and -not $_.Twin })
        $note = if (-not $keys.Enabled) { 'shortcuts are switched off' }
        elseif ($script:Cl.KeyNotes.ContainsKey($pair[0])) { $script:Cl.KeyNotes[$pair[0]] }
        elseif (-not $script:Cl.Active) { 'ClipOut is not active in this session' }
        else { '' }
        [pscustomobject]@{ Action = $pair[1]; Key = $pair[2]; Active = $active; Note = $note }
    }
}

function Set-ClEngine {
    <#
    .SYNOPSIS
        Chooses how output is recorded: Auto (default), Pty or Transcript. Applies to new windows.
    .DESCRIPTION
        Auto and Pty run each new shell inside a recorded pseudo-terminal, so every program
        keeps a real terminal. Transcript uses PowerShell's transcript instead and runs
        native programs through PowerShell; use it if the recorder misbehaves in your terminal.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][ValidateSet('Auto', 'Pty', 'Transcript')][string]$Engine)
    $script:Config.Engine = $Engine
    Save-ClConfig $script:Config
    Write-Host "Engine: $Engine (new PowerShell windows; this one stays on $($script:Cl.Engine))" -ForegroundColor Green
}

function Set-ClMode {
    <#
    .SYNOPSIS
        Transcript engine only: Auto (default) | Redirect | Tty. Takes effect from the next command, for this session.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][ValidateSet('Auto', 'Redirect', 'Tty')][string]$Mode)
    $global:ClipOut.Mode = $Mode
}

function live {
    <#
    .SYNOPSIS
        Runs one command attached to the real console: live npm init
    #>
    if ($args.Count -eq 0) { return }
    $c, $rest = $args
    & $c @rest
}

function Get-ClState {
    <#
    .SYNOPSIS
        Diagnostic snapshot (used by the tests and useful in bug reports).
    #>
    [CmdletBinding()]
    param()
    [pscustomobject]@{
        Active       = $script:Cl.Active
        Version      = "$($ExecutionContext.SessionState.Module.Version)"
        Command      = $script:Cl.CommandName
        Variable     = $(if ($script:Cl.VarName) { '$' + $script:Cl.VarName } else { '' })
        Engine       = $script:Cl.Engine
        Markers      = $script:Cl.Markers
        Mode         = $global:ClipOut.Mode
        HistoryCount = $script:Cl.History.Count
        HistoryLimit = Get-ClHistoryLimit
        Dropped      = $script:Cl.Dropped
        Transcript   = $script:Cl.Path
        ConfigFile   = Join-Path (Get-ClConfigDir) 'config.json'
        Pending      = $script:Cl.Pending
        Last         = $script:Cl.Last
    }
}
