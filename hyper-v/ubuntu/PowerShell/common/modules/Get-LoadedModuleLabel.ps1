<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Get-LoadedModuleLabel
#
#   A module's name and the version this session loaded, such as
#   "Common.PowerShell 9.3.0", for the line an install step logs.
#
#   The version matters to whoever reads a run afterwards:
#   a check's verdict is only as good as the module release that produced it.
# ---------------------------------------------------------------------------

function Get-LoadedModuleLabel {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string] $Name
    )

    $loadedModule = Get-Module -Name $Name |
        Sort-Object Version -Descending |
        Select-Object -First 1

    $loadedModule `
        ? "$Name $($loadedModule.Version)" `
        : "$Name (not loaded)"
}
