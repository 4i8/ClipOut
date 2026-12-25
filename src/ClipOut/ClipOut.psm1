#Requires -Version 7.4
# ClipOut - copies the output of the last command to the clipboard without
# running it again. See README.md for the design.
#
#   Config.ps1    persisted settings and the name of the clipboard command
#   Pty.ps1       terminal recorder (preferred engine) and ClipOut.Native.cs
#   Capture.ps1   line hook, prompt hook, and the transcript engine (fallback)
#   Output.ps1    turning a slice of the transcript into clean text
#   Commands.ps1  the public commands
#   Variable.ps1  the last output as a variable ($__)
#   Setup.ps1     the questions of `cot config` and of the installer

Set-StrictMode -Version 3.0

$script:Cl = [ordered]@{
    Active       = $false
    Engine       = $null     # 'Pty' or 'Transcript', once active
    Path         = $null     # recording: terminal log (Pty) or transcript
    Markers      = $false    # Pty: boundary marks reach the log
    Seq          = 0         # Pty: number of the last accepted line
    Pending      = $null     # line accepted last (running, or the clipboard command itself)
    Last         = $null     # newest history entry
    History      = [System.Collections.Generic.List[hashtable]]::new()
    Dropped      = 0         # entries pushed out by HistoryLimit since the last clear
    OrigPrompt   = $null
    PromptMark   = -1L       # transcript length just before the prompt was drawn
    Levers       = $null     # reflection handles (Windows)
    Warned       = $false
    CommandName  = $null     # alias currently registered for Copy-LastOutput
    Shadowed     = $null     # definition of an alias we replaced with -Force
    Keys         = @()       # shortcuts bound in this session: @{ Scope; Chord }
    KeyNotes     = @{}       # why a shortcut was not bound
    VarName      = $null     # the variable we created in the global scope
    VarNote      = ''        # why it was not created
    KeyWatch     = @()       # the keys we want, checked before each line is read
    KeyState     = ''        # what those keys ran when we last bound them
}

# Errors the session actually displayed since the last accepted line (see Output.ps1).
$global:__ClErrorSink = $null

. (Join-Path $PSScriptRoot 'Variable.ps1')
. (Join-Path $PSScriptRoot 'Config.ps1')
. (Join-Path $PSScriptRoot 'Pty.ps1')
. (Join-Path $PSScriptRoot 'Capture.ps1')
. (Join-Path $PSScriptRoot 'Output.ps1')
. (Join-Path $PSScriptRoot 'Commands.ps1')
. (Join-Path $PSScriptRoot 'Setup.ps1')

$script:Config = Read-ClConfig

# `$ClipOut = @{ Utf8 = $false }` set before the import is honoured.
$script:Preset = (Get-Variable -Name ClipOut -Scope Global -ValueOnly -ErrorAction Ignore) -as [System.Collections.IDictionary]

