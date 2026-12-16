<#
.NOTES
    Do not run this file directly;
    it is dot-sourced by Import-ModuleInstallFunctions.ps1.
#>

# ---------------------------------------------------------------------------
# Install-NetworkModuleOrWarn
#
#   Installs and loads Infrastructure.Network.Windows for a manual check, and
#   returns whether the check can go ahead.
#
#   A manual check is often the first thing run on a host,
#   so nothing else may have installed the required version yet.
#
#   A failed install is reported rather than thrown:
#   it says the check could not run, which is no verdict on what it checks.
#   Thrown, it would read as a fault in the host and send an operator to
#   repair networking that was never looked at.
# ---------------------------------------------------------------------------

function Install-NetworkModuleOrWarn {
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        # What the caller is about to check, worded to follow "Cannot check",
        # such as "the router SSH relay".
        [Parameter(Mandatory)]
        [string] $CheckSubject
    )

    $moduleName = 'Infrastructure.Network.Windows'

    try {

        # Piped to the console: anything left on the output stream would join
        # the boolean as this function's return value.
        Install-ProvisionerModules `
            -ModuleName $moduleName |
            Out-Host

        return $true
    }
    catch {

        Write-Host ""

        Write-Host (
            "Cannot check ${CheckSubject}: $moduleName " +
            "$(Get-NetworkModuleMinimumVersion) or later could not be installed.") `
            -ForegroundColor Yellow

        Write-Host `
            $_.Exception.Message `
            -ForegroundColor Yellow

        Write-Host (
            "This says nothing about $CheckSubject. " +
            "Restore access to PSGallery and re-run.") `
            -ForegroundColor Yellow

        return $false
    }
}
