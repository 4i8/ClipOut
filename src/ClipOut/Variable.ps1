# The last output as a variable ($__ unless renamed): the text `cot` would copy, as
# lines, computed when the variable is read. Nothing is rendered until someone asks.

$script:ClVarDefaults = @{ Enabled = $true; Name = '__' }

# names PowerShell itself uses; never taken, not even with -Force
$script:ClVarReserved = @(
    '_', 'PSItem', 'args', 'input', 'this', 'null', 'true', 'false', 'Error', 'PID', 'PWD', 'HOME', 'Host', 'PROFILE',
    'PSVersionTable', 'LASTEXITCODE', 'Matches', 'MyInvocation', 'PSCmdlet', 'PSScriptRoot', 'PSCommandPath',
    'PSBoundParameters', 'ExecutionContext', 'foreach', 'switch', 'StackTrace', 'ShellId', 'PSHOME', 'PSCulture',
    'PSUICulture', 'OFS', 'PSStyle', 'PSEdition', 'NestedPromptLevel', 'IsWindows', 'IsLinux', 'IsMacOS', 'IsCoreCLR',
    'ConfirmPreference', 'ErrorActionPreference', 'VerbosePreference', 'WarningPreference', 'DebugPreference',
    'InformationPreference', 'ProgressPreference', 'WhatIfPreference', 'PSDefaultParameterValues', 'ClipOut', 'env'
)

function Test-ClVariableName([string]$Name) {
    # Returns nothing when the name is usable, otherwise the reason.
    if ($Name -notmatch '^[A-Za-z_][A-Za-z0-9_]{0,31}$') { return 'A variable name is 1 to 32 letters, digits or underscores and does not start with a digit (write it without the $).' }
    if ($script:ClVarReserved -contains $Name) { return "`$$Name belongs to PowerShell." }
}

function Get-ClGlobalState {
    # The session state of the global scope. A module only sees its own, and a variable
    # set there would be invisible at the prompt; PowerShell has no public way across.
    try {
        $flags = [Reflection.BindingFlags]'NonPublic,Public,Instance'
        $ctx = $ExecutionContext.GetType().GetField('_context', $flags).GetValue($ExecutionContext)
        $top = $ctx.GetType().GetProperty('TopLevelSessionState', $flags).GetValue($ctx)
        $top.GetType().GetProperty('PublicSessionState', $flags).GetValue($top)
    } catch { $null }
}

function Get-ClLastValue {
    # What the variable returns: the lines of the last output, or nothing.
    $text = Get-ClLastText
    if ([string]::IsNullOrEmpty($text)) { return }
    $text -split "\r?\n"
}

function Unregister-ClVariable {
    # removes our variable only; one the user has since put there under that name stays
    $name = $script:Cl.VarName
    $script:Cl.VarName = $null
    $script:Cl.VarNote = ''
    if (-not $name) { return }
    try {
        $state = Get-ClGlobalState
        $v = $state.PSVariable.Get($name)
        if ($v -and $v.GetType().FullName -eq 'ClipOut.LazyVariable') { $state.PSVariable.Remove($v) }
    } catch { }
}

function Register-ClVariable([switch]$Force) {
    Unregister-ClVariable
    $cfg = $script:Config.Variable
    if (-not $cfg.Enabled -or -not $script:Cl.Active) { return }
    $name = $cfg.Name
    try {
        Import-ClNative
        $state = Get-ClGlobalState
        if (-not $state) { throw 'this PowerShell does not let a module reach the global scope' }
        $old = $state.PSVariable.Get($name)
        if ($old -and $old.GetType().FullName -ne 'ClipOut.LazyVariable') {
            if (-not $Force) { $script:Cl.VarNote = "`$$name already exists here, so it was left alone"; return }
            $state.PSVariable.Remove($old)
        }
        elseif ($old) { $state.PSVariable.Remove($old) }
        $state.PSVariable.Set([ClipOut.LazyVariable]::new($name, { Get-ClLastValue }))
        $script:Cl.VarName = $name
    } catch { $script:Cl.VarNote = "not available: $($_.Exception.Message)" }
}

function Get-ClipOutVariable {
    <#
    .SYNOPSIS
        Shows the variable that holds the last output, and whether it exists in this session.
    #>
    [CmdletBinding()]
    param()
    $cfg = $script:Config.Variable
    $note = if (-not $cfg.Enabled) { 'the variable is switched off' }
    elseif ($script:Cl.VarNote) { $script:Cl.VarNote }
    elseif (-not $script:Cl.Active) { 'ClipOut is not active in this session' }
    else { '' }
    [pscustomobject]@{ Variable = '$' + $cfg.Name; Active = [bool]$script:Cl.VarName; Note = $note }
}

function Set-ClipOutVariable {
    <#
    .SYNOPSIS
        Names, switches off or resets the variable that holds the last output.
    .DESCRIPTION
        By default $__ holds what the last command displayed, as lines of text: the same
        text the clipboard command copies. It is worked out when you read it.

            npm run build
            $__ | Select-String error
            $__ > build.log

        It is text, not the objects the command emitted. The choice is remembered.
    .PARAMETER Name
        The variable name, without the $.
    .PARAMETER Force
        Take a name even when a variable of yours already has it in this session.
    .EXAMPLE
        Set-ClipOutVariable -Name out
    .EXAMPLE
        Set-ClipOutVariable -Disable
    #>
    [CmdletBinding(DefaultParameterSetName = 'Set')]
    param(
        [Parameter(ParameterSetName = 'Set', Position = 0)][string]$Name,
        [Parameter(ParameterSetName = 'Set')][switch]$Enable,
        [Parameter(ParameterSetName = 'Set')][switch]$Force,
        [Parameter(ParameterSetName = 'Off', Mandatory)][switch]$Disable,
        [Parameter(ParameterSetName = 'Default', Mandatory)][switch]$Default
    )
    $new = @{} + $script:Config.Variable
    if ($Default) { $new = @{} + $script:ClVarDefaults }
    elseif ($Disable) { $new.Enabled = $false }
    else {
        if ($PSBoundParameters.ContainsKey('Name')) {
            $clean = $Name.Trim().TrimStart('$')
            $problem = Test-ClVariableName $clean
            if ($problem) { $PSCmdlet.ThrowTerminatingError([Management.Automation.ErrorRecord]::new([ArgumentException]::new($problem), 'ClipOutBadVariable', 'InvalidArgument', $Name)) }
            if (-not $Force -and $script:Cl.Active -and $clean -ne $script:Cl.VarName) {
                $state = Get-ClGlobalState
                $old = if ($state) { $state.PSVariable.Get($clean) }
                if ($old -and $old.GetType().FullName -ne 'ClipOut.LazyVariable') {
                    $PSCmdlet.ThrowTerminatingError([Management.Automation.ErrorRecord]::new(
                        [ArgumentException]::new("`$$clean already exists in this session. Pick another name, or add -Force to take it."), 'ClipOutVariableExists', 'ResourceExists', $Name))
                }
            }
            $new.Name = $clean
            $new.Enabled = $true
        }
        if ($Enable) { $new.Enabled = $true }
    }
    $script:Config.Variable = $new
    Save-ClConfig $script:Config
    Register-ClVariable -Force:$Force
    Get-ClipOutVariable
}
