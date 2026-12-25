# Persisted settings (config.json) and the user-chosen name of the clipboard command.

$script:ClDefaults = @{ CommandName = 'cl'; HistoryLimit = 100; Engine = 'Auto' }

$script:ClKeywords = @(
    'begin', 'break', 'catch', 'class', 'clean', 'continue', 'data', 'define', 'do', 'dynamicparam',
    'else', 'elseif', 'end', 'enum', 'exit', 'filter', 'finally', 'for', 'foreach', 'from', 'function',
    'hidden', 'if', 'in', 'param', 'process', 'return', 'static', 'switch', 'throw', 'trap', 'try',
    'until', 'using', 'var', 'while'
)

function Get-ClConfigDir {
    if ($env:CLIPLAST_CONFIG_DIR) { return $env:CLIPLAST_CONFIG_DIR }
    if ($IsWindows) { return (Join-Path $env:APPDATA 'ClipLast') }
    $base = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path $HOME '.config' }
    Join-Path $base 'ClipLast'
}

function Get-ClDataDir {
    # transcripts; safe to delete when no session is running
    if ($env:CLIPLAST_DATA_DIR) { return $env:CLIPLAST_DATA_DIR }
    if ($IsWindows) { return (Join-Path $env:LOCALAPPDATA 'ClipLast') }
    Join-Path ([IO.Path]::GetTempPath()) "ClipLast-$([Environment]::UserName)"
}

function Read-ClConfig {
    $cfg = @{} + $script:ClDefaults
    $file = Join-Path (Get-ClConfigDir) 'config.json'
    if (-not (Test-Path -LiteralPath $file)) { return $cfg }
    try {
        $json = Get-Content -LiteralPath $file -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -ErrorAction Stop
        if ($json -is [System.Collections.IDictionary]) {
            if ($json['CommandName'] -is [string] -and -not (Test-ClCommandName $json['CommandName'])) {
                $cfg.CommandName = $json['CommandName']
            }
            if ("$($json['Engine'])" -match '^(Auto|Pty|Transcript)$') { $cfg.Engine = "$($json['Engine'])" }
            $limit = 0
            if ([int]::TryParse([string]$json['HistoryLimit'], [ref]$limit) -and $limit -ge 1) {
                $cfg.HistoryLimit = $limit
            }
        }
    } catch {
        Write-Warning "ClipLast: ignoring unreadable settings file '$file' ($($_.Exception.Message))."
    }
    $cfg
}

function Save-ClConfig([hashtable]$Config) {
    $dir = Get-ClConfigDir
    [void][IO.Directory]::CreateDirectory($dir)
    $json = [ordered]@{ CommandName = $Config.CommandName; HistoryLimit = $Config.HistoryLimit; Engine = $Config.Engine } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $dir 'config.json'), $json + [Environment]::NewLine)
}

function Test-ClCommandName([string]$Name) {
    # Returns $null when the name is usable, otherwise the reason it is not.
    if ([string]::IsNullOrWhiteSpace($Name)) { return 'The name is empty.' }
    if ($Name -notmatch '^[A-Za-z][A-Za-z0-9_-]{0,31}$') {
        return 'Use 1-32 characters: a letter first, then letters, digits, "-" or "_".'
    }
    if ($script:ClKeywords -contains $Name.ToLowerInvariant()) { return "'$Name' is a PowerShell keyword." }
    $null
}

function Get-ClCommandConflict([string]$Name) {
    # Every existing command with that name, except our own alias.
    foreach ($c in @(Get-Command -Name $Name -All -ErrorAction Ignore)) {
        if ($c.Name -ne $Name -and "$($c.Name)" -notmatch "^$([regex]::Escape($Name))(\.\w+)?$") { continue }
        if ($c.CommandType -eq 'Alias' -and $c.Definition -eq 'Copy-LastOutput') { continue }
        switch ($c.CommandType) {
            'Alias'       { "alias for $($c.Definition)" }
            'Application' { "program $($c.Source)" }
            default       { "$("$($c.CommandType)".ToLowerInvariant())$(if ($c.Source) { " from $($c.Source)" })" }
        }
    }
}

function Unregister-ClAlias {
    $name = $script:Cl.CommandName
    if (-not $name) { return }
    $a = Get-Alias -Name $name -Scope Global -ErrorAction Ignore
    if ($a -and $a.Definition -eq 'Copy-LastOutput') {
        Remove-Item -LiteralPath "Alias:\$name" -Force -ErrorAction Ignore
        if ($script:Cl.Shadowed) {
            # give back the alias we took over with -Force
            Set-Alias -Name $name -Value $script:Cl.Shadowed -Scope Global -Force -ErrorAction Ignore
        }
    }
    $script:Cl.Shadowed = $null
    $script:Cl.CommandName = $null
}

function Register-ClAlias([string]$Name) {
    Unregister-ClAlias
    $existing = Get-Alias -Name $Name -Scope Global -ErrorAction Ignore
    if ($existing -and $existing.Definition -ne 'Copy-LastOutput') { $script:Cl.Shadowed = $existing.Definition }
    Set-Alias -Name $Name -Value Copy-LastOutput -Scope Global -Force -ErrorAction Stop
    $script:Cl.CommandName = $Name
}