# Session settings. Change them in your profile after the import.
$global:ClipOut = [ordered]@{
    # The settings from Mode down to Utf8 apply to the transcript engine only. With the
    # terminal recorder every program runs on a real terminal and none of them is needed.

    # Auto     : capture native programs through PowerShell, except interactive ones
    # Redirect : always capture native programs through PowerShell
    # Tty      : never touch native programs (best fidelity, weakest capture)
    Mode = 'Auto'

    # How many commands `all` keeps. Older ones are dropped, and `all` says so.
    HistoryLimit = $script:Config.HistoryLimit

    # Programs that always need a real terminal.
    TtyCommands = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
        'live',
        'vim', 'vi', 'nvim', 'gvim', 'nano', 'micro', 'hx', 'helix', 'emacs', 'edit', 'kak',
        'less', 'more', 'most', 'man',
        'ssh', 'sftp', 'ftp', 'telnet', 'mosh', 'wsl', 'ubuntu', 'debian',
        'fzf', 'sk', 'top', 'htop', 'btop', 'btm', 'ntop', 'glances',
        'lazygit', 'gitui', 'tig', 'lazydocker', 'k9s', 'mc', 'far', 'ranger', 'yazi', 'lf', 'nnn',
        'tmux', 'screen', 'zellij', 'winget', 'choco', 'gdb', 'lldb', 'windbg', 'cdb',
        'aider', 'opencode', 'crush', 'goose', 'amp', 'cursor-agent'
    ), [StringComparer]::OrdinalIgnoreCase)

    # Programs that are interactive only when started with no arguments (REPLs, shells).
    TtyWhenBare = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
        'node', 'python', 'python3', 'py', 'ipython', 'ruby', 'irb', 'php', 'lua', 'ghci', 'deno', 'bun',
        'julia', 'r', 'scala', 'jshell', 'clj', 'iex', 'erl', 'sqlite3', 'psql', 'mysql', 'mongosh',
        'redis-cli', 'sqlcmd', 'cmd', 'pwsh', 'powershell', 'bash', 'sh', 'zsh', 'fish', 'nu', 'diskpart',
        'nslookup', 'netsh', 'bc', 'gh', 'ollama'
    ), [StringComparer]::OrdinalIgnoreCase)

    # Regexes matched against "name arg arg ..." of every command on the line.
    TtyPatterns = [System.Collections.Generic.List[string]]::new([string[]]@(
        '^git\s+(.*\s)?(commit|rebase|merge|pull|revert|cherry-pick|tag|mergetool|difftool|notes|bisect|send-email)\b'
        '^git\s.*\s(-p|--patch|-i|--interactive|-e|--edit)\b'
        '^(docker|podman|nerdctl|kubectl|oc)\s.*\s-(it|ti|i|t)\b'
        '^(docker|podman)\s+(login|attach)\b'
        '^(npm|pnpm|yarn|bun)\s+(init|create|login|adduser|publish)\b'
        '^(npx|pnpx|bunx)\s+create-'
        '^(gh|az|gcloud|aws|heroku|firebase|vercel|netlify)\s+(auth\s+)?(login|configure|init)\b'
        '^(python|python3|py)\s+(-i\b|-m\s+(pdb|IPython)\b)'
        '^ollama\s+run\b'
        # AI coding assistants: full-screen unless asked for a one-shot answer
        '^claude\b(?!.*\s(-p|--print)\b)(?!\s+(--version|-v|--help|-h|doctor|update|config|mcp)\b)'
        '^codex\b(?!\s+(exec|--version|--help|-h|login|logout|completion)\b)'
        '^gemini\b(?!.*\s(-p|--prompt)\b)(?!\s+(--version|-v|--help|-h)\b)'
        '^(copilot|qwen)\b(?!.*\s(-p|--prompt)\b)(?!\s+(--version|--help|-h)\b)'
    ))

    # Decode native output as UTF-8 while it is being captured (Windows).
    Utf8 = $true
}

$ExecutionContext.SessionState.Module.OnRemove = {
    try { Set-ClNativeCapture $false } catch { }
    try { Unregister-ClKeys } catch { }
    try { Unregister-ClVariable } catch { }
    $hook = Get-Alias -Name PSConsoleHostReadLine -Scope Global -ErrorAction Ignore
    if ($hook -and $hook.Definition -eq '__ClipOutReadLine') { Remove-Item -LiteralPath Alias:\PSConsoleHostReadLine -Force -ErrorAction Ignore }
    Remove-Item -LiteralPath function:\__ClipOutReadLine -Force -ErrorAction Ignore
    $cur = $function:global:prompt
    if ($script:Cl.OrigPrompt -and $cur -and $cur.Module -and $cur.Module.Name -eq 'ClipOut') {
        Set-Item -Path function:global:prompt -Value $script:Cl.OrigPrompt
    }
    Unregister-ClAlias
    Remove-Variable -Name __ClErrorSink -Scope Global -ErrorAction Ignore
}

if ($script:Preset) {
    foreach ($key in 'Mode', 'HistoryLimit', 'Utf8') {
        if ($script:Preset.Contains($key)) { $global:ClipOut[$key] = $script:Preset[$key] }
    }
}

Register-ClAlias $script:Config.CommandName
Initialize-ClipOut
