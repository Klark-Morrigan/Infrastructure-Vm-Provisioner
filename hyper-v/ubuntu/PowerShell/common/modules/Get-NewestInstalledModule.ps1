<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Get-NewestInstalledModule
#
#   The highest version of a module on this machine,
#   or nothing when it is not installed.
#
#   Import-Module loads the highest version,
#   so this is the one to compare against a required version.
# ---------------------------------------------------------------------------

function Get-NewestInstalledModule {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Name
    )

    Get-Module `
        -ListAvailable `
        -Name $Name |
        Sort-Object Version -Descending |
        Select-Object -First 1
}
