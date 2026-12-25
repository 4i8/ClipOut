@{
    RootModule           = 'ClipOut.psm1'
    ModuleVersion        = '0.5.3'
    GUID                 = 'c1627582-8821-4663-8636-0b3dbfe8bddd'
    Author               = 'Arth'
    Copyright            = '(c) 2026 ClipOut contributors. Licensed under the Apache License, Version 2.0.'
    Description          = 'Copies the output of the last command (or of the whole session) to the clipboard without running anything again. Type cot, or press Alt+C. Formerly ClipLast.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @(
        'Copy-LastOutput'
        'Set-ClipboardOutputCommand'
        'Get-ClipboardOutputCommand'
        'Clear-ClipboardOutputHistory'
        'Set-ClMode'
        'Set-ClEngine'
        'Set-ClipOutKey'
        'Get-ClipOutKey'
        'Invoke-ClipOutSetup'
        'Set-ClipOutVariable'
        'Get-ClipOutVariable'
        'Get-ClState'
        'live'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            ProjectUri = 'https://github.com/4i8/ClipOut'
            LicenseUri = 'https://github.com/4i8/ClipOut/blob/main/LICENSE'
            Tags = @('clipboard', 'copy', 'output', 'PSReadLine', 'productivity', 'terminal', 'shortcut')
            ReleaseNotes = 'https://github.com/4i8/ClipOut/blob/main/CHANGELOG.md'
        }
    }
}
