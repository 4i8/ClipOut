@{
    RootModule           = 'ClipLast.psm1'
    ModuleVersion        = '0.3.1'
    GUID                 = '6b0c9f0e-6a0f-4d0b-9c59-2f6a4a1d7c31'
    Author               = 'ClipLast contributors'
    Copyright            = '(c) 2026 ClipLast contributors. Licensed under the Apache License, Version 2.0.'
    Description          = 'Copies the output of the last command (or of the whole session) to the clipboard without running anything again.'
    PowerShellVersion    = '7.4'
    CompatiblePSEditions = @('Core')
    FunctionsToExport    = @(
        'Copy-LastOutput'
        'Set-ClipboardOutputCommand'
        'Get-ClipboardOutputCommand'
        'Clear-ClipboardOutputHistory'
        'Set-ClMode'
        'Set-ClEngine'
        'Get-ClState'
        'live'
    )
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @()
    PrivateData          = @{
        PSData = @{
            ProjectUri = 'https://github.com/4i8/ClipLast'
            LicenseUri = 'https://github.com/4i8/ClipLast/blob/main/LICENSE'
            Tags = @('clipboard', 'copy', 'output', 'PSReadLine', 'productivity')
        }
    }
}
